-- Step 6: consult requests, chat messages, and who may see what.
--
-- DESIGN (read this first)
--   * consults and messages are READ-ONLY for the app's roles except for sending a message.
--     Every status change goes through a database function (request_consult, accept_consult, ...)
--     that checks who is calling and what state the consult is in. A client cannot just
--     "update consults set status = 'accepted'": it has no UPDATE/INSERT privilege at all.
--   * One open consult per patient (partial unique index).
--   * A request expires 5 minutes after it was made if nobody accepted it. Expiry is enforced
--     at the moment of use (accept / request) and swept by expire_stale_consults(); there is no
--     background job, so a stale row may read "requested" until the next sweep.
--   * requested_at and accepted_at are stored for the tier calculation (average reply time).

-- ---- Health gate: did the patient actually answer the allergies question? -----------------
-- allergies = '{}' alone cannot tell "no allergies" from "never filled in".
alter table public.patient_health add column allergies_reviewed boolean not null default false;
update public.patient_health set allergies_reviewed = true
  where date_of_birth is not null and sex is not null;   -- rows saved by the old (stricter) form

-- ---- consults ------------------------------------------------------------------------------
create table public.consults (
  id           uuid primary key default gen_random_uuid(),
  patient_id   uuid not null references public.profiles (id) on delete cascade,
  doctor_id    uuid not null references public.doctors (id) on delete cascade,
  status       text not null default 'requested'
               check (status in ('requested', 'accepted', 'active', 'completed', 'cancelled', 'declined', 'expired')),
  mode         text not null check (mode in ('chat', 'video', 'clinic')),
  symptoms     text not null check (char_length(btrim(symptoms)) between 3 and 1000),
  duration     text not null check (duration in ('today', '1-2 days', 'about a week', 'longer')),
  requested_at timestamptz not null default now(),
  -- Easy to change: how long a request waits for the doctor.
  expires_at   timestamptz not null default now() + interval '5 minutes',
  accepted_at  timestamptz,
  completed_at timestamptz,
  check (patient_id <> doctor_id)
);

-- At most one OPEN consult per patient.
create unique index consults_one_open_per_patient
  on public.consults (patient_id) where status in ('requested', 'accepted', 'active');
create index consults_doctor_status_idx on public.consults (doctor_id, status);
create index consults_patient_idx on public.consults (patient_id, requested_at desc);

alter table public.consults enable row level security;

create policy "consults: parties read"
  on public.consults for select
  to authenticated
  using (patient_id = auth.uid() or doctor_id = auth.uid());

-- Read only. No insert/update/delete privilege: changes happen via the functions below.
grant select on public.consults to authenticated;

-- ---- messages ------------------------------------------------------------------------------
create table public.messages (
  id         uuid primary key default gen_random_uuid(),
  consult_id uuid not null references public.consults (id) on delete cascade,
  sender_id  uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  body       text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index messages_consult_idx on public.messages (consult_id, created_at);

alter table public.messages enable row level security;

-- Only the patient and doctor of that consult can read its messages (also after it ends).
create policy "messages: parties read"
  on public.messages for select
  to authenticated
  using (exists (
    select 1 from public.consults c
    where c.id = messages.consult_id and (c.patient_id = auth.uid() or c.doctor_id = auth.uid())
  ));

-- Sending: only as yourself, only in your own consult, only while it is accepted or active.
create policy "messages: parties send while open"
  on public.messages for insert
  to authenticated
  with check (
    sender_id = auth.uid()
    and exists (
      select 1 from public.consults c
      where c.id = consult_id
        and c.status in ('accepted', 'active')
        and (c.patient_id = auth.uid() or c.doctor_id = auth.uid())
    )
  );

-- Column-level grant: the app may only set consult_id and body (sender_id is filled in by the
-- database from the login, so it cannot be spoofed). No update, no delete.
grant select on public.messages to authenticated;
grant insert (consult_id, body) on public.messages to authenticated;

-- First message in an accepted consult makes it "active".
create function public.activate_consult_on_message()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.consults set status = 'active' where id = new.consult_id and status = 'accepted';
  return new;
end;
$$;

create trigger messages_activate_consult
  after insert on public.messages
  for each row execute function public.activate_consult_on_message();

-- ---- Doctor may read the patient's health profile during an accepted/active consult --------
-- ...and only if the patient left "share with my doctor" on. (Rule from the project brief.)
create policy "patient_health: doctor reads during consult"
  on public.patient_health for select
  to authenticated
  using (
    share_with_doctor
    and exists (
      select 1 from public.consults c
      where c.patient_id = patient_health.patient_id
        and c.doctor_id = auth.uid()
        and c.status in ('accepted', 'active')
    )
  );

-- ---- Status-changing functions (the only way to change a consult) --------------------------
-- All are SECURITY DEFINER with a locked search_path; each checks auth.uid() itself.

create function public.expire_stale_consults()
returns void
language sql
security definer
set search_path = ''
as $$
  update public.consults set status = 'expired'
  where status = 'requested' and expires_at <= now();
$$;

-- Patient: ask a doctor for a consult.
create function public.request_consult(p_doctor_id uuid, p_mode text, p_symptoms text, p_duration text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid    uuid := auth.uid();
  new_id uuid;
begin
  if uid is null then raise exception 'Please log in.'; end if;
  if not exists (select 1 from public.profiles where id = uid and role = 'patient') then
    raise exception 'Only patients can request a consult.';
  end if;
  if p_mode not in ('chat', 'video', 'clinic') then raise exception 'Please choose how you want to consult.'; end if;
  if p_duration not in ('today', '1-2 days', 'about a week', 'longer') then
    raise exception 'Please say how long you have felt unwell.';
  end if;
  if char_length(btrim(coalesce(p_symptoms, ''))) < 3 or char_length(p_symptoms) > 1000 then
    raise exception 'Please describe your symptoms (3 to 1000 characters).';
  end if;

  -- Health gate: age, sex and allergies (or "none") must be filled in.
  if not exists (
    select 1 from public.patient_health h
    where h.patient_id = uid and h.date_of_birth is not null and h.sex is not null and h.allergies_reviewed
  ) then
    raise exception 'Please complete your health profile (age, sex and allergies) first.';
  end if;

  perform public.expire_stale_consults();   -- an old unanswered request must not block a new one

  if not exists (select 1 from public.doctors d where d.id = p_doctor_id and d.verified and d.is_online) then
    raise exception 'That doctor is not available right now.';
  end if;

  begin
    insert into public.consults (patient_id, doctor_id, mode, symptoms, duration)
    values (uid, p_doctor_id, p_mode, btrim(p_symptoms), p_duration)
    returning id into new_id;
  exception when unique_violation then
    raise exception 'You already have an open consult request.';
  end;

  return new_id;
end;
$$;

-- Patient: cancel a request (or an accepted consult that has not started).
create function public.cancel_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c public.consults;
begin
  select * into c from public.consults where id = p_id and patient_id = auth.uid() for update;
  if not found then raise exception 'Consult not found.'; end if;
  if c.status not in ('requested', 'accepted') then raise exception 'This consult can no longer be cancelled.'; end if;
  update public.consults set status = 'cancelled' where id = p_id;
end;
$$;

-- Doctor: accept a request. Must be the chosen doctor, verified and ONLINE, before it expires.
create function public.accept_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  c   public.consults;
begin
  select * into c from public.consults where id = p_id and doctor_id = uid for update;
  if not found then raise exception 'Consult not found.'; end if;
  if c.status <> 'requested' then raise exception 'This request is no longer open.'; end if;
  if c.expires_at <= now() then raise exception 'This request has expired.'; end if;
  if not exists (select 1 from public.doctors d where d.id = uid and d.verified and d.is_online) then
    raise exception 'Go online before accepting requests.';
  end if;
  update public.consults set status = 'accepted', accepted_at = now() where id = p_id;
end;
$$;

-- Doctor: pass on a request.
create function public.decline_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c public.consults;
begin
  select * into c from public.consults where id = p_id and doctor_id = auth.uid() for update;
  if not found then raise exception 'Consult not found.'; end if;
  if c.status <> 'requested' then raise exception 'This request is no longer open.'; end if;
  update public.consults set status = 'declined' where id = p_id;
end;
$$;

-- Doctor: finish the consult.
create function public.complete_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c public.consults;
begin
  select * into c from public.consults where id = p_id and doctor_id = auth.uid() for update;
  if not found then raise exception 'Consult not found.'; end if;
  if c.status not in ('accepted', 'active') then raise exception 'This consult is not in progress.'; end if;
  update public.consults set status = 'completed', completed_at = now() where id = p_id;
end;
$$;

-- Explicit GRANTs: logged-in users only.
revoke all on function public.expire_stale_consults() from public, anon;
revoke all on function public.request_consult(uuid, text, text, text) from public, anon;
revoke all on function public.cancel_consult(uuid) from public, anon;
revoke all on function public.accept_consult(uuid) from public, anon;
revoke all on function public.decline_consult(uuid) from public, anon;
revoke all on function public.complete_consult(uuid) from public, anon;
revoke all on function public.activate_consult_on_message() from public, anon, authenticated;

grant execute on function public.expire_stale_consults() to authenticated;
grant execute on function public.request_consult(uuid, text, text, text) to authenticated;
grant execute on function public.cancel_consult(uuid) to authenticated;
grant execute on function public.accept_consult(uuid) to authenticated;
grant execute on function public.decline_consult(uuid) to authenticated;
grant execute on function public.complete_consult(uuid) to authenticated;

-- ---- consult_details: consult + names, for the two people in it ----------------------------
-- Runs with the owner's rights on purpose (a doctor cannot read patients' profiles directly),
-- and is limited to the caller's own consults by the WHERE clause. Before the doctor accepts,
-- they see only the patient's FIRST name.
create view public.consult_details as
select
  c.id, c.patient_id, c.doctor_id, c.status, c.mode, c.symptoms, c.duration,
  c.requested_at, c.expires_at, c.accepted_at, c.completed_at,
  case when c.doctor_id = auth.uid() and c.status = 'requested'
       then split_part(pp.full_name, ' ', 1) else pp.full_name end as patient_name,
  dp.full_name   as doctor_name,
  d.clinic_name  as doctor_clinic,
  d.specialty    as doctor_specialty
from public.consults c
join public.profiles pp on pp.id = c.patient_id
join public.profiles dp on dp.id = c.doctor_id
join public.doctors d   on d.id = c.doctor_id
where c.patient_id = auth.uid() or c.doctor_id = auth.uid();

grant select on public.consult_details to authenticated;

-- ---- Realtime: new/changed consults and new messages are pushed to the apps ---------------
-- (Realtime still applies the select policies above, so people only receive their own rows.)
alter publication supabase_realtime add table public.consults;
alter publication supabase_realtime add table public.messages;
