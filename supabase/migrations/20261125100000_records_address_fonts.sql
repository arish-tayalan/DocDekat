-- Before step 8:
--   * snapshot the clinic ADDRESS on each record (shown on the PDF letterhead), and
--   * a private "fonts" bucket so the Edge Function can print Chinese and Tamil names.

-- ---- 1. Clinic address snapshot ------------------------------------------------------------
-- Older records keep NULL here: records are immutable, so they cannot be back-filled.
alter table public.records add column doctor_address text;

-- The status view expanded "r.*" when it was created, so it has to be recreated to see the new
-- column (and a replaced view cannot get a column in the middle).
drop view public.records_with_status;

create view public.records_with_status
with (security_invoker = true) as
select r.*, n.id as replaced_by_id, n.version as replaced_by_version
from public.records r
left join public.records n on n.supersedes_id = r.id;

grant select on public.records_with_status to authenticated;

-- issue_record: same rules as before, now also snapshotting the clinic address.
create or replace function public.issue_record(
  p_consult_id uuid,
  p_type       text,
  p_title      text,
  p_details    jsonb,
  p_supersedes uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid     uuid := auth.uid();
  c       public.consults;
  d       public.doctors;
  old     public.records;
  docname text;
  patname text;
  norm    jsonb;
  ver     int := 1;
  today   date := (now() at time zone 'Asia/Kuala_Lumpur')::date;
  new_id  uuid;
  v_days  int;
  v_from  date;
  v_text  text;
  v_adv   text;
  v_fu    text;
  item    jsonb;
  items   jsonb := '[]'::jsonb;
begin
  if uid is null then raise exception 'Please log in.'; end if;
  if p_type not in ('mc', 'prescription', 'note') then
    raise exception 'This type of record cannot be issued here.';
  end if;

  select * into c from public.consults where id = p_consult_id and doctor_id = uid;
  if not found then raise exception 'Only the consult''s doctor can issue records.'; end if;
  if not (c.status in ('accepted', 'active')
          or (c.status = 'completed' and c.completed_at > now() - interval '24 hours')) then
    raise exception 'Records can only be issued during the consult or within 24 hours after it ends.';
  end if;

  select * into d from public.doctors where id = uid;
  if not coalesce(d.verified, false) then raise exception 'Only verified doctors can issue records.'; end if;

  p_title := btrim(coalesce(p_title, ''));
  if char_length(p_title) not between 1 and 120 then
    raise exception 'Please give the record a title (up to 120 characters).';
  end if;
  if jsonb_typeof(coalesce(p_details, 'null'::jsonb)) <> 'object' then raise exception 'Invalid details.'; end if;

  if p_type = 'mc' then
    begin
      v_days := (p_details ->> 'days')::int;
      v_from := (p_details ->> 'from_date')::date;
    exception when others then
      raise exception 'Please enter valid MC days and start date.';
    end;
    if v_days is null or v_days not between 1 and 14 then raise exception 'MC days must be between 1 and 14.'; end if;
    if v_from is null or v_from < today - 3 or v_from > today + 7 then
      raise exception 'MC start date must be between 3 days ago and 7 days from today.';
    end if;
    v_text := btrim(coalesce(p_details ->> 'reason', ''));
    if char_length(v_text) > 200 then raise exception 'MC reason is too long (200 characters at most).'; end if;
    norm := jsonb_build_object('from_date', v_from, 'to_date', v_from + (v_days - 1), 'days', v_days, 'reason', v_text);

  elsif p_type = 'prescription' then
    if coalesce(jsonb_typeof(p_details -> 'items'), '') <> 'array' then
      raise exception 'A prescription needs 1 to 10 medicines.';
    end if;
    if jsonb_array_length(p_details -> 'items') not between 1 and 10 then
      raise exception 'A prescription needs 1 to 10 medicines.';
    end if;
    for item in select * from jsonb_array_elements(p_details -> 'items') loop
      if jsonb_typeof(item) <> 'object' or char_length(btrim(coalesce(item ->> 'name', ''))) not between 1 and 100 then
        raise exception 'Each medicine needs a name (up to 100 characters).';
      end if;
      if char_length(coalesce(item ->> 'dose', '')) > 50 or char_length(coalesce(item ->> 'frequency', '')) > 50
         or char_length(coalesce(item ->> 'duration', '')) > 50 or char_length(coalesce(item ->> 'notes', '')) > 200 then
        raise exception 'A medicine entry is too long (dose, frequency, duration up to 50; notes up to 200).';
      end if;
      items := items || jsonb_build_array(jsonb_build_object(
        'name', btrim(item ->> 'name'),
        'dose', btrim(coalesce(item ->> 'dose', '')),
        'frequency', btrim(coalesce(item ->> 'frequency', '')),
        'duration', btrim(coalesce(item ->> 'duration', '')),
        'notes', btrim(coalesce(item ->> 'notes', ''))));
    end loop;
    norm := jsonb_build_object('items', items);

  else  -- note
    v_text := btrim(coalesce(p_details ->> 'summary', ''));
    v_adv  := btrim(coalesce(p_details ->> 'advice', ''));
    v_fu   := btrim(coalesce(p_details ->> 'follow_up', ''));
    if char_length(v_text) not between 1 and 2000 then raise exception 'Please write a summary (up to 2000 characters).'; end if;
    if char_length(v_adv) > 2000 then raise exception 'Advice is too long (2000 characters at most).'; end if;
    if char_length(v_fu) > 200 then raise exception 'Follow-up is too long (200 characters at most).'; end if;
    norm := jsonb_build_object('summary', v_text, 'advice', v_adv, 'follow_up', v_fu);
  end if;

  if p_supersedes is not null then
    select * into old from public.records
      where id = p_supersedes and consult_id = p_consult_id and doctor_id = uid and type = p_type;
    if not found then raise exception 'The record to correct was not found.'; end if;
    ver := old.version + 1;
  end if;

  select full_name into docname from public.profiles where id = uid;
  select full_name into patname from public.profiles where id = c.patient_id;

  begin
    insert into public.records (patient_id, doctor_id, consult_id, type, title, details, watermark,
                                patient_name, doctor_name, doctor_mmc, doctor_clinic, doctor_address,
                                version, supersedes_id)
    values (c.patient_id, uid, p_consult_id, p_type, p_title, norm,
            case when p_type in ('mc', 'prescription') then 'SAMPLE – NOT VALID' end,
            patname, docname, d.mmc_number, d.clinic_name, d.clinic_address, ver, p_supersedes)
    returning id into new_id;
  exception when unique_violation then
    raise exception 'This record has already been replaced by a newer version.';
  end;

  return new_id;
end;
$$;

-- (create or replace keeps the existing privileges: authenticated only.)

-- ---- 2. Private "fonts" bucket (Noto Sans SC + Noto Sans Tamil, SIL Open Font License) --------
-- No policies on purpose: nobody using the app can read, write or list it. Only the Edge Function
-- (service role) downloads the fonts when a name needs them.
insert into storage.buckets (id, name, public, file_size_limit)
values ('fonts', 'fonts', false, 8388608)   -- 8 MB
on conflict (id) do nothing;
