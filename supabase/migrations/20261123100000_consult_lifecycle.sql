-- Before step 7: patients can leave, idle consults close themselves, expiry runs on a schedule,
-- and doctors see a minimal health summary (no phone, no emergency contact).

-- ---- 1. Patients can leave; idle consults auto-close -----------------------------------------
-- Why a consult ended. Used later for the tier calculation (an auto-closed consult should not
-- count as a finished follow-up).
alter table public.consults
  add column closed_reason text check (closed_reason in ('doctor_completed', 'patient_left', 'auto_closed'));

-- Doctor finishes the consult (same as before, now records the reason).
create or replace function public.complete_consult(p_id uuid)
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
  update public.consults
    set status = 'completed', completed_at = now(), closed_reason = 'doctor_completed'
    where id = p_id;
end;
$$;

-- Patient leaves an accepted or active consult, so they are never stuck in one.
--   accepted (nothing said yet) -> cancelled      active (chat started) -> completed
create function public.end_consult(p_id uuid)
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
  if c.status = 'accepted' then
    update public.consults set status = 'cancelled', closed_reason = 'patient_left' where id = p_id;
  elsif c.status = 'active' then
    update public.consults
      set status = 'completed', completed_at = now(), closed_reason = 'patient_left'
      where id = p_id;
  else
    raise exception 'This consult is not in progress.';
  end if;
end;
$$;

-- Close accepted/active consults with no activity for 2 hours (last message, or acceptance if
-- nobody has spoken). Run by pg_cron below; not callable by app users.
create function public.close_idle_consults()
returns void
language sql
security definer
set search_path = ''
as $$
  update public.consults c set
    status        = case when c.status = 'active' then 'completed' else 'cancelled' end,
    completed_at  = case when c.status = 'active' then now() else c.completed_at end,
    closed_reason = 'auto_closed'
  where c.status in ('accepted', 'active')
    and greatest(
          coalesce(c.accepted_at, c.requested_at),
          coalesce((select max(m.created_at) from public.messages m where m.consult_id = c.id),
                   coalesce(c.accepted_at, c.requested_at))
        ) < now() - interval '2 hours';
$$;

-- request_consult: also clear idle consults first, so a patient is never blocked by one.
create or replace function public.request_consult(p_doctor_id uuid, p_mode text, p_symptoms text, p_duration text)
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

  if not exists (
    select 1 from public.patient_health h
    where h.patient_id = uid and h.date_of_birth is not null and h.sex is not null and h.allergies_reviewed
  ) then
    raise exception 'Please complete your health profile (age, sex and allergies) first.';
  end if;

  perform public.expire_stale_consults();
  perform public.close_idle_consults();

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

revoke all on function public.end_consult(uuid) from public, anon;
grant execute on function public.end_consult(uuid) to authenticated;
revoke all on function public.close_idle_consults() from public, anon, authenticated;

-- consult_details gains closed_reason (new columns must go at the end of a replaced view).
create or replace view public.consult_details as
select
  c.id, c.patient_id, c.doctor_id, c.status, c.mode, c.symptoms, c.duration,
  c.requested_at, c.expires_at, c.accepted_at, c.completed_at,
  case when c.doctor_id = auth.uid() and c.status = 'requested'
       then split_part(pp.full_name, ' ', 1) else pp.full_name end as patient_name,
  dp.full_name   as doctor_name,
  d.clinic_name  as doctor_clinic,
  d.specialty    as doctor_specialty,
  c.closed_reason
from public.consults c
join public.profiles pp on pp.id = c.patient_id
join public.profiles dp on dp.id = c.doctor_id
join public.doctors d   on d.id = c.doctor_id
where c.patient_id = auth.uid() or c.doctor_id = auth.uid();

-- ---- 2. pg_cron: run the sweeps on a schedule -----------------------------------------------
-- (Supabase runs pg_cron inside the database; nothing else to host.)
create extension if not exists pg_cron;

select cron.schedule('expire-stale-consults', '* * * * *', $$select public.expire_stale_consults()$$);
select cron.schedule('close-idle-consults',   '*/5 * * * *', $$select public.close_idle_consults()$$);

-- ---- 3. Doctors get a minimal health summary -------------------------------------------------
-- Step 6 let a doctor read the whole patient_health row (including emergency contact). Remove
-- that: a doctor can no longer read the table at all, only this view, which exposes ONLY
-- age, sex, blood type, allergies and conditions/medicines. No date of birth, no phone, no
-- emergency contact, no height/weight. It is limited to the caller's own accepted/active
-- consults and only while the patient's "share with my doctor" switch is on.
drop policy "patient_health: doctor reads during consult" on public.patient_health;

create view public.consult_patient_health as
select
  c.id as consult_id,
  h.patient_id,
  extract(year from age(current_date, h.date_of_birth))::int as age,
  h.sex,
  h.blood_type,
  h.allergies,
  h.conditions                       -- "conditions & current medicines" in one field
from public.consults c
join public.patient_health h on h.patient_id = c.patient_id
where c.doctor_id = auth.uid()
  and c.status in ('accepted', 'active')
  and h.share_with_doctor;

grant select on public.consult_patient_health to authenticated;
