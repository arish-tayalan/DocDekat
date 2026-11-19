-- SAMPLE DATA ONLY: 10 fake doctors around Johor Bahru for prototype testing.
-- Safe to run more than once (existing sample doctors are updated, not duplicated).
--
-- How it works:
--   profiles.id points to auth.users.id, so each sample doctor needs a fake auth user.
--   Inserting the auth user fires the sign-up trigger, which creates the profile row.
--   Then we add the doctors row with is_sample = true, verified and online.
--   These users have no password and a ".invalid" email, so nobody can log in as them.
--
-- Run:    npx supabase db query --remote --file supabase/seeds/sample_doctors.sql
-- Remove: npx supabase db query --remote --file supabase/seeds/remove_sample_doctors.sql

do $$
declare
  s record;
begin
  for s in
    select * from (values
      -- n, name, specialty, clinic, address, lat, lng, tier, rating, reply_min, followup
      (1,  'Dr. Aisyah Rahman',  'General Practice',  'Klinik Molek Sample',     'Jalan Molek 1/2, Taman Molek, 81100 Johor Bahru',            1.5178, 103.7897, 'Gold',   4.9,  3.5, 0.95),
      (2,  'Dr. Lim Wei Jian',   'Family Medicine',   'Klinik Austin Sample',    'Jalan Austin Height 8/1, Mount Austin, 81100 Johor Bahru',   1.5660, 103.7850, 'Silver', 4.6,  6.0, 0.82),
      (3,  'Dr. Kavitha Nair',   'Dermatology',       'Skin Clinic JB Sample',   'Jalan Wong Ah Fook, 80000 Johor Bahru',                      1.4655, 103.7578, 'Gold',   4.8,  5.0, 0.91),
      (4,  'Dr. Hafiz Ismail',   'General Practice',  'Klinik Johor Jaya Sample','Jalan Dedap 4, Taman Johor Jaya, 81100 Johor Bahru',         1.5420, 103.7930, 'Bronze', 4.2, 14.0, 0.58),
      (5,  'Dr. Tan Mei Ling',   'Internal Medicine', 'Klinik Skudai Sample',    'Jalan Pendidikan, Taman Universiti, 81300 Skudai',           1.5372, 103.6580, 'Silver', 4.5,  8.5, 0.78),
      (6,  'Dr. Siti Aminah',    'Paediatrics',       'Klinik Kanak-Kanak Sample','Jalan Setia Tropika 1/1, 81200 Johor Bahru',                1.5470, 103.7700, 'Silver', 4.7,  7.0, 0.85),
      (7,  'Dr. Rajesh Kumar',   'General Practice',  'Klinik Larkin Sample',    'Jalan Larkin Perdana, 80350 Johor Bahru',                    1.4967, 103.7400, 'Bronze', 4.3, 12.0, 0.64),
      (8,  'Dr. Farah Zulkifli', 'Women''s Health',   'Klinik Wanita Sample',    'Jalan Harmonium, Taman Desa Tebrau, 81100 Johor Bahru',      1.5340, 103.7800, 'Silver', 4.6,  9.0, 0.80),
      -- Further out, to test the radius widening (10 -> 20 -> 50 km)
      (9,  'Dr. Chong Jia Hui',  'Family Medicine',   'Klinik Kulai Sample',     'Jalan Kenanga 29/1, Bandar Indahpura, 81000 Kulai',          1.6560, 103.6000, 'Bronze', 4.4, 15.0, 0.60),
      (10, 'Dr. Ahmad Faizal',   'General Practice',  'Klinik Pasir Gudang Sample','Jalan Perang, Bandar Seri Alam, 81750 Pasir Gudang',       1.4727, 103.8790, 'Bronze', 4.1, 18.0, 0.55)
    ) as t(n, full_name, specialty, clinic_name, clinic_address, lat, lng, tier, rating, reply_min, followup)
  loop
    -- Fixed ids so re-running updates the same rows.
    declare
      uid uuid := ('00000000-0000-4000-8000-0000000000' || lpad(s.n::text, 2, '0'))::uuid;
    begin
      insert into auth.users (
        instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
        raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
        confirmation_token, recovery_token, email_change, email_change_token_new
      ) values (
        '00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated',
        'sample.doctor' || s.n || '@docdekat.invalid', '', now(),
        '{"provider":"email","providers":["email"]}'::jsonb,
        jsonb_build_object('role', 'doctor', 'full_name', s.full_name, 'phone', '+60 7-555 01' || lpad(s.n::text, 2, '0')),
        now(), now(), '', '', '', ''
      )
      on conflict (id) do nothing;   -- the sign-up trigger creates the profiles row

      insert into public.doctors (
        id, mmc_number, verified, specialty, clinic_name, clinic_address, location,
        is_online, tier, avg_reply_minutes, followup_rate, rating, is_sample
      ) values (
        uid, 'SAMPLE-' || lpad(s.n::text, 4, '0'), true, s.specialty, s.clinic_name, s.clinic_address,
        extensions.st_setsrid(extensions.st_makepoint(s.lng, s.lat), 4326)::extensions.geography,
        true, s.tier, s.reply_min, s.followup, s.rating, true
      )
      on conflict (id) do update set
        specialty = excluded.specialty, clinic_name = excluded.clinic_name,
        clinic_address = excluded.clinic_address, location = excluded.location,
        is_online = true, verified = true, tier = excluded.tier,
        avg_reply_minutes = excluded.avg_reply_minutes, followup_rate = excluded.followup_rate,
        rating = excluded.rating, is_sample = true;
    end;
  end loop;
end;
$$;
