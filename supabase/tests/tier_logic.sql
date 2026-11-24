-- TEST: the doctor TIER calculation (quality, not volume) and its guardrails.
--
-- Run:  npx supabase db query --remote --yes --file supabase/tests/tier_logic.sql
--
-- It builds fixed scenarios (throw-away doctors with made-up consults, ratings, replies and
-- follow-ups), runs the real calculation, and checks the outcome:
--   * a new doctor with one bad rating stays "New" (provisional) and is not ranked down
--   * no tier before 10 consults AND 5 ratings
--   * tiers move one step at a time, at most once per 24 hours
--   * one bad rating cannot demote a Gold doctor; demotion needs a 5-point buffer
--   * unanswered requests count as the maximum reply time; passes count as neither good nor bad
--   * too few finished follow-ups = neutral; patient cancellations are not held against the doctor
--   * MORE PATIENTS DO NOT RAISE THE TIER: a huge-volume doctor with mediocre ratings does not beat a
--     small doctor with excellent ones, and equal quality gives the same tier at 12 or 40 consults
--   * sample doctors are never recalculated; app users cannot call the calculation or read the settings
--
-- Like the other test files it ALWAYS ends with an error on purpose so nothing is saved. Read the report:
-- "RESULT: ALL n TESTS PASSED" (or "n of m FAILED"), failures listed first.

do $$
declare
  p   uuid := 'ffffffff-0000-4000-8000-000000002001';   -- a patient
  pb  uuid := 'ffffffff-0000-4000-8000-000000002002';   -- another patient
  d_new   uuid := 'ffffffff-0000-4000-8000-000000002101';
  d_g1    uuid := 'ffffffff-0000-4000-8000-000000002102';
  d_g2    uuid := 'ffffffff-0000-4000-8000-000000002103';
  d_g3    uuid := 'ffffffff-0000-4000-8000-000000002104';
  d_cool  uuid := 'ffffffff-0000-4000-8000-000000002105';
  d_gold  uuid := 'ffffffff-0000-4000-8000-000000002106';
  d_hyst  uuid := 'ffffffff-0000-4000-8000-000000002107';
  d_exp   uuid := 'ffffffff-0000-4000-8000-000000002108';
  d_pass  uuid := 'ffffffff-0000-4000-8000-000000002109';
  d_fu1   uuid := 'ffffffff-0000-4000-8000-00000000210a';
  d_fu2   uuid := 'ffffffff-0000-4000-8000-00000000210b';
  d_a     uuid := 'ffffffff-0000-4000-8000-00000000210c';   -- small volume, excellent
  d_b     uuid := 'ffffffff-0000-4000-8000-00000000210d';   -- bigger volume, same quality as d_a
  d_big   uuid := 'ffffffff-0000-4000-8000-00000000210e';   -- huge volume, mediocre
  d_reset uuid := 'ffffffff-0000-4000-8000-00000000210f';
  d_samp  uuid := 'ffffffff-0000-4000-8000-000000002110';   -- a SAMPLE doctor
  ids uuid[];
  i   int;
  t      record;
  n      int;
  ok     boolean;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
  -- shorthand for the tests below
  doc text := 'select * from public.doctors where id = ';
  inp text := 'public.compute_tier_inputs(';
begin
  ids := array[d_new, d_g1, d_g2, d_g3, d_cool, d_gold, d_hyst, d_exp, d_pass, d_fu1, d_fu2, d_a, d_b, d_big, d_reset, d_samp];

  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         'tl.' || x.id || '@docdekat.invalid', '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (
    select p as id, 'patient' as role, 'Patient One' as name
    union all select pb, 'patient', 'Patient Two'
    union all select u, 'doctor', 'Dr Test' from unnest(ids) as u
  ) as x;

  for i in 1 .. array_length(ids, 1) loop
    insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, specialty)
    values (ids[i], 'TL-' || i, false, false, 'Clinic ' || i, 'General Practice');
  end loop;

  -- A doctor who can be found by the patient search (for the nearby_doctors check).
  update public.doctors
     set verified = true, is_online = true,
         location = extensions.st_setsrid(extensions.st_makepoint(103.7, 1.5), 4326)::extensions.geography
   where id = d_g3;

  -- The sample doctor: seeded values that must never change.
  update public.doctors
     set is_sample = true, tier = 'Gold', rating = 4.9, rating_count = 40, tier_provisional = false
   where id = d_samp;

  -- Build scenarios with the triggers switched off, so we decide when the calculation runs.
  alter table public.consults disable trigger consults_tier_recalc;
  alter table public.feedback disable trigger feedback_tier_recalc;
  alter table public.visits   disable trigger visits_tier_recalc;

  -- __t_make(doctor, patient, completed consults, reply minutes, how many get a rating, the rating,
  --          expired requests, declined requests, age offset in hours: bigger = older)
  execute $f$
    create function public.__t_make(d uuid, pt uuid, n_done int, reply_min numeric, n_rated int, rate int,
                                    n_exp int, n_decl int, base int)
    returns void language plpgsql as $g$
    begin
      insert into public.consults (patient_id, doctor_id, mode, symptoms, duration, status,
                                   requested_at, accepted_at, responded_at, completed_at)
      select pt, d, 'chat', 'test symptoms', 'today', 'completed',
             now() - ((g + base) * interval '1 hour'),
             now() - ((g + base) * interval '1 hour') + reply_min * interval '1 minute',
             now() - ((g + base) * interval '1 hour') + reply_min * interval '1 minute',
             now() - ((g + base) * interval '1 hour') + (reply_min + 10) * interval '1 minute'
      from generate_series(1, n_done) g;

      -- the doctor took part in each (so they count as real consults and can be rated)
      insert into public.messages (consult_id, sender_id, body, created_at)
      select c.id, d, 'hi', c.accepted_at + interval '1 minute'
      from public.consults c
      where c.doctor_id = d and c.status = 'completed'
        and not exists (select 1 from public.messages m where m.consult_id = c.id);

      insert into public.feedback (consult_id, patient_id, doctor_id, rating, created_at)
      select c.id, pt, d, rate, c.completed_at + interval '1 minute'
      from (select cc.id, cc.completed_at from public.consults cc
            where cc.doctor_id = d and cc.status = 'completed'
              and not exists (select 1 from public.feedback f where f.consult_id = cc.id)
            order by cc.requested_at desc limit n_rated) c;

      insert into public.consults (patient_id, doctor_id, mode, symptoms, duration, status, requested_at, expires_at)
      select pt, d, 'chat', 'test symptoms', 'today', 'expired',
             now() - ((g + base + 500) * interval '1 hour'),
             now() - ((g + base + 500) * interval '1 hour') + interval '5 minutes'
      from generate_series(1, n_exp) g;

      insert into public.consults (patient_id, doctor_id, mode, symptoms, duration, status, requested_at, responded_at)
      select pt, d, 'chat', 'test symptoms', 'today', 'declined',
             now() - ((g + base + 900) * interval '1 hour'),
             now() - ((g + base + 900) * interval '1 hour') + interval '30 seconds'
      from generate_series(1, n_decl) g;
    end;
    $g$
  $f$;

  -- __t_visits(doctor, patient, completed, cancelled by the doctor, cancelled by the system, cancelled by the patient)
  execute $f$
    create function public.__t_visits(d uuid, pt uuid, n_ok int, n_doc int, n_sys int, n_pat int)
    returns void language plpgsql as $g$
    declare
      cid uuid := (select id from public.consults where doctor_id = d and status = 'completed' limit 1);
    begin
      insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, status)
      select cid, pt, d, 'chat', now() + interval '1 day', 'completed' from generate_series(1, n_ok);
      insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, status, cancelled_by)
      select cid, pt, d, 'chat', now() + interval '1 day', 'cancelled', d from generate_series(1, n_doc);
      insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, status, cancelled_by)
      select cid, pt, d, 'chat', now() + interval '1 day', 'cancelled', null from generate_series(1, n_sys);
      insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, status, cancelled_by)
      select cid, pt, d, 'chat', now() + interval '1 day', 'cancelled', pt from generate_series(1, n_pat);
    end;
    $g$
  $f$;

  -- ---- the scenarios ----
  perform public.__t_make(d_new,   p, 1,  1, 1,  1, 0, 0, 100);   -- ONE consult, ONE 1-star rating
  perform public.__t_make(d_g1,    p, 9,  1, 5,  5, 0, 0, 100);   -- 9 consults, 5 ratings   (1 short on consults)
  perform public.__t_make(d_g2,    p, 10, 1, 4,  5, 0, 0, 100);   -- 10 consults, 4 ratings  (1 short on ratings)
  perform public.__t_make(d_g3,    p, 10, 1, 5,  5, 0, 0, 100);   -- 10 consults, 5 ratings  (just enough)
  perform public.__t_make(d_cool,  p, 20, 1, 20, 5, 0, 0, 100);   -- excellent (Gold-level score)
  perform public.__t_make(d_gold,  p, 20, 1, 20, 5, 0, 0, 100);
  perform public.__t_make(d_hyst,  p, 20, 1, 20, 5, 0, 0, 100);
  perform public.__t_make(d_exp,   p, 0,  1, 0,  5, 3, 0, 100);   -- three requests that expired unanswered
  perform public.__t_make(d_pass,  p, 3,  2, 0,  5, 0, 10, 100);  -- 3 replies at 2 min, and 10 passes
  perform public.__t_make(d_fu1,   p, 3,  1, 0,  5, 0, 0, 100);
  perform public.__t_visits(d_fu1, p, 2, 0, 0, 0);                -- only 2 finished follow-ups
  perform public.__t_make(d_fu2,   p, 3,  1, 0,  5, 0, 0, 100);
  perform public.__t_visits(d_fu2, p, 3, 1, 1, 2);                -- 3 done, 1 dropped by doctor, 1 by system, 2 by patient
  perform public.__t_make(d_a,     p, 12,  1, 12,  5, 0, 0, 100); -- small volume, excellent
  perform public.__t_make(d_b,     p, 40,  1, 40,  5, 0, 0, 100); -- bigger volume, same quality
  perform public.__t_make(d_big,   p, 150, 1, 150, 3, 0, 0, 100); -- HUGE volume, mediocre (3 stars)
  perform public.__t_make(d_reset, p, 2,  1, 2,  5, 0, 0, 100);
  update public.doctors set tier = 'Silver', tier_provisional = false where id = d_reset;   -- wrongly "established"
  perform public.__t_make(d_samp,  p, 3,  1, 3,  1, 0, 0, 100);   -- bad data that must be ignored for a sample doctor

  for t in
    select * from (values
      -- label, role, who, pre (admin SQL run first), stmt, expect, needle
      -- (expect: ok = 1 row/affected, rows = 1+, zero_rows, error)

      -- ===== a new doctor is not judged on one rating =====
      ('NEW doctor, 1 consult, one 1-star: stays Bronze and "New" (provisional)', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_new),
        doc || quote_literal(d_new) || ' and tier = ''Bronze'' and tier_provisional', 'rows', null),
      ('...the lone rating is counted but no average is shown yet', 'admin', null, null,
        doc || quote_literal(d_new) || ' and rating is null and rating_count = 1', 'rows', null),

      -- ===== the minimum before any tier =====
      ('9 consults + 5 ratings: still New (too few consults)', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_g1),
        doc || quote_literal(d_g1) || ' and tier_provisional', 'rows', null),
      ('10 consults + 4 ratings: still New (too few ratings)', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_g2),
        doc || quote_literal(d_g2) || ' and tier_provisional', 'rows', null),
      ('10 consults + 5 ratings: a real tier now, and the real average (5.0) is shown', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_g3),
        doc || quote_literal(d_g3) || ' and not tier_provisional and rating = 5.0 and rating_count = 5', 'rows', null),
      ('an "established" doctor who has too little data is put back to New', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_reset),
        doc || quote_literal(d_reset) || ' and tier = ''Bronze'' and tier_provisional', 'rows', null),

      -- ===== one step at a time, at most once per 24 hours =====
      ('excellent new-to-tiers doctor (Gold-level score) only reaches Silver first', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_cool),
        doc || quote_literal(d_cool) || ' and tier = ''Silver'' and not tier_provisional and tier_score >= 80', 'rows', null),
      ('...the change is written to the tier history with the numbers behind it', 'admin', null, null,
        format('select * from public.tier_history where doctor_id = %L and old_tier = %L and new_tier = %L and inputs ? %L', d_cool, 'Bronze', 'Silver', 'score'), 'rows', null),
      ('...and a second calculation right away does NOT promote again (24-hour cooldown)', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_cool),
        doc || quote_literal(d_cool) || ' and tier = ''Silver''', 'rows', null),
      ('after the cooldown it moves to Gold', 'admin', null,
        format('update public.tier_history set created_at = now() - interval ''2 days'' where doctor_id = %L; select public.recalculate_doctor_tier(%L)', d_cool, d_cool),
        doc || quote_literal(d_cool) || ' and tier = ''Gold''', 'rows', null),

      -- ===== one bad rating cannot demote =====
      ('a Gold doctor with excellent data stays Gold', 'admin', null,
        format('update public.doctors set tier = %L, tier_provisional = false where id = %L; select public.recalculate_doctor_tier(%L)', 'Gold', d_gold, d_gold),
        doc || quote_literal(d_gold) || ' and tier = ''Gold''', 'rows', null),
      ('...one new 1-star rating does not demote them', 'admin', null,
        format('select public.__t_make(%L, %L, 1, 1, 1, 1, 0, 0, 0); select public.recalculate_doctor_tier(%L)', d_gold, p, d_gold),
        doc || quote_literal(d_gold) || ' and tier = ''Gold'' and rating_count = 21', 'rows', null),

      -- ===== demotion needs a buffer below the line =====
      ('score a little under the Gold line (within the 5-point buffer): stays Gold', 'admin', null,
        format('update public.doctors set tier = %L, tier_provisional = false where id = %L; select public.recalculate_doctor_tier(%L); update public.tier_config set gold_at = (select tier_score from public.doctors where id = %L) + 3', 'Gold', d_hyst, d_hyst, d_hyst),
        'select public.recalculate_doctor_tier(' || quote_literal(d_hyst) || ')', 'ok', null),
      ('...still Gold after recalculating inside the buffer', 'admin', null, null,
        doc || quote_literal(d_hyst) || ' and tier = ''Gold''', 'rows', null),
      ('score clearly below the Gold line (more than 5 points): drops one step to Silver', 'admin', null,
        format('update public.tier_config set gold_at = (select tier_score from public.doctors where id = %L) + 10; select public.recalculate_doctor_tier(%L)', d_hyst, d_hyst),
        doc || quote_literal(d_hyst) || ' and tier = ''Silver''', 'rows', null),

      -- ===== reply time =====
      ('3 unanswered (expired) requests count as the 5-minute maximum', 'admin', null, 'update public.tier_config set gold_at = 80',   -- undo the line moved above
        'select 1 where (' || inp || quote_literal(d_exp) || ')->>''reply_samples'')::int = 3 and (' || inp || quote_literal(d_exp) || ')->>''reply_median'')::numeric = 5 and (' || inp || quote_literal(d_exp) || ')->>''reply_score'')::numeric = 0', 'ok', null),
      ('passes are neither good nor bad: 10 passes + 3 replies at 2 min = median 2 from 3 samples', 'admin', null, null,
        'select 1 where (' || inp || quote_literal(d_pass) || ')->>''reply_samples'')::int = 3 and (' || inp || quote_literal(d_pass) || ')->>''reply_median'')::numeric = 2', 'ok', null),

      -- ===== follow-ups =====
      ('fewer than 3 finished follow-ups: no rate yet, neutral score', 'admin', null, null,
        'select 1 where (' || inp || quote_literal(d_fu1) || ')->>''followups_closed'')::int = 2 and (' || inp || quote_literal(d_fu1) || ')->>''followup_rate'') is null and (' || inp || quote_literal(d_fu1) || ')->>''followup_score'')::numeric = 75', 'ok', null),
      ('3 done + 1 dropped by doctor + 1 by system = 60%; the 2 the patient cancelled do not count', 'admin', null, null,
        'select 1 where (' || inp || quote_literal(d_fu2) || ')->>''followups_closed'')::int = 5 and (' || inp || quote_literal(d_fu2) || ')->>''followup_rate'')::numeric = 0.6', 'ok', null),

      -- ===== MORE PATIENTS DO NOT RAISE THE TIER =====
      ('same quality at 12 and at 40 consults: same tier (Silver)', 'admin', null,
        format('select public.recalculate_doctor_tier(%L); select public.recalculate_doctor_tier(%L)', d_a, d_b),
        'select 1 where (select tier from public.doctors where id = ' || quote_literal(d_a) || ') = (select tier from public.doctors where id = ' || quote_literal(d_b) || ') and (select tier from public.doctors where id = ' || quote_literal(d_a) || ') = ''Silver''', 'ok', null),
      ('...and their scores differ by only the small smoothing effect (under 5 points)', 'admin', null, null,
        'select 1 where abs((select tier_score from public.doctors where id = ' || quote_literal(d_a) || ') - (select tier_score from public.doctors where id = ' || quote_literal(d_b) || ')) < 5', 'ok', null),
      ('a doctor with 150 consults but mediocre ratings does NOT reach Gold', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_big),
        doc || quote_literal(d_big) || ' and tier <> ''Gold''', 'rows', null),
      ('...and scores LOWER than the small doctor with excellent ratings', 'admin', null, null,
        'select 1 where (select tier_score from public.doctors where id = ' || quote_literal(d_big) || ') < (select tier_score from public.doctors where id = ' || quote_literal(d_a) || ')', 'ok', null),
      ('only the most recent 30 ratings are used (the 150-consult doctor uses 30)', 'admin', null, null,
        'select 1 where (' || inp || quote_literal(d_big) || ')->>''feedback_samples'')::int = 30', 'ok', null),

      -- ===== sample doctors are never recalculated =====
      ('a sample doctor keeps its seeded tier, rating and count', 'admin', null,
        format('select public.recalculate_doctor_tier(%L)', d_samp),
        doc || quote_literal(d_samp) || ' and tier = ''Gold'' and rating = 4.9 and rating_count = 40 and not tier_provisional', 'rows', null),
      ('recalculating everyone leaves sample doctors alone too', 'admin', null,
        'select public.recalculate_all_tiers()',
        doc || quote_literal(d_samp) || ' and tier = ''Gold'' and rating = 4.9 and rating_count = 40', 'rows', null),

      -- ===== the app cannot touch any of it =====
      ('a doctor cannot run the calculation', 'authenticated', d_g3, null,
        format('select public.recalculate_doctor_tier(%L)', d_g3), 'error', 'permission denied'),
      ('a patient cannot run the calculation for everyone', 'authenticated', p, null,
        'select public.recalculate_all_tiers()', 'error', 'permission denied'),
      ('a doctor cannot peek at the raw inputs function', 'authenticated', d_g3, null,
        format('select public.compute_tier_inputs(%L)', d_g3), 'error', 'permission denied'),
      ('anon cannot run the calculation', 'anon', null, null,
        format('select public.recalculate_doctor_tier(%L)', d_g3), 'error', 'permission denied'),
      ('a doctor cannot read the tier settings', 'authenticated', d_g3, null,
        'select * from public.tier_config', 'error', 'permission denied'),
      ('a doctor cannot change the tier settings', 'authenticated', d_g3, null,
        'update public.tier_config set silver_at = 0', 'error', 'permission denied'),
      ('a doctor cannot read the tier history table', 'authenticated', d_g3, null,
        'select * from public.tier_history', 'error', 'permission denied'),
      ('a doctor cannot set their own score', 'authenticated', d_g3, null,
        format('update public.doctors set tier_score = 100 where id = %L', d_g3), 'error', 'permission denied'),
      ('a doctor cannot set their own rating count', 'authenticated', d_g3, null,
        format('update public.doctors set rating_count = 999 where id = %L', d_g3), 'error', 'permission denied'),
      ('a doctor cannot clear their own "New" flag', 'authenticated', d_g3, null,
        format('update public.doctors set tier_provisional = false where id = %L', d_g3), 'error', 'permission denied'),

      -- ===== what the dashboard and the patient search get =====
      ('a doctor gets their own progress: tier, score, inputs and the settings', 'authenticated', d_g3, null,
        'select 1 where (public.my_tier_progress() ->> ''tier'') is not null and (public.my_tier_progress() -> ''inputs'' ->> ''consults'')::int = 10 and (public.my_tier_progress() -> ''config'' ->> ''min_consults'')::int = 10', 'ok', null),
      ('a patient cannot call the doctor progress function', 'authenticated', p, null,
        'select public.my_tier_progress()', 'error', 'Doctors only'),
      ('anon cannot call the doctor progress function', 'anon', null, null,
        'select public.my_tier_progress()', 'error', 'permission denied'),
      ('patients searching see rating count and the New flag from nearby_doctors', 'authenticated', p, null,
        format('select * from public.nearby_doctors(1.5, 103.7, 100) where id = %L and rating_count = 5 and tier_provisional = false', d_g3), 'rows', null)
    ) as v(label, role, who, pre, stmt, expect, needle)
  loop
    reset role;
    if t.pre is not null then execute t.pre; end if;

    if t.role = 'authenticated' then
      perform set_config('request.jwt.claims', json_build_object('sub', t.who, 'role', 'authenticated')::text, true);
      set local role authenticated;
    elsif t.role = 'anon' then
      perform set_config('request.jwt.claims', '', true);
      set local role anon;
    else
      perform set_config('request.jwt.claims', '', true);
    end if;

    total := total + 1;
    begin
      execute t.stmt;
      get diagnostics n = row_count;
      ok := (t.expect = 'ok' and n = 1) or (t.expect = 'rows' and n >= 1) or (t.expect = 'zero_rows' and n = 0);
      detail := 'rows: ' || n;
    exception when others then
      ok := t.expect = 'error' and (t.needle is null or sqlerrm ilike '%' || t.needle || '%');
      detail := sqlstate || ': ' || sqlerrm;
    end;

    if not ok then failed := failed + 1; end if;
    report := report || E'\n' || case when ok then 'PASS  ' else 'FAIL  ' end || t.label || '  -> ' || detail;
  end loop;

  reset role;

  -- Failures come first: the CLI cuts long error messages, so the important lines go at the top.
  raise exception E'RESULT: %\n%\n(Rolled back on purpose; nothing was saved.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    coalesce((select string_agg(l, E'\n') from unnest(string_to_array(report, E'\n')) l where l like 'FAIL%'), ''),
    report;
end;
$$;
