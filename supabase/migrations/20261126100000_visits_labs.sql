-- Step 8: follow-up VISITS and patient LAB UPLOADS.
--
-- VISITS
--   A follow-up is proposed by the consult's doctor; the patient confirms or asks for a change.
--   Like consults, visits can only be changed through database functions (no direct writes).
-- LAB UPLOADS
--   Patient-owned, deletable files (PDF or JPG, 5 MB, at most 30 per patient) in the private
--   "labs" bucket under <patient_id>/. A doctor can see them ONLY during an accepted/active
--   consult with that patient and only while "share with my doctor" is on.
--   (Not stored in `records`: records are immutable and permanent, labs must be deletable.)

-- =============================================================================================
-- VISITS
-- =============================================================================================
create table public.visits (
  id           uuid primary key default gen_random_uuid(),
  consult_id   uuid not null references public.consults (id) on delete cascade,
  patient_id   uuid not null references public.profiles (id) on delete cascade,
  doctor_id    uuid not null references public.doctors (id) on delete cascade,
  mode         text not null check (mode in ('chat', 'video', 'clinic')),
  scheduled_at timestamptz not null,
  reason       text not null default '' check (char_length(reason) <= 200),
  change_note  text check (char_length(change_note) <= 200),         -- why the patient asked for a change
  status       text not null default 'proposed'
               check (status in ('proposed', 'confirmed', 'change_requested', 'cancelled', 'completed')),
  confirmed_at timestamptz,
  cancelled_by uuid references public.profiles (id) on delete set null,  -- null = closed automatically
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- One open follow-up per consult at a time.
create unique index visits_one_open_per_consult
  on public.visits (consult_id) where status in ('proposed', 'confirmed', 'change_requested');
create index visits_patient_idx on public.visits (patient_id, scheduled_at);
create index visits_doctor_idx on public.visits (doctor_id, scheduled_at);

alter table public.visits enable row level security;

create policy "visits: parties read"
  on public.visits for select
  to authenticated
  using (patient_id = auth.uid() or doctor_id = auth.uid());

-- Read only. Every change goes through the functions below.
grant select on public.visits to authenticated;

create trigger visits_touch
  before update on public.visits
  for each row execute function public.touch_updated_at();

-- Doctor proposes a follow-up. Same window as records: during the consult, or up to 24 hours after.
create function public.propose_visit(p_consult_id uuid, p_scheduled_at timestamptz, p_mode text, p_reason text default '')
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid    uuid := auth.uid();
  c      public.consults;
  new_id uuid;
begin
  if uid is null then raise exception 'Please log in.'; end if;
  select * into c from public.consults where id = p_consult_id and doctor_id = uid;
  if not found then raise exception 'Only the consult''s doctor can suggest a follow-up.'; end if;
  if not (c.status in ('accepted', 'active')
          or (c.status = 'completed' and c.completed_at > now() - interval '24 hours')) then
    raise exception 'A follow-up can only be suggested during the consult or within 24 hours after it ends.';
  end if;
  if not exists (select 1 from public.doctors d where d.id = uid and d.verified) then
    raise exception 'Only verified doctors can suggest a follow-up.';
  end if;
  if p_mode not in ('chat', 'video', 'clinic') then raise exception 'Please choose chat, video or clinic visit.'; end if;
  if p_scheduled_at is null or p_scheduled_at <= now() then raise exception 'The follow-up must be in the future.'; end if;
  if p_scheduled_at > now() + interval '60 days' then raise exception 'The follow-up must be within 60 days.'; end if;
  p_reason := btrim(coalesce(p_reason, ''));
  if char_length(p_reason) > 200 then raise exception 'The reason is too long (200 characters at most).'; end if;

  begin
    insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, reason)
    values (p_consult_id, c.patient_id, uid, p_mode, p_scheduled_at, p_reason)
    returning id into new_id;
  exception when unique_violation then
    raise exception 'This consult already has an open follow-up. Change or cancel it first.';
  end;
  return new_id;
end;
$$;

-- Doctor changes the time (after a change request, or of an already proposed/confirmed visit).
-- The patient must confirm the new time again.
create function public.repropose_visit(p_id uuid, p_scheduled_at timestamptz, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.visits;
begin
  select * into v from public.visits where id = p_id and doctor_id = auth.uid() for update;
  if not found then raise exception 'Visit not found.'; end if;
  if v.status not in ('proposed', 'confirmed', 'change_requested') then raise exception 'This follow-up is closed.'; end if;
  if p_scheduled_at is null or p_scheduled_at <= now() then raise exception 'The follow-up must be in the future.'; end if;
  if p_scheduled_at > now() + interval '60 days' then raise exception 'The follow-up must be within 60 days.'; end if;
  if p_reason is not null and char_length(btrim(p_reason)) > 200 then raise exception 'The reason is too long (200 characters at most).'; end if;
  update public.visits
    set scheduled_at = p_scheduled_at,
        reason = coalesce(btrim(p_reason), reason),
        status = 'proposed', change_note = null, confirmed_at = null
    where id = p_id;
end;
$$;

-- Patient confirms.
create function public.confirm_visit(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.visits;
begin
  select * into v from public.visits where id = p_id and patient_id = auth.uid() for update;
  if not found then raise exception 'Visit not found.'; end if;
  if v.status <> 'proposed' then raise exception 'This follow-up cannot be confirmed.'; end if;
  if v.scheduled_at <= now() then raise exception 'This time has already passed.'; end if;
  update public.visits set status = 'confirmed', confirmed_at = now() where id = p_id;
end;
$$;

-- Patient asks for a different time (works on a proposed or a confirmed follow-up).
create function public.request_visit_change(p_id uuid, p_note text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.visits;
begin
  p_note := btrim(coalesce(p_note, ''));
  if char_length(p_note) not between 1 and 200 then raise exception 'Please say what would suit you (up to 200 characters).'; end if;
  select * into v from public.visits where id = p_id and patient_id = auth.uid() for update;
  if not found then raise exception 'Visit not found.'; end if;
  if v.status not in ('proposed', 'confirmed') then raise exception 'A change cannot be requested now.'; end if;
  update public.visits set status = 'change_requested', change_note = p_note, confirmed_at = null where id = p_id;
end;
$$;

-- Either person can cancel an open follow-up.
create function public.cancel_visit(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.visits;
begin
  select * into v from public.visits
    where id = p_id and (patient_id = auth.uid() or doctor_id = auth.uid()) for update;
  if not found then raise exception 'Visit not found.'; end if;
  if v.status not in ('proposed', 'confirmed', 'change_requested') then raise exception 'This follow-up is already closed.'; end if;
  update public.visits set status = 'cancelled', cancelled_by = auth.uid() where id = p_id;
end;
$$;

-- Doctor marks a confirmed follow-up as done (from one hour before the time).
create function public.complete_visit(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.visits;
begin
  select * into v from public.visits where id = p_id and doctor_id = auth.uid() for update;
  if not found then raise exception 'Visit not found.'; end if;
  if v.status <> 'confirmed' then raise exception 'Only a confirmed follow-up can be completed.'; end if;
  if now() < v.scheduled_at - interval '1 hour' then raise exception 'It is too early to complete this follow-up.'; end if;
  update public.visits set status = 'completed' where id = p_id;
end;
$$;

-- Housekeeping (pg_cron): an unanswered proposal whose time has passed is cancelled; a confirmed
-- follow-up nobody closed is completed 24 hours after its time.
create function public.close_stale_visits()
returns void
language sql
security definer
set search_path = ''
as $$
  update public.visits set status = 'cancelled'
    where status in ('proposed', 'change_requested') and scheduled_at < now();
  update public.visits set status = 'completed'
    where status = 'confirmed' and scheduled_at < now() - interval '24 hours';
$$;

revoke all on function public.propose_visit(uuid, timestamptz, text, text) from public, anon;
revoke all on function public.repropose_visit(uuid, timestamptz, text) from public, anon;
revoke all on function public.confirm_visit(uuid) from public, anon;
revoke all on function public.request_visit_change(uuid, text) from public, anon;
revoke all on function public.cancel_visit(uuid) from public, anon;
revoke all on function public.complete_visit(uuid) from public, anon;
revoke all on function public.close_stale_visits() from public, anon, authenticated;

grant execute on function public.propose_visit(uuid, timestamptz, text, text) to authenticated;
grant execute on function public.repropose_visit(uuid, timestamptz, text) to authenticated;
grant execute on function public.confirm_visit(uuid) to authenticated;
grant execute on function public.request_visit_change(uuid, text) to authenticated;
grant execute on function public.cancel_visit(uuid) to authenticated;
grant execute on function public.complete_visit(uuid) to authenticated;

select cron.schedule('close-stale-visits', '*/10 * * * *', $$select public.close_stale_visits()$$);

-- visit_details: the visit plus names and the clinic's public location (for directions).
-- Runs with the owner's rights on purpose (patients cannot read doctors/profiles directly); the
-- WHERE clause limits it to the caller's own visits. The clinic address and coordinates are the
-- same public fields as doctor_directory; never any home address.
create view public.visit_details as
select
  v.id, v.consult_id, v.patient_id, v.doctor_id, v.mode, v.scheduled_at, v.reason, v.change_note,
  v.status, v.confirmed_at, v.created_at, v.updated_at,
  pp.full_name   as patient_name,
  dp.full_name   as doctor_name,
  d.clinic_name  as doctor_clinic,
  d.clinic_address as doctor_address,
  extensions.st_y(d.location::extensions.geometry) as clinic_lat,
  extensions.st_x(d.location::extensions.geometry) as clinic_lng
from public.visits v
join public.profiles pp on pp.id = v.patient_id
join public.profiles dp on dp.id = v.doctor_id
join public.doctors d   on d.id = v.doctor_id
where v.patient_id = auth.uid() or v.doctor_id = auth.uid();

grant select on public.visit_details to authenticated;

alter publication supabase_realtime add table public.visits;

-- =============================================================================================
-- LAB UPLOADS
-- =============================================================================================
create table public.lab_uploads (
  id         uuid primary key default gen_random_uuid(),
  patient_id uuid not null references public.profiles (id) on delete cascade,
  title      text not null check (char_length(title) between 1 and 100),
  taken_on   date,
  file_path  text not null unique,                       -- <patient_id>/<random>.pdf|jpg in bucket "labs"
  mime_type  text not null check (mime_type in ('application/pdf', 'image/jpeg')),
  size_bytes bigint not null check (size_bytes between 1 and 5242880),
  created_at timestamptz not null default now()
);
create index lab_uploads_patient_idx on public.lab_uploads (patient_id, created_at desc);

alter table public.lab_uploads enable row level security;

create policy "lab_uploads: owner reads"
  on public.lab_uploads for select
  to authenticated
  using (patient_id = auth.uid());

-- Read only. Adding goes through register_lab_upload (it checks the real file), deleting through
-- delete_lab_upload.
grant select on public.lab_uploads to authenticated;

-- Private bucket: PDF or JPEG only, 5 MB each.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('labs', 'labs', false, 5242880, array['application/pdf', 'image/jpeg'])
on conflict (id) do nothing;

-- A patient manages the files in THEIR OWN folder (<patient_id>/...): upload, read, delete.
-- No update policy, so a file cannot be replaced in place.
create policy "labs bucket: owner uploads to own folder"
  on storage.objects for insert
  to authenticated
  with check (bucket_id = 'labs' and (storage.foldername(name))[1] = auth.uid()::text);

create policy "labs bucket: owner reads own files"
  on storage.objects for select
  to authenticated
  using (bucket_id = 'labs' and (storage.foldername(name))[1] = auth.uid()::text);

create policy "labs bucket: owner deletes own files"
  on storage.objects for delete
  to authenticated
  using (bucket_id = 'labs' and (storage.foldername(name))[1] = auth.uid()::text);

-- A doctor can read a file only while they have an accepted/active consult with that patient,
-- the patient shares with doctors, and the file is a registered lab upload (not a stray file).
-- (A helper function with the owner's rights does the check: a doctor cannot read patient_health or
-- lab_uploads directly, so the same query inside the policy would always come back empty.)
create function public.doctor_can_read_lab_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.consults c
    join public.patient_health h on h.patient_id = c.patient_id and h.share_with_doctor
    join public.lab_uploads l on l.patient_id = c.patient_id
    where c.doctor_id = auth.uid()
      and c.status in ('accepted', 'active')
      and l.file_path = p_name
  );
$$;

revoke all on function public.doctor_can_read_lab_file(text) from public, anon;
grant execute on function public.doctor_can_read_lab_file(text) to authenticated;

create policy "labs bucket: consult doctor reads shared files"
  on storage.objects for select
  to authenticated
  using (bucket_id = 'labs' and public.doctor_can_read_lab_file(name));

-- Register an uploaded file (the app uploads first, then calls this). Checks the real object.
create function public.register_lab_upload(p_path text, p_title text, p_taken_on date default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid    uuid := auth.uid();
  o      storage.objects;
  v_size bigint;
  v_mime text;
  new_id uuid;
begin
  if uid is null then raise exception 'Please log in.'; end if;
  if not exists (select 1 from public.profiles where id = uid and role = 'patient') then
    raise exception 'Only patients can upload lab files.';
  end if;
  if p_path is null or p_path !~ ('^' || uid::text || '/[A-Za-z0-9._-]{1,100}\.(pdf|jpg|jpeg)$') then
    raise exception 'The file must be in your own folder and be a PDF or JPG.';
  end if;
  p_title := btrim(coalesce(p_title, ''));
  if char_length(p_title) not between 1 and 100 then raise exception 'Please give the file a title (up to 100 characters).'; end if;
  if p_taken_on is not null and (p_taken_on > (now() at time zone 'Asia/Kuala_Lumpur')::date or p_taken_on < date '2000-01-01') then
    raise exception 'Please check the date of the test.';
  end if;

  select * into o from storage.objects where bucket_id = 'labs' and name = p_path;
  if not found then raise exception 'Please upload the file first.'; end if;
  v_size := (o.metadata ->> 'size')::bigint;
  v_mime := o.metadata ->> 'mimetype';
  if v_size is null or v_size > 5242880 then raise exception 'The file is too large (5 MB at most).'; end if;
  if v_mime not in ('application/pdf', 'image/jpeg') then raise exception 'Only PDF or JPG files are allowed.'; end if;

  if (select count(*) from public.lab_uploads where patient_id = uid) >= 30 then
    raise exception 'You can keep at most 30 lab files. Delete one first.';
  end if;

  begin
    insert into public.lab_uploads (patient_id, title, taken_on, file_path, mime_type, size_bytes)
    values (uid, p_title, p_taken_on, p_path, v_mime, v_size)
    returning id into new_id;
  exception when unique_violation then
    raise exception 'This file has already been added.';
  end;
  return new_id;
end;
$$;

-- Delete a lab upload. The row goes first (so a doctor loses access immediately); the app then
-- removes the file itself from Storage using the returned path.
create function public.delete_lab_upload(p_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  l public.lab_uploads;
begin
  select * into l from public.lab_uploads where id = p_id and patient_id = auth.uid() for update;
  if not found then raise exception 'File not found.'; end if;
  delete from public.lab_uploads where id = p_id;
  return l.file_path;
end;
$$;

revoke all on function public.register_lab_upload(text, text, date) from public, anon;
revoke all on function public.delete_lab_upload(uuid) from public, anon;
grant execute on function public.register_lab_upload(text, text, date) to authenticated;
grant execute on function public.delete_lab_upload(uuid) to authenticated;

-- consult_lab_uploads: what a doctor may see, nothing else. Accepted/active consult only, and
-- only when the patient shares. Limited to the caller's own consults by the WHERE clause.
create view public.consult_lab_uploads as
select
  c.id as consult_id,
  l.id,
  l.patient_id,
  l.title,
  l.taken_on,
  l.mime_type,
  l.size_bytes,
  l.file_path,
  l.created_at
from public.consults c
join public.patient_health h on h.patient_id = c.patient_id and h.share_with_doctor
join public.lab_uploads l on l.patient_id = c.patient_id
where c.doctor_id = auth.uid()
  and c.status in ('accepted', 'active');

grant select on public.consult_lab_uploads to authenticated;
