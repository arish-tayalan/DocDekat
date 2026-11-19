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
  d1 uuid := 'ffffffff-0000-4000-8000-000000000201';
  d2 uuid := 'ffffffff-0000-4000-8000-000000000202';
  d3 uuid := 'ffffffff-0000-4000-8000-000000000203';  -- offline
  c1 text := 'nullif(current_setting(''t.c1'', true), '''')::uuid';   -- P1's latest consult
  c3 text := 'nullif(current_setting(''t.c3'', true), '''')::uuid';   -- P3's stale consult
  t      record;
  n      int;
  ok     boolean;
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
    (p5, '1975-07-07', 'female', true,  true);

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
      ('D1 cannot read P1''s health profile before accepting', 'authenticated', d1, null,
        format('select * from public.patient_health where patient_id = %L', p1), 'zero_rows', null),

      -- ===== accepting =====
      ('D1 accepts (allowed)', 'authenticated', d1, null,
        'select public.accept_consult(' || c1 || ')', 'ok', null),
      ('D1 cannot accept twice', 'authenticated', d1, null,
        'select public.accept_consult(' || c1 || ')', 'error', 'no longer open'),
      ('accepted_at is stored (for the tier calculation)', 'admin', null, null,
        'select * from public.consults where id = ' || c1 || ' and accepted_at is not null and accepted_at >= requested_at', 'rows', null),
      ('D1 can now read P1''s health profile', 'authenticated', d1, null,
        format('select * from public.patient_health where patient_id = %L', p1), 'rows', null),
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
        format('select * from public.patient_health where patient_id = %L', p4), 'zero_rows', null),
      ('D1 cannot read health of a patient with no consult (P5)', 'authenticated', d1, null,
        format('select * from public.patient_health where patient_id = %L', p5), 'zero_rows', null),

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
        format('select * from public.patient_health where patient_id = %L', p1), 'zero_rows', null),
      ('completed_at is stored', 'admin', null, null,
        'select * from public.consults where id = ' || c1 || ' and completed_at is not null', 'rows', null),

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
  raise exception E'RESULT: %\n(Rolled back on purpose; nothing was saved.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    report;
end;
$$;
