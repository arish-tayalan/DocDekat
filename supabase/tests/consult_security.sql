-- TEST: consults, messages and the doctor-reads-health rule are locked down as designed.
--
-- Run:  npx supabase db query --remote --file supabase/tests/consult_security.sql
--
-- HOW IT WORKS (same idea as doctor_protection.sql)
--   * Creates throw-away users: patients P1..P5 and doctors D1 (online), D2 (online),
--     D3 (verified but offline).
--   * Runs each test as the right database role ("authenticated" with that user's id in the
--     JWT claims, or "anon", or the admin role for setup/checks).
--   * ALWAYS ends with an error on purpose: raising an error undoes everything, so no test
--     user or consult is ever saved. Read the report: it starts with
--     "RESULT: ALL n TESTS PASSED" or "RESULT: n of m FAILED".

do $$
declare
  p1 uuid := 'ffffffff-0000-4000-8000-000000000101';  -- health complete, shares with doctor
  p2 uuid := 'ffffffff-0000-4000-8000-000000000102';  -- health INCOMPLETE
  p3 uuid := 'ffffffff-0000-4000-8000-000000000103';  -- health complete, has a stale request
  p4 uuid := 'ffffffff-0000-4000-8000-000000000104';  -- health complete, share_with_doctor = false
  p5 uuid := 'ffffffff-0000-4000-8000-000000000105';  -- health complete, no consult with D1
  p6 uuid := 'ffffffff-0000-4000-8000-000000000106';  -- active consult, will LEAVE
  p7 uuid := 'ffffffff-0000-4000-8000-000000000107';  -- accepted consult, will LEAVE
  p8 uuid := 'ffffffff-0000-4000-8000-000000000108';  -- active consult idle for 3 hours
  p9 uuid := 'ffffffff-0000-4000-8000-000000000109';  -- active consult, old but a message 10 min ago
  p10 uuid := 'ffffffff-0000-4000-8000-00000000010a'; -- accepted consult idle for 3 hours, no messages
  d1 uuid := 'ffffffff-0000-4000-8000-000000000201';
  d2 uuid := 'ffffffff-0000-4000-8000-000000000202';
  d3 uuid := 'ffffffff-0000-4000-8000-000000000203';  -- offline
  c1 text := 'nullif(current_setting(''t.c1'', true), '''')::uuid';   -- P1's latest consult
  c3 text := 'nullif(current_setting(''t.c3'', true), '''')::uuid';   -- P3's stale consult
  t      record;
  n      int;
  ok     boolean;
  extra  text;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
begin
  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (values
    (p1, 'ct.p1@docdekat.invalid', 'patient', 'Alya Rahman'),
    (p2, 'ct.p2@docdekat.invalid', 'patient', 'Ben Tan'),
    (p3, 'ct.p3@docdekat.invalid', 'patient', 'Chandra Devi'),
    (p4, 'ct.p4@docdekat.invalid', 'patient', 'Daniel Lee'),
    (p5, 'ct.p5@docdekat.invalid', 'patient', 'Elena Wong'),
    (p6, 'ct.p6@docdekat.invalid', 'patient', 'Farid Hamid'),
    (p7, 'ct.p7@docdekat.invalid', 'patient', 'Grace Lim'),
    (p8, 'ct.p8@docdekat.invalid', 'patient', 'Hari Nair'),
    (p9, 'ct.p9@docdekat.invalid', 'patient', 'Ina Sari'),
    (p10, 'ct.p10@docdekat.invalid', 'patient', 'Jun Wei'),
    (d1, 'ct.d1@docdekat.invalid', 'doctor',  'Dr. One'),
    (d2, 'ct.d2@docdekat.invalid', 'doctor',  'Dr. Two'),
    (d3, 'ct.d3@docdekat.invalid', 'doctor',  'Dr. Three')
  ) as x(id, email, role, name);

  insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, specialty) values
    (d1, 'CT-1', true, true,  'Clinic One',   'General Practice'),
    (d2, 'CT-2', true, true,  'Clinic Two',   'Family Medicine'),
    (d3, 'CT-3', true, false, 'Clinic Three', 'General Practice');

  insert into public.patient_health (patient_id, date_of_birth, sex, allergies_reviewed, share_with_doctor) values
    (p1, '1990-01-01', 'female', true,  true),
    (p2, '1990-01-01', null,     false, true),   -- no sex, allergies not answered
    (p3, '1985-05-05', 'male',   true,  true),
    (p4, '1980-03-03', 'male',   true,  false),
    (p5, '1975-07-07', 'female', true,  true),
    (p8, '1970-01-01', 'male',   true,  true);

  -- p1 also has the things a doctor must NOT see.
  update public.patient_health
     set emergency_name = 'Secret Contact', emergency_phone = '+60 12-999 0000',
         height_cm = 160, weight_kg = 55, conditions = 'Asthma; salbutamol inhaler', blood_type = 'O+',
         allergies = array['Penicillin']
   where patient_id = p1;

  -- Structural check: the doctor's health view exposes only the minimal columns.
  select string_agg(column_name, ', ') into extra
  from information_schema.columns
  where table_schema = 'public' and table_name = 'consult_patient_health'
    and column_name not in ('consult_id', 'patient_id', 'age', 'sex', 'blood_type', 'allergies', 'conditions');
  total := total + 1;
  if extra is null then
    report := report || E'\nPASS  consult_patient_health has only age, sex, blood type, allergies, conditions';
  else
    failed := failed + 1;
    report := report || E'\nFAIL  consult_patient_health has unexpected columns: ' || extra;
  end if;

  for t in
    select * from (values
      -- label, role, who, pre (admin SQL run first), stmt, expect, needle
      -- ===== no direct writes to consults =====
      ('P1 cannot insert a consult directly', 'authenticated', p1, null::text,
        format('insert into public.consults (patient_id, doctor_id, mode, symptoms, duration) values (%L, %L, %L, %L, %L)', p1, d1, 'chat', 'cough', 'today'),
        'error', 'permission denied'),
      ('P1 cannot update consults directly', 'authenticated', p1, null,
        format('update public.consults set status = %L where patient_id = %L', 'accepted', p1), 'error', 'permission denied'),
      ('P1 cannot delete consults directly', 'authenticated', p1, null,
        format('delete from public.consults where patient_id = %L', p1), 'error', 'permission denied'),

      -- ===== requesting =====
      ('Doctor cannot request a consult', 'authenticated', d1, null,
        format('select public.request_consult(%L, %L, %L, %L)', d2, 'chat', 'headache', 'today'), 'error', 'Only patients'),
      ('P2 (incomplete health profile) is refused', 'authenticated', p2, null,
        format('select public.request_consult(%L, %L, %L, %L)', d1, 'chat', 'headache', 'today'), 'error', 'health profile'),
      ('P4 cannot request a non-doctor', 'authenticated', p4, null,
        format('select public.request_consult(%L, %L, %L, %L)', p2, 'chat', 'headache', 'today'), 'error', 'not available'),
      ('P1 cannot request an OFFLINE doctor', 'authenticated', p1, null,
        format('select public.request_consult(%L, %L, %L, %L)', d3, 'chat', 'sore throat', 'today'), 'error', 'not available'),
      ('P1 invalid mode is refused', 'authenticated', p1, null,
        format('select public.request_consult(%L, %L, %L, %L)', d1, 'telepathy', 'sore throat', 'today'), 'error', 'how you want'),
      ('P1 requests online doctor D1 (allowed)', 'authenticated', p1, null,
        format('select public.request_consult(%L, %L, %L, %L)', d1, 'chat', 'sore throat', 'today'), 'ok', null),
      ('P1 cannot open a second request (one open at a time)', 'authenticated', p1, null,
        format('select public.request_consult(%L, %L, %L, %L)', d2, 'chat', 'sore throat', 'today'), 'error', 'already have an open'),

      -- ===== while "requested": no chat, no health access, strangers see nothing =====
      ('P1 cannot send a message while still requested', 'authenticated', p1, null,
        'insert into public.messages (consult_id, body) values (' || c1 || ', ''hello'')', 'error', 'row-level security'),
      ('P1 cannot accept their own consult', 'authenticated', p1, null,
        'select public.accept_consult(' || c1 || ')', 'error', 'not found'),
      ('D2 (not the chosen doctor) cannot accept', 'authenticated', d2, null,
        'select public.accept_consult(' || c1 || ')', 'error', 'not found'),
      ('D2 cannot see the consult (consults table)', 'authenticated', d2, null,
        'select * from public.consults where id = ' || c1, 'zero_rows', null),
      ('D2 cannot see the consult (consult_details)', 'authenticated', d2, null,
        'select * from public.consult_details where id = ' || c1, 'zero_rows', null),
      ('P2 cannot see another patient''s consult', 'authenticated', p2, null,
        'select * from public.consults where id = ' || c1, 'zero_rows', null),
      ('D1 sees only the patient''s FIRST name before accepting', 'authenticated', d1, null,
        'select * from public.consult_details where id = ' || c1 || ' and patient_name = ''Alya''', 'rows', null),
      ('D1 cannot read P1''s health profile before accepting (table)', 'authenticated', d1, null,
        format('select * from public.patient_health where patient_id = %L', p1), 'zero_rows', null),
      ('D1 cannot see P1''s health summary before accepting (view)', 'authenticated', d1, null,
        format('select * from public.consult_patient_health where patient_id = %L', p1), 'zero_rows', null),

      -- ===== accepting =====
      ('D1 accepts (allowed)', 'authenticated', d1, null,
        'select public.accept_consult(' || c1 || ')', 'ok', null),
      ('D1 cannot accept twice', 'authenticated', d1, null,
        'select public.accept_consult(' || c1 || ')', 'error', 'no longer open'),
      ('accepted_at is stored (for the tier calculation)', 'admin', null, null,
        'select * from public.consults where id = ' || c1 || ' and accepted_at is not null and accepted_at >= requested_at', 'rows', null),
      ('D1 sees the minimal health summary once accepted (age, sex, blood type, allergies, conditions)', 'authenticated', d1, null,
        format('select * from public.consult_patient_health where patient_id = %L and age is not null and sex = %L and blood_type = %L and allergies = array[%L] and conditions like %L', p1, 'female', 'O+', 'Penicillin', 'Asthma%'), 'rows', null),
      ('D1 still cannot read the raw patient_health table, even when accepted', 'authenticated', d1, null,
        format('select * from public.patient_health where patient_id = %L', p1), 'zero_rows', null),
      ('D1 cannot get the emergency phone from the summary view', 'authenticated', d1, null,
        format('select emergency_phone from public.consult_patient_health where patient_id = %L', p1), 'error', 'does not exist'),
      ('D1 cannot get the date of birth from the summary view', 'authenticated', d1, null,
        format('select date_of_birth from public.consult_patient_health where patient_id = %L', p1), 'error', 'does not exist'),
      ('D1 cannot get the emergency contact from the raw table either', 'authenticated', d1, null,
        format('select emergency_name, emergency_phone from public.patient_health where patient_id = %L', p1), 'zero_rows', null),
      ('P1 (the patient) can still read their own full health profile', 'authenticated', p1, null,
        format('select emergency_name, emergency_phone, height_cm from public.patient_health where patient_id = %L', p1), 'rows', null),
      ('a patient gets nothing from the doctor summary view', 'authenticated', p1, null,
        format('select * from public.consult_patient_health where patient_id = %L', p1), 'zero_rows', null),
      ('D2 (other doctor) cannot see the summary', 'authenticated', d2, null,
        format('select * from public.consult_patient_health where patient_id = %L', p1), 'zero_rows', null),
      ('D1 sees the patient''s full name once accepted', 'authenticated', d1, null,
        'select * from public.consult_details where id = ' || c1 || ' and patient_name = ''Alya Rahman''', 'rows', null),

      -- ===== chat =====
      ('P1 sends a message (allowed)', 'authenticated', p1, null,
        'insert into public.messages (consult_id, body) values (' || c1 || ', ''hello doctor'')', 'ok', null),
      ('first message made the consult active', 'authenticated', p1, null,
        'select * from public.consults where id = ' || c1 || ' and status = ''active''', 'rows', null),
      ('P1 cannot spoof sender_id', 'authenticated', p1, null,
        format('insert into public.messages (consult_id, sender_id, body) values (%s, %L, %L)', c1, d1, 'fake'), 'error', 'permission denied'),
      ('P2 (stranger) cannot send into P1''s consult', 'authenticated', p2, null,
        'insert into public.messages (consult_id, body) values (' || c1 || ', ''intruder'')', 'error', 'row-level security'),
      ('P2 (stranger) cannot read P1''s messages', 'authenticated', p2, null,
        'select * from public.messages where consult_id = ' || c1, 'zero_rows', null),
      ('D2 (other doctor) cannot read the messages', 'authenticated', d2, null,
        'select * from public.messages where consult_id = ' || c1, 'zero_rows', null),
      ('P1 cannot edit a message', 'authenticated', p1, null,
        'update public.messages set body = ''x'' where consult_id = ' || c1, 'error', 'permission denied'),
      ('P1 cannot delete a message', 'authenticated', p1, null,
        'delete from public.messages where consult_id = ' || c1, 'error', 'permission denied'),
      ('D1 replies (allowed)', 'authenticated', d1, null,
        'insert into public.messages (consult_id, body) values (' || c1 || ', ''how long has it hurt?'')', 'ok', null),
      ('P1 cannot cancel once active', 'authenticated', p1, null,
        'select public.cancel_consult(' || c1 || ')', 'error', 'no longer be cancelled'),
      ('P1 cannot complete a consult (doctor only)', 'authenticated', p1, null,
        'select public.complete_consult(' || c1 || ')', 'error', 'not found'),

      -- ===== health sharing switch and strangers =====
      ('D1 cannot read health when share_with_doctor is off (P4)', 'authenticated', d1,
        format('insert into public.consults (patient_id, doctor_id, mode, symptoms, duration, status, accepted_at) values (%L, %L, %L, %L, %L, %L, now())', p4, d1, 'chat', 'cough', 'today', 'accepted'),
        format('select * from public.consult_patient_health where patient_id = %L', p4), 'zero_rows', null),
      ('D1 cannot read health of a patient with no consult (P5)', 'authenticated', d1, null,
        format('select * from public.consult_patient_health where patient_id = %L', p5), 'zero_rows', null),

      -- ===== completing =====
      ('D1 completes the consult (allowed)', 'authenticated', d1, null,
        'select public.complete_consult(' || c1 || ')', 'ok', null),
      ('D1 cannot message after completion', 'authenticated', d1, null,
        'insert into public.messages (consult_id, body) values (' || c1 || ', ''one more'')', 'error', 'row-level security'),
      ('P1 cannot message after completion', 'authenticated', p1, null,
        'insert into public.messages (consult_id, body) values (' || c1 || ', ''thanks'')', 'error', 'row-level security'),
      ('P1 can still read the chat history', 'authenticated', p1, null,
        'select * from public.messages where consult_id = ' || c1, 'rows', null),
      ('D1 loses access to health after completion', 'authenticated', d1, null,
        format('select * from public.consult_patient_health where patient_id = %L', p1), 'zero_rows', null),
      ('completed_at is stored', 'admin', null, null,
        'select * from public.consults where id = ' || c1 || ' and completed_at is not null and closed_reason = ''doctor_completed''', 'rows', null),

      -- ===== patient can leave; idle consults auto-close =====
      ('D2 cannot end someone else''s consult', 'authenticated', d2,
        format($f$
          insert into public.consults (patient_id, doctor_id, mode, symptoms, duration, status, accepted_at) values
            (%1$L, %2$L, 'chat', 'cough', 'today', 'active',   now()),
            (%3$L, %2$L, 'chat', 'cough', 'today', 'accepted', now()),
            (%4$L, %2$L, 'chat', 'cough', 'today', 'active',   now() - interval '3 hours'),
            (%5$L, %2$L, 'chat', 'cough', 'today', 'active',   now() - interval '3 hours'),
            (%6$L, %2$L, 'chat', 'cough', 'today', 'accepted', now() - interval '3 hours');
          insert into public.messages (consult_id, sender_id, body, created_at)
            select id, patient_id, 'old message', now() - interval '2.5 hours' from public.consults where patient_id = %4$L;
          insert into public.messages (consult_id, sender_id, body, created_at)
            select id, patient_id, 'recent message', now() - interval '10 minutes' from public.consults where patient_id = %5$L
        $f$, p6, d1, p7, p8, p9, p10),
        format('select public.end_consult((select id from public.consults where patient_id = %L))', p6), 'error', 'not found'),
      ('D1 (the doctor) cannot use the patient''s leave action', 'authenticated', d1, null,
        format('select public.end_consult((select id from public.consults where patient_id = %L))', p6), 'error', 'not found'),
      ('P6 leaves an active consult (allowed)', 'authenticated', p6, null,
        format('select public.end_consult((select id from public.consults where patient_id = %L))', p6), 'ok', null),
      ('P6''s consult is completed with reason patient_left', 'admin', null, null,
        format('select * from public.consults where patient_id = %L and status = %L and closed_reason = %L and completed_at is not null', p6, 'completed', 'patient_left'), 'rows', null),
      ('P6 cannot leave twice', 'authenticated', p6, null,
        format('select public.end_consult((select id from public.consults where patient_id = %L))', p6), 'error', 'not in progress'),
      ('P6 cannot message after leaving', 'authenticated', p6, null,
        format('insert into public.messages (consult_id, body) values ((select id from public.consults where patient_id = %L), %L)', p6, 'hello?'), 'error', 'row-level security'),
      ('P7 leaves an accepted consult (becomes cancelled)', 'authenticated', p7, null,
        format('select public.end_consult((select id from public.consults where patient_id = %L))', p7), 'ok', null),
      ('P7''s consult is cancelled with reason patient_left', 'admin', null, null,
        format('select * from public.consults where patient_id = %L and status = %L and closed_reason = %L', p7, 'cancelled', 'patient_left'), 'rows', null),
      ('P8 requests a new consult: the 3-hour-idle one is auto-closed first', 'authenticated', p8, null,
        format('select public.request_consult(%L, %L, %L, %L)', d2, 'chat', 'headache', 'today'), 'ok', null),
      ('P8''s idle consult was auto-closed (completed, reason auto_closed)', 'admin', null, null,
        format('select * from public.consults where patient_id = %L and status = %L and closed_reason = %L', p8, 'completed', 'auto_closed'), 'rows', null),
      ('a patient cannot call close_idle_consults', 'authenticated', p1, null,
        'select public.close_idle_consults()', 'error', 'permission denied'),
      ('anon cannot call close_idle_consults', 'anon', null, null,
        'select public.close_idle_consults()', 'error', 'permission denied'),
      ('the scheduled job runs close_idle_consults', 'admin', null, null,
        'select public.close_idle_consults()', 'ok', null),
      ('P10''s idle accepted consult (no messages) is cancelled, reason auto_closed', 'admin', null, null,
        format('select * from public.consults where patient_id = %L and status = %L and closed_reason = %L', p10, 'cancelled', 'auto_closed'), 'rows', null),
      ('P9 (message 10 minutes ago) stays active', 'admin', null, null,
        format('select * from public.consults where patient_id = %L and status = %L', p9, 'active'), 'rows', null),

      -- ===== pg_cron schedule =====
      ('pg_cron job: expire_stale_consults every minute', 'admin', null, null,
        'select * from cron.job where jobname = ''expire-stale-consults'' and schedule = ''* * * * *'' and command like ''%expire_stale_consults%''', 'rows', null),
      ('pg_cron job: close_idle_consults every 5 minutes', 'admin', null, null,
        'select * from cron.job where jobname = ''close-idle-consults'' and schedule = ''*/5 * * * *'' and command like ''%close_idle_consults%''', 'rows', null),

      -- ===== expiry (5 minutes) =====
      ('D1 cannot accept an expired request', 'authenticated', d1,
        format('insert into public.consults (patient_id, doctor_id, mode, symptoms, duration, requested_at, expires_at) values (%L, %L, %L, %L, %L, now() - interval ''10 minutes'', now() - interval ''5 minutes'')', p3, d1, 'chat', 'old request', 'today'),
        'select public.accept_consult(' || c3 || ')', 'error', 'expired'),
      ('P3 can request again; the stale request does not block them', 'authenticated', p3, null,
        format('select public.request_consult(%L, %L, %L, %L)', d2, 'chat', 'fever', 'today'), 'ok', null),
      ('the stale request was marked expired', 'authenticated', p3, null,
        format('select * from public.consults where patient_id = %L and status = %L', p3, 'expired'), 'rows', null),

      -- ===== only ONLINE doctors can accept =====
      ('D2 cannot accept while offline', 'authenticated', d2,
        format('insert into public.consults (patient_id, doctor_id, mode, symptoms, duration) values (%L, %L, %L, %L, %L); update public.doctors set is_online = false where id = %L', p5, d2, 'chat', 'rash', 'today', d2),
        format('select public.accept_consult((select id from public.consults where patient_id = %L))', p5), 'error', 'Go online'),
      ('D2 can still pass on a request while offline', 'authenticated', d2, null,
        format('select public.decline_consult((select id from public.consults where patient_id = %L))', p5), 'ok', null),

      -- ===== anonymous (not logged in) =====
      ('anon cannot read consults', 'anon', null, null, 'select * from public.consults', 'error', 'permission denied'),
      ('anon cannot read messages', 'anon', null, null, 'select * from public.messages', 'error', 'permission denied'),
      ('anon cannot read consult_details', 'anon', null, null, 'select * from public.consult_details', 'error', 'permission denied'),
      ('anon cannot call request_consult', 'anon', null, null,
        format('select public.request_consult(%L, %L, %L, %L)', d1, 'chat', 'x y z', 'today'), 'error', 'permission denied')
    ) as v(label, role, who, pre, stmt, expect, needle)
  loop
    -- back to the admin role; run any setup SQL; refresh the "latest consult" ids
    reset role;
    if t.pre is not null then execute t.pre; end if;
    perform set_config('t.c1', coalesce((select id::text from public.consults where patient_id = p1
                                          order by requested_at desc limit 1), ''), true);
    perform set_config('t.c3', coalesce((select id::text from public.consults where patient_id = p3
                                          order by requested_at asc limit 1), ''), true);

    if t.role = 'authenticated' then
      perform set_config('request.jwt.claims', json_build_object('sub', t.who, 'role', 'authenticated')::text, true);
      set local role authenticated;
    elsif t.role = 'anon' then
      perform set_config('request.jwt.claims', '', true);
      set local role anon;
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

  -- Always abort so nothing is saved (test users, consults and messages vanish).
  -- Failures come first: the CLI cuts long error messages, so the important lines go at the top.
  raise exception E'RESULT: %\n%\n(Rolled back on purpose; nothing was saved.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    coalesce((select string_agg(l, E'\n') from unnest(string_to_array(report, E'\n')) l where l like 'FAIL%'), ''),
    report;
end;
$$;
