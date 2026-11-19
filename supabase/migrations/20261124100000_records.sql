-- Step 7: the doctor's plan = records (consult summary, MC, prescription), plus their files.
--
-- DESIGN
--   * Records are IMMUTABLE once issued. The app has no insert/update/delete privilege; a doctor
--     issues one only through issue_record(), which checks they are the consult's doctor and
--     validates the content. A trigger also blocks UPDATE/DELETE from app users, and for everyone
--     else only allows file_path to be set once (null -> value).
--   * A correction is a NEW row (version + 1, supersedes_id -> the old row). The old row stays.
--   * MCs and prescriptions carry watermark = 'SAMPLE – NOT VALID' (enforced by a CHECK).
--   * The PDF lives in the PRIVATE storage bucket "records". Only the Edge Function (service role)
--     writes there; patients and the issuing doctor can read their own files via signed URLs.
--   * Patient lab uploads are a later feature: type 'lab' exists but cannot be issued here, and
--     will use its own folder (labs/<patient_id>/...).

create table public.records (
  id            uuid primary key default gen_random_uuid(),
  patient_id    uuid not null references public.profiles (id) on delete cascade,
  doctor_id     uuid references public.doctors (id) on delete cascade,
  consult_id    uuid references public.consults (id) on delete cascade,
  type          text not null check (type in ('mc', 'prescription', 'note', 'lab')),
  title         text not null,
  details       jsonb not null default '{}'::jsonb,
  watermark     text,
  -- Snapshot of who issued it, taken at issue time (a document must not change if a profile does).
  patient_name  text,
  doctor_name   text,
  doctor_mmc    text,
  doctor_clinic text,
  file_path     text,                       -- set once by the Edge Function (service role)
  version       int  not null default 1 check (version >= 1),
  supersedes_id uuid references public.records (id),
  created_at    timestamptz not null default now(),
  -- doctor-issued types need a doctor and a consult (lab uploads, later, do not)
  check (type = 'lab' or (consult_id is not null and doctor_id is not null)),
  -- MCs and prescriptions must be watermarked
  check (type not in ('mc', 'prescription') or watermark = 'SAMPLE – NOT VALID'),
  -- version 1 replaces nothing; every later version replaces exactly one earlier record
  check ((supersedes_id is null) = (version = 1))
);

-- A record can be replaced only once (the chain stays a straight line).
create unique index records_one_replacement on public.records (supersedes_id) where supersedes_id is not null;
create index records_patient_idx on public.records (patient_id, created_at desc);
create index records_consult_idx on public.records (consult_id);

alter table public.records enable row level security;

-- The patient sees their records; a doctor sees the ones they issued.
create policy "records: patient or issuing doctor read"
  on public.records for select
  to authenticated
  using (patient_id = auth.uid() or doctor_id = auth.uid());

-- Read only. Nothing can be written by the app.
grant select on public.records to authenticated;
-- The Edge Function (service role) reads the record and its consult. This project does not
-- grant new tables to the API roles automatically, so it needs explicit grants too.
grant select on public.records to service_role;
grant select on public.consults to service_role;

-- Immutability guard (second layer, in case a grant is ever widened by mistake).
create function public.guard_records()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if current_user in ('authenticated', 'anon') then
      raise exception 'Records cannot be deleted';
    end if;
    return old;   -- admin clean-up and cascades (e.g. removing sample doctors) still work
  end if;

  if current_user in ('authenticated', 'anon') then
    raise exception 'Records are immutable: issue a new version instead';
  end if;
  -- Everyone else may only set file_path, once.
  if old.file_path is not null or (to_jsonb(new) - 'file_path') is distinct from (to_jsonb(old) - 'file_path') then
    raise exception 'Records are immutable: only the file can be attached, once';
  end if;
  return new;
end;
$$;

create trigger records_guard
  before update or delete on public.records
  for each row execute function public.guard_records();

-- Chain info: "Replaced by version N". security_invoker, so RLS still applies.
create view public.records_with_status
with (security_invoker = true) as
select r.*, n.id as replaced_by_id, n.version as replaced_by_version
from public.records r
left join public.records n on n.supersedes_id = r.id;

grant select on public.records_with_status to authenticated;

-- ---- Issuing a record ------------------------------------------------------------------------
-- Only the consult's own doctor, only while the consult is accepted/active or within 24 hours
-- after it completed. p_supersedes = the record being corrected (creates version + 1).
create function public.issue_record(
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

  -- Validate and NORMALISE the content (only known fields are stored).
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

  -- A correction replaces one of THIS doctor's records of the SAME type in the SAME consult.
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
                                patient_name, doctor_name, doctor_mmc, doctor_clinic, version, supersedes_id)
    values (c.patient_id, uid, p_consult_id, p_type, p_title, norm,
            case when p_type in ('mc', 'prescription') then 'SAMPLE – NOT VALID' end,
            patname, docname, d.mmc_number, d.clinic_name, ver, p_supersedes)
    returning id into new_id;
  exception when unique_violation then
    raise exception 'This record has already been replaced by a newer version.';
  end;

  return new_id;
end;
$$;

revoke all on function public.issue_record(uuid, text, text, jsonb, uuid) from public, anon;
grant execute on function public.issue_record(uuid, text, text, jsonb, uuid) to authenticated;

-- Attach the PDF path, once. Callable ONLY by the Edge Function (service role), never by the app.
create function public.set_record_file(p_id uuid, p_path text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.records;
begin
  select * into r from public.records where id = p_id;
  if not found then raise exception 'Record not found.'; end if;
  if p_path <> 'issued/' || r.patient_id || '/' || r.id || '.pdf' then
    raise exception 'Unexpected file path.';
  end if;
  update public.records set file_path = p_path where id = p_id and file_path is null;
  return found;   -- false if a file was already attached (idempotent)
end;
$$;

revoke all on function public.set_record_file(uuid, text) from public, anon, authenticated;
grant execute on function public.set_record_file(uuid, text) to service_role;

-- ---- Private storage bucket for the PDFs ---------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('records', 'records', false, 5242880, array['application/pdf'])
on conflict (id) do nothing;

-- Read: the patient or issuing doctor of a record, for that record's own file only.
-- (Used when the app asks for a signed URL.) There are NO insert/update/delete policies, so the
-- app cannot upload, replace or delete anything; only the Edge Function can (service role).
create policy "records bucket: parties read their files"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'records'
    and exists (
      select 1 from public.records r
      where r.file_path = storage.objects.name
        and (r.patient_id = auth.uid() or r.doctor_id = auth.uid())
    )
  );

-- ---- Realtime: the plan card and Records tab update live -----------------------------------
alter publication supabase_realtime add table public.records;
