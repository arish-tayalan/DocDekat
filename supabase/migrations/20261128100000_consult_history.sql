-- Consult history for patients and doctors, and "remove from my list".
--
-- * my_consult_history: the caller's finished consults only (a view filtered by auth.uid()).
--     Patients see completed, cancelled, declined and expired ones. Doctors see the ones they
--     actually accepted (a request they passed on or let expire is not "history").
-- * Hiding is PER USER and never deletes anything: one row in consult_hidden per (user, consult).
--     The other person still sees the consult. Messages, records, MCs, prescriptions, follow-ups and
--     ratings are not touched. Real deletion (a PDPA request) is an admin process, done later.
-- * Nothing else changes in who can read what. Already true, and covered by tests/history_security.sql:
--     - no new messages once a consult has ended (the insert policy needs accepted/active),
--     - a doctor reads a patient's health summary only during an accepted/active consult
--       (consult_patient_health), never afterwards.

-- ---- 1. Who has hidden what ------------------------------------------------------------------
create table public.consult_hidden (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  consult_id uuid not null references public.consults (id) on delete cascade,
  hidden_at  timestamptz not null default now(),
  primary key (user_id, consult_id)
);

alter table public.consult_hidden enable row level security;

create policy "consult_hidden: read own"
  on public.consult_hidden for select
  to authenticated
  using (user_id = auth.uid());

grant select on public.consult_hidden to authenticated;   -- read only; changes go through the functions below

-- ---- 2. Hide / restore ------------------------------------------------------------------------
-- Only a person in the consult, and only once it is over (an open consult cannot be hidden).
create function public.hide_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  c   public.consults;
begin
  if uid is null then raise exception 'Please log in.'; end if;
  select * into c from public.consults where id = p_id and (patient_id = uid or doctor_id = uid);
  if not found then raise exception 'Consult not found.'; end if;
  if c.status not in ('completed', 'cancelled', 'declined', 'expired') then
    raise exception 'You can only remove a consult from your list once it has ended.';
  end if;
  insert into public.consult_hidden (user_id, consult_id) values (uid, p_id)
  on conflict (user_id, consult_id) do nothing;
end;
$$;

create function public.unhide_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Please log in.'; end if;
  delete from public.consult_hidden where user_id = uid and consult_id = p_id;   -- only ever your own row
end;
$$;

revoke all on function public.hide_consult(uuid)   from public, anon;
revoke all on function public.unhide_consult(uuid) from public, anon;
grant execute on function public.hide_consult(uuid)   to authenticated;
grant execute on function public.unhide_consult(uuid) to authenticated;

-- ---- 3. The list ------------------------------------------------------------------------------
-- A security-definer view (like consult_details): it can read both names, but only returns the
-- caller's own consults. "hidden" is the caller's own flag, never the other person's.
create view public.my_consult_history as
select
  c.id,
  c.status,
  c.mode,
  c.symptoms,
  c.duration,
  c.requested_at,
  c.completed_at,
  c.closed_reason,
  (c.patient_id = auth.uid())                                  as as_patient,
  case when c.patient_id = auth.uid() then dp.full_name else pp.full_name end as other_name,
  d.clinic_name                                                as doctor_clinic,
  d.specialty                                                  as doctor_specialty,
  (h.user_id is not null)                                      as hidden,
  -- only the patient learns whether their own rating exists; a doctor never sees this flag
  (c.patient_id = auth.uid()
    and exists (select 1 from public.feedback f where f.consult_id = c.id))   as rated
from public.consults c
join public.profiles pp on pp.id = c.patient_id
join public.profiles dp on dp.id = c.doctor_id
join public.doctors d   on d.id = c.doctor_id
left join public.consult_hidden h on h.consult_id = c.id and h.user_id = auth.uid()
where (
        (c.patient_id = auth.uid() and c.status in ('completed', 'cancelled', 'declined', 'expired'))
     or (c.doctor_id  = auth.uid() and c.accepted_at is not null and c.status in ('completed', 'cancelled'))
      );

revoke all on public.my_consult_history from public, anon;
grant select on public.my_consult_history to authenticated;

-- ---- 4. A consult you removed from your list no longer nags you to rate it ----------------------
create or replace function public.consults_awaiting_feedback()
returns table (consult_id uuid, doctor_name text, doctor_clinic text, completed_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select c.id, p.full_name, d.clinic_name, c.completed_at
  from public.consults c
  join public.profiles p on p.id = c.doctor_id
  join public.doctors d on d.id = c.doctor_id
  where c.patient_id = auth.uid()
    and c.status = 'completed'
    and c.completed_at > now() - interval '14 days'
    and exists (select 1 from public.messages m where m.consult_id = c.id and m.sender_id = c.doctor_id)
    and not exists (select 1 from public.feedback f where f.consult_id = c.id)
    and not exists (select 1 from public.consult_hidden h where h.consult_id = c.id and h.user_id = auth.uid())
  order by c.completed_at desc;
$$;
