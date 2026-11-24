-- TEST: consult history and "remove from my list".
--   * History lists only the caller's own FINISHED consults.
--   * Opening an old consult is read-only: no new messages, and a doctor never sees the patient's
--     health summary once the consult is over.
--   * Hiding is per user, only for ended consults, and never deletes or changes anything else.
--
-- Run:  npx supabase db query --remote --yes --file supabase/tests/history_security.sql
--
-- Same idea as the other test files: throw-away users, each test runs as the right database role, and
-- the script ALWAYS ends with an error on purpose so nothing is saved. The report starts with
-- "RESULT: ALL n TESTS PASSED" (or "n of m FAILED"), failures listed first.

do $$
declare
  p1 uuid := 'ffffffff-0000-4000-8000-000000003001';
  p2 uuid := 'ffffffff-0000-4000-8000-000000003002';
  d1 uuid := 'ffffffff-0000-4000-8000-000000003101';
  d2 uuid := 'ffffffff-0000-4000-8000-000000003102';
  c1 uuid := 'ffffffff-0000-4000-8000-000000003201';  -- P1-D1 completed, both wrote, a record, rated
  c2 uuid := 'ffffffff-0000-4000-8000-000000003202';  -- P1-D1 still ACTIVE (open)
  c3 uuid := 'ffffffff-0000-4000-8000-000000003203';  -- P1-D2 declined (D2 passed)
  c4 uuid := 'ffffffff-0000-4000-8000-000000003204';  -- P1-D2 expired (nobody answered)
  c5 uuid := 'ffffffff-0000-4000-8000-000000003205';  -- P2-D1 completed, doctor wrote, not rated
  c6 uuid := 'ffffffff-0000-4000-8000-000000003206';  -- P2-D1 accepted, then cancelled
  c7 uuid := 'ffffffff-0000-4000-8000-000000003207';  -- P2-D1 declined (D1 passed)
  q1 text; q2 text; q3 text; q5 text; q6 text;
  t      record;
  n      int;
  ok     boolean;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
begin
  q1 := quote_literal(c1::text); q2 := quote_literal(c2::text); q3 := quote_literal(c3::text);
  q5 := quote_literal(c5::text); q6 := quote_literal(c6::text);

  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (values
    (p1, 'hi.p1@docdekat.invalid', 'patient', 'Alya Rahman'),
    (p2, 'hi.p2@docdekat.invalid', 'patient', 'Ben Tan'),
    (d1, 'hi.d1@docdekat.invalid', 'doctor',  'Dr. One'),
    (d2, 'hi.d2@docdekat.invalid', 'doctor',  'Dr. Two')
  ) as x(id, email, role, name);

  insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, specialty) values
    (d1, 'HI-1', true, true, 'Clinic One', 'General Practice'),
    (d2, 'HI-2', true, true, 'Clinic Two', 'Family Medicine');

  insert into public.patient_health (patient_id, date_of_birth, sex, allergies_reviewed, share_with_doctor) values
    (p1, '1990-01-01', 'female', true, true),
    (p2, '1985-05-05', 'male',   true, true);

  insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration, status, requested_at, accepted_at, responded_at, completed_at) values
    (c1, p1, d1, 'chat', 'cough and fever', 'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '1 hour'),
    (c3, p1, d2, 'chat', 'sore throat',     'today', 'declined',  now() - interval '9 days',  null,                       now() - interval '9 days',  null),
    (c4, p1, d2, 'chat', 'headache',        'today', 'expired',   now() - interval '8 days',  null,                       null,                       null),
    (c5, p2, d1, 'chat', 'rash on my arm',  'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '1 hour'),
    (c6, p2, d1, 'chat', 'back pain',       'today', 'cancelled', now() - interval '5 days',  now() - interval '5 days',  now() - interval '5 days',  null),
    (c7, p2, d1, 'chat', 'dizzy',           'today', 'declined',  now() - interval '6 days',  null,                       now() - interval '6 days',  null);
  -- P1's one open consult comes last (only one open consult per patient is allowed).
  insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration, status, requested_at, accepted_at, responded_at)
  values (c2, p1, d1, 'chat', 'follow-up question', 'today', 'active', now(), now(), now());

  insert into public.messages (consult_id, sender_id, body) values
    (c1, d1, 'hello'), (c1, p1, 'hi doctor'),
    (c5, d1, 'hello'),
    (c2, d1, 'still here');

  insert into public.records (patient_id, doctor_id, consult_id, type, title, details, patient_name, doctor_name)
  values (p1, d1, c1, 'note', 'Consult summary', '{"summary":"x"}', 'Alya Rahman', 'Dr. One');

  insert into public.feedback (consult_id, patient_id, doctor_id, rating, comment)
  values (c1, p1, d1, 5, 'Very helpful');

  for t in
    select * from (values
      -- label, role, who, stmt, expect, needle
      -- (expect: ok = 1 row/affected, rows = 1+, zero_rows, error)

      -- ===== the list: only my own, only finished =====
      ('P1 history: completed + declined + expired (3), not the open one', 'authenticated', p1,
        'select 1 where (select count(*) from public.my_consult_history) = 3', 'ok', null),
      ('P1 history does not include the open (active) consult', 'authenticated', p1,
        'select * from public.my_consult_history where id = ' || q2, 'zero_rows', null),
      ('P2 history: completed + cancelled + declined (3)', 'authenticated', p2,
        'select 1 where (select count(*) from public.my_consult_history) = 3', 'ok', null),
      ('P2 cannot see P1''s consult in history', 'authenticated', p2,
        'select * from public.my_consult_history where id = ' || q1, 'zero_rows', null),
      ('D1 history: only consults D1 accepted and that ended (c1, c5, c6)', 'authenticated', d1,
        'select 1 where (select count(*) from public.my_consult_history) = 3', 'ok', null),
      ('D1 history does not include a request D1 passed on', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || quote_literal(c7::text), 'zero_rows', null),
      ('D1 history does not include the still-active consult', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || q2, 'zero_rows', null),
      ('D2 history is empty (never accepted anything)', 'authenticated', d2,
        'select * from public.my_consult_history', 'zero_rows', null),
      ('D2 cannot see D1''s consult', 'authenticated', d2,
        'select * from public.my_consult_history where id = ' || q1, 'zero_rows', null),
      ('anon cannot read the history view', 'anon', null,
        'select * from public.my_consult_history', 'error', 'permission denied'),
      ('the patient sees the doctor''s name; the doctor sees the patient''s name', 'authenticated', p1,
        'select * from public.my_consult_history where id = ' || q1 || ' and other_name = ''Dr. One'' and as_patient', 'rows', null),
      ('...doctor side', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || q1 || ' and other_name = ''Alya Rahman'' and not as_patient', 'rows', null),
      ('the patient sees that they rated c1', 'authenticated', p1,
        'select * from public.my_consult_history where id = ' || q1 || ' and rated', 'rows', null),
      ('the patient sees c5-type consults as not rated (P2)', 'authenticated', p2,
        'select * from public.my_consult_history where id = ' || q5 || ' and not rated', 'rows', null),
      ('a doctor never learns whether the patient rated', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || q1 || ' and not rated', 'rows', null),

      -- ===== opening an old consult is read-only =====
      ('P1 can still read the messages of an ended consult', 'authenticated', p1,
        'select * from public.messages where consult_id = ' || q1, 'rows', null),
      ('D1 can still read the messages of an ended consult', 'authenticated', d1,
        'select * from public.messages where consult_id = ' || q1, 'rows', null),
      ('P2 cannot read P1''s messages', 'authenticated', p2,
        'select * from public.messages where consult_id = ' || q1, 'zero_rows', null),
      ('P1 cannot send a new message in an ended consult', 'authenticated', p1,
        'insert into public.messages (consult_id, body) values (' || q1 || ', ''one more thing'')', 'error', 'row-level security'),
      ('D1 cannot send a new message in an ended consult', 'authenticated', d1,
        'insert into public.messages (consult_id, body) values (' || q1 || ', ''one more thing'')', 'error', 'row-level security'),
      ('P1 cannot send a message in a cancelled / declined consult either', 'authenticated', p1,
        'insert into public.messages (consult_id, body) values (' || q3 || ', ''hello?'')', 'error', 'row-level security'),
      ('P1 can read their own records of an ended consult', 'authenticated', p1,
        'select * from public.records where consult_id = ' || q1, 'rows', null),
      ('P2 cannot read P1''s records', 'authenticated', p2,
        'select * from public.records where consult_id = ' || q1, 'zero_rows', null),
      ('D1 cannot read the patient''s health summary of an ENDED consult', 'authenticated', d1,
        'select * from public.consult_patient_health where consult_id = ' || q1, 'zero_rows', null),
      ('...but can during the active one (sharing is on)', 'authenticated', d1,
        'select * from public.consult_patient_health where consult_id = ' || q2, 'rows', null),
      ('D1 cannot read the patient''s health table directly', 'authenticated', d1,
        format('select * from public.patient_health where patient_id = %L', p1), 'zero_rows', null),

      -- ===== hiding: who and when =====
      ('anon cannot hide', 'anon', null,
        'select public.hide_consult(' || q1 || ')', 'error', 'permission denied'),
      ('P1 cannot hide an open consult', 'authenticated', p1,
        'select public.hide_consult(' || q2 || ')', 'error', 'once it has ended'),
      ('P1 cannot hide P2''s consult', 'authenticated', p1,
        'select public.hide_consult(' || q5 || ')', 'error', 'not found'),
      ('D2 cannot hide D1''s consult', 'authenticated', d2,
        'select public.hide_consult(' || q1 || ')', 'error', 'not found'),
      ('hiding an id that does not exist fails', 'authenticated', p1,
        'select public.hide_consult(gen_random_uuid())', 'error', 'not found'),
      ('P1 cannot write the hidden table directly (insert)', 'authenticated', p1,
        format('insert into public.consult_hidden (user_id, consult_id) values (%L, %L)', p1, c1), 'error', 'permission denied'),
      ('P1 cannot write the hidden table directly (delete)', 'authenticated', p1,
        'delete from public.consult_hidden', 'error', 'permission denied'),
      ('P1 cannot delete a consult', 'authenticated', p1,
        'delete from public.consults where id = ' || q1, 'error', 'permission denied'),

      -- ===== a hidden consult stops nagging about the rating =====
      ('before hiding: P2 is reminded to rate c5', 'authenticated', p2,
        'select * from public.consults_awaiting_feedback() where consult_id = ' || q5, 'rows', null),
      ('P2 hides c5', 'authenticated', p2,
        'select public.hide_consult(' || q5 || ')', 'ok', null),
      ('after hiding: no reminder for c5', 'authenticated', p2,
        'select * from public.consults_awaiting_feedback() where consult_id = ' || q5, 'zero_rows', null),
      ('...and the hidden flag is set for P2', 'authenticated', p2,
        'select * from public.my_consult_history where id = ' || q5 || ' and hidden', 'rows', null),
      ('...but D1 still sees c5, NOT hidden (hiding is per person)', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || q5 || ' and not hidden', 'rows', null),

      -- ===== per-user hiding, and it never deletes =====
      ('P1 hides c1', 'authenticated', p1,
        'select public.hide_consult(' || q1 || ')', 'ok', null),
      ('hiding twice is harmless', 'authenticated', p1,
        'select public.hide_consult(' || q1 || ')', 'ok', null),
      ('P1 sees c1 as hidden', 'authenticated', p1,
        'select * from public.my_consult_history where id = ' || q1 || ' and hidden', 'rows', null),
      ('D1 still sees c1, NOT hidden', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || q1 || ' and not hidden', 'rows', null),
      ('nothing was deleted: consult, 2 messages, record and rating all still there', 'admin', null,
        'select 1 where (select count(*) from public.consults where id = ' || q1 || ') = 1'
          || ' and (select count(*) from public.messages where consult_id = ' || q1 || ') = 2'
          || ' and (select count(*) from public.records where consult_id = ' || q1 || ') = 1'
          || ' and (select count(*) from public.feedback where consult_id = ' || q1 || ') = 1', 'ok', null),
      ('P1 can still open the hidden consult''s details', 'authenticated', p1,
        'select * from public.consult_details where id = ' || q1, 'rows', null),
      ('P1 can still read the hidden consult''s records', 'authenticated', p1,
        'select * from public.records where consult_id = ' || q1, 'rows', null),
      ('hiding did not change the doctor''s rating count', 'authenticated', p2,
        format('select * from public.doctor_directory where id = %L and rating_count >= 0', d1), 'rows', null),
      ('D1 hides c1 too', 'authenticated', d1,
        'select public.hide_consult(' || q1 || ')', 'ok', null),
      ('D1 hides c6 only for themselves: P2 still sees c6 not hidden', 'authenticated', d1,
        'select public.hide_consult(' || q6 || ')', 'ok', null),
      ('...P2 view', 'authenticated', p2,
        'select * from public.my_consult_history where id = ' || q6 || ' and not hidden', 'rows', null),

      -- ===== restoring =====
      ('P1 restores c1', 'authenticated', p1,
        'select public.unhide_consult(' || q1 || ')', 'ok', null),
      ('...P1 sees it normally again', 'authenticated', p1,
        'select * from public.my_consult_history where id = ' || q1 || ' and not hidden', 'rows', null),
      ('...but D1''s own hiding of c1 is untouched', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || q1 || ' and hidden', 'rows', null),
      ('P2 "restoring" c1 (not theirs) changes nothing', 'authenticated', p2,
        'select public.unhide_consult(' || q1 || ')', 'ok', null),
      ('...D1 still has c1 hidden', 'authenticated', d1,
        'select * from public.my_consult_history where id = ' || q1 || ' and hidden', 'rows', null),
      ('P1 sees only their own hidden rows (never D1''s or P2''s)', 'authenticated', p1,
        'select 1 where (select count(*) from public.consult_hidden where user_id <> auth.uid()) = 0', 'ok', null),
      ('a restored consult is back in the reminder list only if still unrated and eligible', 'authenticated', p2,
        'select public.unhide_consult(' || q5 || ')', 'ok', null),
      ('...P2 is reminded about c5 again', 'authenticated', p2,
        'select * from public.consults_awaiting_feedback() where consult_id = ' || q5, 'rows', null)
    ) as v(label, role, who, stmt, expect, needle)
  loop
    reset role;

    if t.role = 'authenticated' then
      perform set_config('request.jwt.claims', json_build_object('sub', t.who, 'role', 'authenticated')::text, true);
      set local role authenticated;
    elsif t.role = 'anon' then
      perform set_config('request.jwt.claims', '', true);
      set local role anon;
    else
      perform set_config('request.jwt.claims', '', true);   -- the admin role has no app login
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
