-- SAMPLE DATA ONLY: 48 fake doctors for prototype testing: 10 around Johor Bahru, 3 in Kuala Lumpur,
-- and 2-3 in every other state and federal territory. All names and clinics are made up.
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
      (10, 'Dr. Ahmad Faizal',   'General Practice',  'Klinik Pasir Gudang Sample','Jalan Perang, Bandar Seri Alam, 81750 Pasir Gudang',       1.4727, 103.8790, 'Bronze', 4.1, 18.0, 0.55),
      -- Kuala Lumpur: so "online doctors anywhere" shows KL names when a patient is far from JB
      (11, 'Dr. Nurul Huda',     'General Practice',  'Klinik Bangsar Sample',   'Jalan Maarof, Bangsar, 59000 Kuala Lumpur',                  3.1290, 101.6710, 'Gold',   4.8,  4.0, 0.93),
      (12, 'Dr. Daniel Wong',    'Family Medicine',   'Klinik Mont Kiara Sample','Jalan Kiara, Mont Kiara, 50480 Kuala Lumpur',                3.1713, 101.6505, 'Silver', 4.6,  7.5, 0.84),
      (13, 'Dr. Priya Subramaniam','Dermatology',     'Skin Clinic KL Sample',   'Jalan Cheras, Taman Connaught, 56000 Kuala Lumpur',          3.0900, 101.7270, 'Silver', 4.5, 10.0, 0.76),

      -- ===== The rest of Malaysia: 2-3 made-up doctors per state / federal territory =====
      -- Kedah
      (14, 'Dr. Zulkifli Hashim',   'General Practice',  'Klinik Anjung Sample',      'Jalan Sultan Badlishah 12, 05000 Alor Setar',              6.1248, 100.3678, 'Silver', 4.5,  8.0, 0.79),
      (15, 'Dr. Noraini Abdullah',  'Paediatrics',       'Klinik Kanak Alor Sample',  'Jalan Stadium 3, Taman Pelangi, 05100 Alor Setar',         6.1190, 100.3720, 'Gold',   4.8,  4.5, 0.92),
      (16, 'Dr. Ooi Kah Meng',      'Family Medicine',   'Klinik Merbok Sample',      'Jalan Petri 7, Pekan Baru, 08000 Sungai Petani',           5.6470, 100.4877, 'Bronze', 4.2, 15.0, 0.60),
      -- Kelantan
      (17, 'Dr. Wan Azizah Ismail', 'Women''s Health',   'Klinik Wanita Timur Sample','Jalan Hospital 5, 15200 Kota Bharu',                       6.1254, 102.2381, 'Silver', 4.6,  9.0, 0.81),
      (18, 'Dr. Mohd Faris Daud',   'General Practice',  'Klinik Kubang Sample',      'Jalan Sultanah Zainab 2, 15050 Kota Bharu',                6.1100, 102.2500, 'Bronze', 4.1, 17.0, 0.57),
      -- Melaka
      (19, 'Dr. Lee Siew Ping',     'Internal Medicine', 'Klinik Bandar Hilir Sample','Jalan Laksamana 4, 75000 Melaka City',                    2.1896, 102.2501, 'Gold',   4.7,  5.5, 0.90),
      (20, 'Dr. Shanmugam Pillai',  'General Practice',  'Klinik Ayer Keroh Sample',  'Jalan Lapangan Terbang 9, Ayer Keroh, 75450 Melaka',       2.2650, 102.2900, 'Bronze', 4.3, 13.0, 0.62),
      -- Negeri Sembilan
      (21, 'Dr. Hanis Sulaiman',    'Family Medicine',   'Klinik Seremban Jaya Sample','Jalan Dr Krishnan 6, 70000 Seremban',                      2.7259, 101.9378, 'Silver', 4.6,  7.5, 0.83),
      (22, 'Dr. Vincent Chua',      'Dermatology',       'Skin Care Rasah Sample',    'Jalan Rasah Jaya 11, 70300 Seremban',                      2.7050, 101.9600, 'Silver', 4.4, 11.0, 0.74),
      -- Pahang
      (23, 'Dr. Aizat Rahim',       'General Practice',  'Klinik Teluk Cempedak Sample','Jalan Teluk Sisek 8, 25000 Kuantan',                      3.8077, 103.3260, 'Gold',   4.8,  4.0, 0.94),
      (24, 'Dr. Nadia Karim',       'Paediatrics',       'Klinik Kanak Kuantan Sample','Jalan Tun Ismail 2, Bandar Indera Mahkota, 25200 Kuantan', 3.8300, 103.3050, 'Silver', 4.5,  8.5, 0.80),
      (25, 'Dr. Ramesh Nathan',     'Family Medicine',   'Klinik Temerloh Sample',    'Jalan Dato Bahaman 3, 28000 Temerloh',                     3.4500, 102.4167, 'Bronze', 4.2, 16.0, 0.59),
      -- Penang
      (26, 'Dr. Tan Hui Ling',      'Internal Medicine', 'Klinik Pulau Sample',       'Lebuh Chulia 20, 10200 George Town',                       5.4141, 100.3288, 'Gold',   4.9,  3.5, 0.96),
      (27, 'Dr. Mariam Yusof',      'Dermatology',       'Skin Studio Gurney Sample', 'Jalan Burma 15, 10050 George Town',                        5.4300, 100.3150, 'Silver', 4.6,  7.0, 0.85),
      (28, 'Dr. Kenneth Goh',       'General Practice',  'Klinik Perai Sample',       'Jalan Rozhan 4, 14000 Bukit Mertajam',                     5.3630, 100.4667, 'Bronze', 4.3, 14.0, 0.63),
      -- Perak
      (29, 'Dr. Suresh Menon',      'General Practice',  'Klinik Lahat Sample',       'Jalan Raja Dr Nazrin Shah 9, 30250 Ipoh',                  4.5975, 101.0901, 'Silver', 4.5,  8.0, 0.78),
      (30, 'Dr. Fong Mei Yee',      'Women''s Health',   'Klinik Wanita Ipoh Sample', 'Jalan Sultan Idris Shah 14, 30000 Ipoh',                   4.6100, 101.0700, 'Gold',   4.8,  5.0, 0.91),
      (31, 'Dr. Azlan Mansor',      'Family Medicine',   'Klinik Larut Sample',       'Jalan Kota 6, 34000 Taiping',                              4.8500, 100.7333, 'Bronze', 4.1, 18.0, 0.55),
      -- Perlis
      (32, 'Dr. Syafiqah Omar',     'General Practice',  'Klinik Utara Sample',       'Jalan Kangar-Alor Setar 21, 01000 Kangar',                 6.4414, 100.1986, 'Silver', 4.4,  9.5, 0.76),
      (33, 'Dr. Hassan Abu Bakar',  'Internal Medicine', 'Klinik Padang Besar Sample','Jalan Besar 2, 01000 Kangar',                              6.4300, 100.2100, 'Bronze', 4.2, 15.5, 0.61),
      -- Sabah
      (34, 'Dr. Jenny Gimbang',     'Family Medicine',   'Klinik Teluk Likas Sample', 'Jalan Tuaran 12, 88450 Kota Kinabalu',                     5.9804, 116.0735, 'Gold',   4.7,  5.0, 0.89),
      (35, 'Dr. Albert Majanil',    'Paediatrics',       'Klinik Kanak Likas Sample', 'Jalan Lintas 8, Luyang, 88300 Kota Kinabalu',              5.9500, 116.0900, 'Silver', 4.5,  9.0, 0.79),
      (36, 'Dr. Lau Chee Keong',    'General Practice',  'Klinik Sandakan Sample',    'Jalan Tiga 5, 90000 Sandakan',                             5.8394, 118.1172, 'Bronze', 4.2, 16.0, 0.58),
      -- Sarawak
      (37, 'Dr. Rina Jugah',        'General Practice',  'Klinik Satok Sample',       'Jalan Satok 17, 93400 Kuching',                            1.5535, 110.3593, 'Silver', 4.6,  7.0, 0.82),
      (38, 'Dr. Ivan Ting',         'Internal Medicine', 'Klinik Padungan Sample',    'Jalan Padungan 22, 93100 Kuching',                         1.5450, 110.3650, 'Gold',   4.8,  4.5, 0.93),
      (39, 'Dr. Salma Bujang',      'Family Medicine',   'Klinik Miri Sample',        'Jalan Merbau 10, 98000 Miri',                              4.3995, 113.9914, 'Bronze', 4.3, 14.5, 0.62),
      -- Selangor
      (40, 'Dr. Farhana Aziz',      'General Practice',  'Klinik Seksyen 7 Sample',   'Jalan Plumbum 7/3, Seksyen 7, 40000 Shah Alam',            3.0738, 101.5183, 'Silver', 4.5,  8.0, 0.80),
      (41, 'Dr. Jeevan Raj',        'Family Medicine',   'Klinik SS2 Sample',         'Jalan SS 2/24, 47300 Petaling Jaya',                       3.1073, 101.6067, 'Gold',   4.9,  3.0, 0.97),
      (42, 'Dr. Chen Yu Xuan',      'Paediatrics',       'Klinik Kanak Klang Sample', 'Jalan Tengku Kelana 13, 41000 Klang',                      3.0449, 101.4455, 'Silver', 4.4, 10.5, 0.73),
      -- Terengganu
      (43, 'Dr. Mohd Hakim Zain',   'General Practice',  'Klinik Pantai Sample',      'Jalan Sultan Ismail 9, 20200 Kuala Terengganu',            5.3296, 103.1370, 'Silver', 4.5,  8.5, 0.77),
      (44, 'Dr. Aishah Long',       'Women''s Health',   'Klinik Wanita Terengganu Sample','Jalan Kuala Ibai 5, 20400 Kuala Terengganu',          5.3100, 103.1500, 'Bronze', 4.2, 15.0, 0.60),
      -- Putrajaya
      (45, 'Dr. Irfan Kamal',       'Internal Medicine', 'Klinik Presint 8 Sample',   'Jalan P8 A, Presint 8, 62250 Putrajaya',                   2.9264, 101.6964, 'Gold',   4.8,  4.0, 0.94),
      (46, 'Dr. Lina Mahadzir',     'Family Medicine',   'Klinik Presint 16 Sample',  'Jalan P16 B, Presint 16, 62150 Putrajaya',                 2.9400, 101.7200, 'Silver', 4.6,  6.5, 0.84),
      -- Labuan
      (47, 'Dr. Rahmat Sulong',     'General Practice',  'Klinik Pulau Labuan Sample','Jalan Merdeka 4, 87000 Labuan',                            5.2831, 115.2308, 'Silver', 4.4, 10.0, 0.75),
      (48, 'Dr. Grace Liew',        'Family Medicine',   'Klinik Victoria Sample',    'Jalan Tun Mustapha 8, 87000 Labuan',                       5.2750, 115.2400, 'Bronze', 4.1, 19.0, 0.54)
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
        is_online, tier, avg_reply_minutes, followup_rate, rating, is_sample,
        rating_count, tier_provisional
      ) values (
        uid, 'SAMPLE-' || lpad(s.n::text, 4, '0'), true, s.specialty, s.clinic_name, s.clinic_address,
        extensions.st_setsrid(extensions.st_makepoint(s.lng, s.lat), 4326)::extensions.geography,
        true, s.tier, s.reply_min, s.followup, s.rating, true,
        case s.tier when 'Gold' then 40 when 'Silver' then 22 else 9 end, false   -- believable rating count; not "New"
      )
      on conflict (id) do update set
        specialty = excluded.specialty, clinic_name = excluded.clinic_name,
        clinic_address = excluded.clinic_address, location = excluded.location,
        is_online = true, verified = true, tier = excluded.tier,
        avg_reply_minutes = excluded.avg_reply_minutes, followup_rate = excluded.followup_rate,
        rating = excluded.rating, is_sample = true,
        rating_count = excluded.rating_count, tier_provisional = false;
    end;
  end loop;
end;
$$;
