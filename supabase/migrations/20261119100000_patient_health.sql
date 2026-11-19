-- Step 3: patient health profile (one row per patient)

create table public.patient_health (
  patient_id          uuid primary key references public.profiles (id) on delete cascade,
  date_of_birth       date,
  sex                 text check (sex in ('female', 'male', 'other')),
  blood_type          text check (blood_type in ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')),
  height_cm           numeric(5, 1) check (height_cm between 30 and 250),
  weight_kg           numeric(5, 1) check (weight_kg between 2 and 400),
  allergies           text[] not null default '{}',
  conditions          text not null default '',
  emergency_name      text,
  emergency_relation  text,
  emergency_phone     text,
  share_with_doctor   boolean not null default true,
  updated_at          timestamptz not null default now()
);

alter table public.patient_health enable row level security;

-- Patients read, create and edit only their own row.
create policy "patient_health: read own"
  on public.patient_health for select
  to authenticated
  using (patient_id = auth.uid());

create policy "patient_health: insert own"
  on public.patient_health for insert
  to authenticated
  with check (
    patient_id = auth.uid()
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'patient')
  );

create policy "patient_health: update own"
  on public.patient_health for update
  to authenticated
  using (patient_id = auth.uid())
  with check (patient_id = auth.uid());

-- GRANTs: this project does not expose new tables automatically.
grant select, insert, update on public.patient_health to authenticated;

-- Keep updated_at fresh on every change.
create function public.touch_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger patient_health_touch
  before update on public.patient_health
  for each row execute function public.touch_updated_at();

-- NOTE: the rule "a doctor may read this row during an accepted/active consult
-- when share_with_doctor is true" is added in step 6, once `consults` exists.
-- Until then no doctor can read any patient_health row.
