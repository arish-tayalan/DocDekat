-- TEST: follow-up visits. Only the consult's doctor proposes; the patient confirms or asks for a
-- change; every change goes through database functions; strangers see nothing; stale visits close.
--
-- Run:  npx supabase db query --remote --yes --file supabase/tests/visits_security.sql
--
-- Same idea as the other test files: throw-away users, each test runs as the right database role,
-- and the script ALWAYS ends with an error on purpose so nothing is saved. The report starts with
-- "RESULT: ALL n TESTS PASSED" (or "n of m FAILED"), failures listed first.

do $$
declare
  p1 uuid := 'ffffffff-0000-4000-8000-000000000601';
  p2 uuid := 'ffffffff-0000-4000-8000-000000000602';
  d1 uuid := 'ffffffff-0000-4000-8000-000000000701';
  d2 uuid := 'ffffffff-0000-4000-8000-000000000702';
  c1 uuid := 'ffffffff-0000-4000-8000-000000000801';  -- P1-D1 active
  c2 uuid := 'ffffffff-0000-4000-8000-000000000802';  -- P1-D1 completed 2 hours ago
  c3 uuid := 'ffffffff-0000-4000-8000-000000000803';  -- P1-D1 completed 30 hours ago
  c4 uuid := 'ffffffff-0000-4000-8000-000000000804';  -- P2-D1 only requested
  c5 uuid := 'ffffffff-0000-4000-8000-000000000805';  -- P1-D1 cancelled
  q1 text; q2 text; q3 text; q4 text; q5 text;
  v1  text := 'nullif(current_setting(''t.v1'', true), '''')::uuid';    -- the OPEN visit on c1
  v1c text := 'nullif(current_setting(''t.v1c'', true), '''')::uuid';   -- a cancelled visit on c1
  t      record;
  n      int;
  ok     boolean;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
begin
  q1 := quote_literal(c1::text); q2 := quote_literal(c2::text); q3 := quote_literal(c3::text);
  q4 := quote_literal(c4::text); q5 := quote_literal(c5::text);

  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (values
    (p1, 'vt.p1@docdekat.invalid', 'patient', 'Alya Rahman'),
    (p2, 'vt.p2@docdekat.invalid', 'patient', 'Ben Tan'),
    (d1, 'vt.d1@docdekat.invalid', 'doctor',  'Dr. One'),
    (d2, 'vt.d2@docdekat.invalid', 'doctor',  'Dr. Two')
  ) as x(id, email, role, name);

  insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, clinic_address, specialty, location) values
    (d1, 'VT-1', true, true, 'Clinic One', 'Jalan Test 1, 81100 Johor Bahru', 'General Practice',
       extensions.st_setsrid(extensions.st_makepoint(103.76, 1.49), 4326)::extensions.geography),
    (d2, 'VT-2', true, true, 'Clinic Two', 'Jalan Test 2, 81100 Johor Bahru', 'Family Medicine',
       extensions.st_setsrid(extensions.st_makepoint(103.80, 1.52), 4326)::extensions.geography);

  insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration, status, accepted_at, completed_at) values
    (c1, p1, d1, 'chat', 'cough', 'today', 'active',    now(), null),
    (c2, p1, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours',  now() - interval '2 hours'),
    (c3, p1, d1, 'chat', 'cough', 'today', 'completed', now() - interval '31 hours', now() - interval '30 hours'),
    (c4, p2, d1, 'chat', 'cough', 'today', 'requested', null, null),
    (c5, p1, d1, 'chat', 'cough', 'today', 'cancelled', null, null);

  for t in
    select * from (values
      -- label, role, who, pre (admin SQL run first), stmt, expect, needle
      -- (expect: ok = 1 row/affected, rows = 1+, zero_rows, error)

      -- ===== no direct writes =====
      ('D1 cannot insert a visit directly', 'authenticated', d1, null,
        format('insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at) values (%L, %L, %L, %L, now() + interval ''1 day'')', c1, p1, d1, 'chat'), 'error', 'permission denied'),
      ('D1 cannot update a visit directly', 'authenticated', d1, null,
        'update public.visits set status = ''confirmed''', 'error', 'permission denied'),
      ('P1 cannot delete a visit directly', 'authenticated', p1, null,
        'delete from public.visits', 'error', 'permission denied'),
      ('anon cannot read visits', 'anon', null, null, 'select * from public.visits', 'error', 'permission denied'),
      ('anon cannot propose a visit', 'anon', null, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''1 day'', ''chat'', '''')', 'error', 'permission denied'),

      -- ===== who may propose, and when =====
      ('D2 (not the consult''s doctor) cannot propose', 'authenticated', d2, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''2 days'', ''chat'', '''')', 'error', 'consult''s doctor'),
      ('P1 (the patient) cannot propose', 'authenticated', p1, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''2 days'', ''chat'', '''')', 'error', 'consult''s doctor'),
      ('cannot propose on a consult that is only requested', 'authenticated', d1, null,
        'select public.propose_visit(' || q4 || ', now() + interval ''2 days'', ''chat'', '''')', 'error', 'during the consult'),
      ('cannot propose on a cancelled consult', 'authenticated', d1, null,
        'select public.propose_visit(' || q5 || ', now() + interval ''2 days'', ''chat'', '''')', 'error', 'during the consult'),
      ('cannot propose 30 hours after the consult ended', 'authenticated', d1, null,
        'select public.propose_visit(' || q3 || ', now() + interval ''2 days'', ''chat'', '''')', 'error', 'within 24 hours'),
      ('a time in the past is refused', 'authenticated', d1, null,
        'select public.propose_visit(' || q1 || ', now() - interval ''1 hour'', ''chat'', '''')', 'error', 'future'),
      ('a time more than 60 days away is refused', 'authenticated', d1, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''61 days'', ''chat'', '''')', 'error', 'within 60 days'),
      ('an unknown mode is refused', 'authenticated', d1, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''2 days'', ''phone'', '''')', 'error', 'chat, video or clinic'),
      ('a reason over 200 characters is refused', 'authenticated', d1, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''2 days'', ''chat'', repeat(''x'', 201))', 'error', 'too long'),
      ('D1 proposes a clinic follow-up in 2 days (allowed)', 'authenticated', d1, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''2 days'', ''clinic'', ''Review the cough'')', 'ok', null),
      ('only one open follow-up per consult', 'authenticated', d1, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''3 days'', ''chat'', '''')', 'error', 'already has an open'),
      ('the new visit is "proposed" for the right people', 'admin', null, null,
        format('select * from public.visits where consult_id = %L and status = %L and patient_id = %L and doctor_id = %L', c1, 'proposed', p1, d1), 'rows', null),
      ('D1 can propose within 24 hours after the consult ended', 'authenticated', d1, null,
        'select public.propose_visit(' || q2 || ', now() + interval ''5 days'', ''chat'', '''')', 'ok', null),

      -- ===== confirming =====
      ('P2 (stranger) cannot confirm P1''s visit', 'authenticated', p2, null,
        'select public.confirm_visit(' || v1 || ')', 'error', 'not found'),
      ('D1 (the doctor) cannot confirm', 'authenticated', d1, null,
        'select public.confirm_visit(' || v1 || ')', 'error', 'not found'),
      ('P1 confirms (allowed)', 'authenticated', p1, null,
        'select public.confirm_visit(' || v1 || ')', 'ok', null),
      ('P1 cannot confirm twice', 'authenticated', p1, null,
        'select public.confirm_visit(' || v1 || ')', 'error', 'cannot be confirmed'),
      ('confirmed_at is stored', 'admin', null, null,
        'select * from public.visits where id = ' || v1 || ' and status = ''confirmed'' and confirmed_at is not null', 'rows', null),

      -- ===== asking for a change, and the doctor's new time =====
      ('an empty change request is refused', 'authenticated', p1, null,
        'select public.request_visit_change(' || v1 || ', ''   '')', 'error', 'what would suit'),
      ('a change request over 200 characters is refused', 'authenticated', p1, null,
        'select public.request_visit_change(' || v1 || ', repeat(''x'', 201))', 'error', 'what would suit'),
      ('P2 cannot ask for a change on P1''s visit', 'authenticated', p2, null,
        'select public.request_visit_change(' || v1 || ', ''Friday?'')', 'error', 'not found'),
      ('P1 asks for a different time (allowed)', 'authenticated', p1, null,
        'select public.request_visit_change(' || v1 || ', ''Can we do Friday afternoon?'')', 'ok', null),
      ('the request and note are stored', 'admin', null, null,
        'select * from public.visits where id = ' || v1 || ' and status = ''change_requested'' and change_note = ''Can we do Friday afternoon?''', 'rows', null),
      ('D2 cannot re-propose someone else''s visit', 'authenticated', d2, null,
        'select public.repropose_visit(' || v1 || ', now() + interval ''3 days'')', 'error', 'not found'),
      ('D1 cannot re-propose a time in the past', 'authenticated', d1, null,
        'select public.repropose_visit(' || v1 || ', now() - interval ''1 day'')', 'error', 'future'),
      ('D1 re-proposes a new time (allowed)', 'authenticated', d1, null,
        'select public.repropose_visit(' || v1 || ', now() + interval ''3 days'')', 'ok', null),
      ('after re-proposing: proposed again, change note cleared', 'admin', null, null,
        'select * from public.visits where id = ' || v1 || ' and status = ''proposed'' and change_note is null and confirmed_at is null', 'rows', null),
      ('P1 confirms the new time', 'authenticated', p1, null,
        'select public.confirm_visit(' || v1 || ')', 'ok', null),

      -- ===== completing (doctor only, not too early) =====
      ('D1 cannot complete a visit that is days away', 'authenticated', d1, null,
        'select public.complete_visit(' || v1 || ')', 'error', 'too early'),
      ('P1 cannot complete a visit (doctor only)', 'authenticated', p1, null,
        'select public.complete_visit(' || v1 || ')', 'error', 'not found'),
      ('D1 completes a confirmed visit whose time has come (allowed)', 'authenticated', d1,
        format('insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, status, confirmed_at) values (%L, %L, %L, %L, now() - interval ''30 minutes'', %L, now())', c4, p2, d1, 'clinic', 'confirmed'),
        'select public.complete_visit((select id from public.visits where consult_id = ' || q4 || '))', 'ok', null),
      ('...and it is now completed', 'admin', null, null,
        format('select * from public.visits where consult_id = %L and status = %L', c4, 'completed'), 'rows', null),
      ('P2 cannot complete it (doctor only)', 'authenticated', p2, null,
        'select public.complete_visit((select id from public.visits where consult_id = ' || q4 || '))', 'error', 'not found'),

      -- ===== cancelling =====
      ('P1 cancels the open follow-up (allowed)', 'authenticated', p1, null,
        'select public.cancel_visit(' || v1 || ')', 'ok', null),
      ('it is cancelled and records who cancelled', 'admin', null, null,
        format('select * from public.visits where consult_id = %L and status = %L and cancelled_by = %L', c1, 'cancelled', p1), 'rows', null),
      ('a cancelled visit cannot be confirmed', 'authenticated', p1, null,
        'select public.confirm_visit(' || v1c || ')', 'error', 'cannot be confirmed'),
      ('a cancelled visit cannot be cancelled again', 'authenticated', p1, null,
        'select public.cancel_visit(' || v1c || ')', 'error', 'already closed'),
      ('after cancelling, a new follow-up can be proposed', 'authenticated', d1, null,
        'select public.propose_visit(' || q1 || ', now() + interval ''4 days'', ''video'', '''')', 'ok', null),
      ('the doctor can cancel too', 'authenticated', d1, null,
        'select public.cancel_visit(' || v1 || ')', 'ok', null),

      -- ===== who can read =====
      ('P1 reads their own visits', 'authenticated', p1, null,
        format('select * from public.visits where patient_id = %L', p1), 'rows', null),
      ('D1 reads the visits they proposed', 'authenticated', d1, null,
        format('select * from public.visits where doctor_id = %L', d1), 'rows', null),
      ('P2 cannot read P1''s visits', 'authenticated', p2, null,
        format('select * from public.visits where patient_id = %L', p1), 'zero_rows', null),
      ('D2 cannot read any visits', 'authenticated', d2, null,
        'select * from public.visits', 'zero_rows', null),
      ('visit_details gives the patient the clinic name, address and coordinates (for directions)', 'authenticated', p1, null,
        'select * from public.visit_details where consult_id = ' || q1 || ' and doctor_clinic = ''Clinic One'' and doctor_address = ''Jalan Test 1, 81100 Johor Bahru'' and clinic_lat is not null and clinic_lng is not null', 'rows', null),
      ('P2 sees nothing of P1''s visits in visit_details', 'authenticated', p2, null,
        'select * from public.visit_details where patient_id = ' || quote_literal(p1::text), 'zero_rows', null),
      ('D2 sees nothing in visit_details', 'authenticated', d2, null,
        'select * from public.visit_details', 'zero_rows', null),
      ('anon cannot read visit_details', 'anon', null, null,
        'select * from public.visit_details', 'error', 'permission denied'),

      -- ===== housekeeping =====
      ('a patient cannot run close_stale_visits', 'authenticated', p1, null,
        'select public.close_stale_visits()', 'error', 'permission denied'),
      ('anon cannot run close_stale_visits', 'anon', null, null,
        'select public.close_stale_visits()', 'error', 'permission denied'),
      ('the scheduled job runs close_stale_visits (allowed for the system)', 'admin',
        null,
        format('insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, status) values (%L, %L, %L, %L, now() - interval ''1 hour'', %L); insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, status, confirmed_at) values (%L, %L, %L, %L, now() - interval ''30 hours'', %L, now() - interval ''40 hours'')', c5, p1, d1, 'chat', 'proposed', c3, p1, d1, 'clinic', 'confirmed'),
        'select public.close_stale_visits()', 'ok', null),
      ('an unanswered proposal whose time passed is cancelled by the system', 'admin', null, null,
        format('select * from public.visits where consult_id = %L and status = %L and cancelled_by is null', c5, 'cancelled'), 'rows', null),
      ('a confirmed visit 30 hours past is completed by the system', 'admin', null, null,
        format('select * from public.visits where consult_id = %L and status = %L', c3, 'completed'), 'rows', null),
      ('a future visit is left alone', 'admin', null, null,
        format('select * from public.visits where consult_id = %L and status = %L', c2, 'proposed'), 'rows', null),
      ('pg_cron job: close_stale_visits every 10 minutes', 'admin', null, null,
        'select * from cron.job where jobname = ''close-stale-visits'' and schedule = ''*/10 * * * *'' and command like ''%close_stale_visits%''', 'rows', null)
    ) as v(label, role, who, pre, stmt, expect, needle)
  loop
    -- back to the admin role; run any setup SQL; refresh the ids used by later tests
    reset role;
    if t.pre is not null then execute t.pre; end if;
    perform set_config('t.v1', coalesce((select id::text from public.visits where consult_id = c1
                                          and status in ('proposed', 'confirmed', 'change_requested')), ''), true);
    perform set_config('t.v1c', coalesce((select id::text from public.visits where consult_id = c1
                                           and status = 'cancelled' limit 1), ''), true);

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

  -- Failures come first: the CLI cuts long error messages, so the important lines go at the top.
  raise exception E'RESULT: %\n%\n(Rolled back on purpose; nothing was saved.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    coalesce((select string_agg(l, E'\n') from unnest(string_to_array(report, E'\n')) l where l like 'FAIL%'), ''),
    report;
end;
$$;
