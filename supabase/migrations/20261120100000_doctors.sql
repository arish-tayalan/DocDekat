-- Step 4: doctors (clinic details, location, tier) + safe public views

create extension if not exists postgis with schema extensions;

create table public.doctors (
  id                uuid primary key references public.profiles (id) on delete cascade,
  mmc_number        text,
  verified          boolean not null default false,
  specialty         text,
  clinic_name       text,
  clinic_address    text,
  -- PostGIS order is LONGITUDE, latitude: st_makepoint(lng, lat)
  location          extensions.geography(Point, 4326),
  is_online         boolean not null default false,   -- real doctors start offline
  tier              text not null default 'Bronze' check (tier in ('Bronze', 'Silver', 'Gold')),
  avg_reply_minutes numeric(6, 1) check (avg_reply_minutes >= 0),
  followup_rate     numeric(4, 3) check (followup_rate between 0 and 1),
  rating            numeric(2, 1) check (rating between 0 and 5),
  is_sample         boolean not null default false,   -- fake doctors for the prototype
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

create index doctors_location_gix on public.doctors using gist (location);
create unique index doctors_mmc_unique on public.doctors (mmc_number) where mmc_number is not null;

alter table public.doctors enable row level security;

-- A doctor sees and edits only their own row. Everyone else reads doctors through
-- the doctor_directory view below, which exposes public fields only.
create policy "doctors: read own"
  on public.doctors for select
  to authenticated
  using (id = auth.uid());

create policy "doctors: insert own"
  on public.doctors for insert
  to authenticated
  with check (
    id = auth.uid()
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'doctor')
  );

create policy "doctors: update own"
  on public.doctors for update
  to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

-- LAYER 1 (column-level GRANTs): the app can only write these columns.
-- verified, tier, rating, avg_reply_minutes, followup_rate and is_sample are NOT listed,
-- so the database refuses any write to them from a logged-in user.
grant select on public.doctors to authenticated;
grant insert (id, mmc_number, specialty, clinic_name, clinic_address, location, is_online)
  on public.doctors to authenticated;
grant update (mmc_number, specialty, clinic_name, clinic_address, location, is_online)
  on public.doctors to authenticated;

-- LAYER 2 (trigger): same protection even if someone later grants too much.
-- Also: only verified doctors may be online.
-- Runs for app users only; the dashboard, CLI and database functions run as other roles.
create function public.guard_doctor_columns()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then
      if new.verified or new.tier <> 'Bronze' or new.rating is not null
         or new.avg_reply_minutes is not null or new.followup_rate is not null or new.is_sample then
        raise exception 'Protected doctor fields cannot be set from the app';
      end if;
    elsif (new.verified, new.tier, new.rating, new.avg_reply_minutes, new.followup_rate, new.is_sample)
          is distinct from
          (old.verified, old.tier, old.rating, old.avg_reply_minutes, old.followup_rate, old.is_sample) then
      raise exception 'Protected doctor fields cannot be changed from the app';
    end if;

    if new.is_online and not new.verified then
      raise exception 'Only verified doctors can go online';
    end if;
  end if;
  return new;
end;
$$;

create trigger doctors_guard
  before insert or update on public.doctors
  for each row execute function public.guard_doctor_columns();

create trigger doctors_touch
  before update on public.doctors
  for each row execute function public.touch_updated_at();

-- VIEW 1: doctor_directory = what patients may see. Verified doctors only.
-- No phone, no MMC number, no user id beyond the doctor's id. Never any patient data.
-- It runs with the owner's rights on purpose (so it can read the name from profiles),
-- which is safe because it lists only these columns.
create view public.doctor_directory as
select
  d.id,
  p.full_name,
  d.specialty,
  d.clinic_name,
  d.clinic_address,
  extensions.st_y(d.location::extensions.geometry) as clinic_lat,
  extensions.st_x(d.location::extensions.geometry) as clinic_lng,
  d.tier,
  d.rating,
  d.avg_reply_minutes,
  d.is_online,
  d.is_sample
from public.doctors d
join public.profiles p on p.id = d.id
where d.verified;

grant select on public.doctor_directory to authenticated;

-- VIEW 2: doctor_self = my own doctor row with readable latitude/longitude.
-- security_invoker = true, so the RLS "read own" rule above still applies.
create view public.doctor_self
with (security_invoker = true) as
select
  d.id,
  d.mmc_number,
  d.verified,
  d.specialty,
  d.clinic_name,
  d.clinic_address,
  extensions.st_y(d.location::extensions.geometry) as clinic_lat,
  extensions.st_x(d.location::extensions.geometry) as clinic_lng,
  d.is_online,
  d.tier,
  d.rating,
  d.avg_reply_minutes,
  d.followup_rate
from public.doctors d;

grant select on public.doctor_self to authenticated;
