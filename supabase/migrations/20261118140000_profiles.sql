-- Step 2: profiles table (one row per user, id = auth.users.id)

create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  role        text not null default 'patient'
              check (role in ('patient', 'doctor', 'admin')),
  full_name   text not null default '',
  phone       text,
  created_at  timestamptz not null default now()
);

alter table public.profiles enable row level security;

-- A user can read their own profile.
-- (Public doctor fields for other users get added in the doctors step.)
create policy "profiles: read own"
  on public.profiles for select
  to authenticated
  using (id = auth.uid());

-- A user can edit their own profile...
create policy "profiles: update own"
  on public.profiles for update
  to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

-- ...but only these columns. Nobody can change their own role from the app.
-- No insert/delete policies: rows are created by the trigger below.
revoke update on public.profiles from authenticated, anon;
grant update (full_name, phone) on public.profiles to authenticated;

-- Create the profile automatically when someone signs up.
-- The app sends role + full_name as sign-up metadata. Only 'patient' or
-- 'doctor' is accepted; anything else (including 'admin') becomes 'patient'.
create function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, role, full_name, phone)
  values (
    new.id,
    case when new.raw_user_meta_data ->> 'role' = 'doctor' then 'doctor' else 'patient' end,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    nullif(new.raw_user_meta_data ->> 'phone', '')
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();
