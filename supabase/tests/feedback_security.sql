-- TEST: patient feedback (one per completed consult, immutable), the public rating, and how a doctor
-- sees comments: only once there are at least 3 visible ones, no names, loose dates, and comments
-- an admin has HIDDEN stay hidden (hidden, never deleted).
--
-- Run:  npx supabase db query --remote --yes --file supabase/tests/feedback_security.sql
--
-- Same idea as the other test files: throw-away users, each test runs as the right database role, and
-- the script ALWAYS ends with an error on purpose so nothing is saved. The report starts with
-- "RESULT: ALL n TESTS PASSED" (or "n of m FAILED"), failures listed first.

do $$
declare
  p1 uuid := 'ffffffff-0000-4000-8000-000000001001';
  p2 uuid := 'ffffffff-0000-4000-8000-000000001002';
  p3 uuid := 'ffffffff-0000-4000-8000-000000001003';
  p4 uuid := 'ffffffff-0000-4000-8000-000000001004';
  p5 uuid := 'ffffffff-0000-4000-8000-000000001005';
  p6 uuid := 'ffffffff-0000-4000-8000-000000001006';
  p7 uuid := 'ffffffff-0000-4000-8000-000000001007';
  a1 uuid := 'ffffffff-0000-4000-8000-000000001009';  -- an app admin (profile role = admin)
  d1 uuid := 'ffffffff-0000-4000-8000-000000001101';
  d2 uuid := 'ffffffff-0000-4000-8000-000000001102';
  c1 uuid := 'ffffffff-0000-4000-8000-000000001201';  -- P1-D1 completed, doctor took part
  c2 uuid := 'ffffffff-0000-4000-8000-000000001202';  -- P2-D1 completed, doctor never wrote
  c3 uuid := 'ffffffff-0000-4000-8000-000000001203';  -- P3-D1 still active
  c4 uuid := 'ffffffff-0000-4000-8000-000000001204';  -- P4-D1 completed 20 days ago
  c5 uuid := 'ffffffff-0000-4000-8000-000000001205';
  c6 uuid := 'ffffffff-0000-4000-8000-000000001206';
  c7 uuid := 'ffffffff-0000-4000-8000-000000001207';
  c8 uuid := 'ffffffff-0000-4000-8000-000000001208';  -- P1-D1 second consult
  q1 text; q2 text; q3 text; q4 text; q5 text; q6 text; q7 text; q8 text;
  h1 text := 'nullif(current_setting(''t.hid1'', true), '''')::uuid';   -- feedback id of the comment "Waited long"
  h2 text := 'nullif(current_setting(''t.hid2'', true), '''')::uuid';   -- ... "Okay"
  h3 text := 'nullif(current_setting(''t.hid3'', true), '''')::uuid';   -- ... the rating with no comment
  t      record;
  n      int;
  ok     boolean;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
begin
  q1 := quote_literal(c1::text); q2 := quote_literal(c2::text); q3 := quote_literal(c3::text);
  q4 := quote_literal(c4::text); q5 := quote_literal(c5::text); q6 := quote_literal(c6::text);
  q7 := quote_literal(c7::text); q8 := quote_literal(c8::text);

  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (values
    (p1, 'fb.p1@docdekat.invalid', 'patient', 'Alya Rahman'),
    (p2, 'fb.p2@docdekat.invalid', 'patient', 'Ben Tan'),
    (p3, 'fb.p3@docdekat.invalid', 'patient', 'Chandra Devi'),
    (p4, 'fb.p4@docdekat.invalid', 'patient', 'Daniel Lee'),
    (p5, 'fb.p5@docdekat.invalid', 'patient', 'Elena Wong'),
    (p6, 'fb.p6@docdekat.invalid', 'patient', 'Farid Hamid'),
    (p7, 'fb.p7@docdekat.invalid', 'patient', 'Grace Lim'),
    (a1, 'fb.a1@docdekat.invalid', 'patient', 'Admin Person'),
    (d1, 'fb.d1@docdekat.invalid', 'doctor',  'Dr. One'),
    (d2, 'fb.d2@docdekat.invalid', 'doctor',  'Dr. Two')
  ) as x(id, email, role, name);
  update public.profiles set role = 'admin' where id = a1;   -- the sign-up form cannot create admins

  insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, specialty) values
    (d1, 'FB-1', true, true, 'Clinic One', 'General Practice'),
    (d2, 'FB-2', true, true, 'Clinic Two', 'Family Medicine');

  insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration, status, requested_at, accepted_at, responded_at, completed_at) values
    (c1, p1, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '1 hour'),
    (c2, p2, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '1 hour'),
    (c3, p3, d1, 'chat', 'cough', 'today', 'active',    now(), now(), now(), null),
    (c4, p4, d1, 'chat', 'cough', 'today', 'completed', now() - interval '21 days', now() - interval '21 days', now() - interval '21 days', now() - interval '20 days'),
    (c5, p5, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '2 hours'),
    (c6, p6, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '2 hours'),
    (c7, p7, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '2 hours'),
    (c8, p1, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', now() - interval '2 hours');

  -- The doctor took part in every completed consult except c2 (only the patient wrote there).
  insert into public.messages (consult_id, sender_id, body)
  select x.cid, x.sender, 'hello' from (values
    (c1, d1), (c4, d1), (c5, d1), (c6, d1), (c7, d1), (c8, d1), (c2, p2)
  ) as x(cid, sender);

  for t in
    select * from (values
      -- label, role, who, pre (admin SQL run first), stmt, expect, needle
      -- (expect: ok = 1 row/affected, rows = 1+, zero_rows, error)

      -- ===== no direct writes =====
      ('P1 cannot insert feedback directly', 'authenticated', p1, null,
        format('insert into public.feedback (consult_id, patient_id, doctor_id, rating) values (%L, %L, %L, 5)', c1, p1, d1), 'error', 'permission denied'),
      ('P1 cannot update feedback directly', 'authenticated', p1, null,
        'update public.feedback set rating = 5', 'error', 'permission denied'),
      ('P1 cannot delete feedback directly', 'authenticated', p1, null,
        'delete from public.feedback', 'error', 'permission denied'),
      ('anon cannot read feedback', 'anon', null, null, 'select * from public.feedback', 'error', 'permission denied'),
      ('anon cannot submit feedback', 'anon', null, null,
        'select public.submit_feedback(' || q1 || ', 5, ''x'')', 'error', 'permission denied'),

      -- ===== who may rate, and when =====
      ('a doctor cannot submit feedback', 'authenticated', d1, null,
        'select public.submit_feedback(' || q1 || ', 5, ''great'')', 'error', 'not found'),
      ('P2 cannot rate P1''s consult', 'authenticated', p2, null,
        'select public.submit_feedback(' || q1 || ', 5, ''great'')', 'error', 'not found'),
      ('P3 cannot rate a consult that is still active', 'authenticated', p3, null,
        'select public.submit_feedback(' || q3 || ', 5, ''great'')', 'error', 'once it has ended'),
      ('P2 cannot rate a consult the doctor never took part in', 'authenticated', p2, null,
        'select public.submit_feedback(' || q2 || ', 1, ''nobody came'')', 'error', 'did not take part'),
      ('P4 cannot rate after the 14 days are over', 'authenticated', p4, null,
        'select public.submit_feedback(' || q4 || ', 5, ''late'')', 'error', '14 days'),
      ('a rating of 0 is refused', 'authenticated', p1, null,
        'select public.submit_feedback(' || q1 || ', 0, null)', 'error', '1 to 5 stars'),
      ('a rating of 6 is refused', 'authenticated', p1, null,
        'select public.submit_feedback(' || q1 || ', 6, null)', 'error', '1 to 5 stars'),
      ('a comment over 500 characters is refused', 'authenticated', p1, null,
        'select public.submit_feedback(' || q1 || ', 5, repeat(''x'', 501))', 'error', 'too long'),
      ('P1 rates the consult 5 stars with a comment (allowed)', 'authenticated', p1, null,
        'select public.submit_feedback(' || q1 || ', 5, ''Very helpful'')', 'ok', null),
      ('one rating per consult', 'authenticated', p1, null,
        'select public.submit_feedback(' || q1 || ', 1, ''changed my mind'')', 'error', 'already rated'),
      ('a blank comment is stored as no comment', 'authenticated', p1, null,
        'select public.submit_feedback(' || q8 || ', 4, ''   '')', 'ok', null),
      ('...and really is NULL', 'admin', null, null,
        format('select * from public.feedback where consult_id = %L and rating = 4 and comment is null', c8), 'rows', null),

      -- ===== who can read =====
      ('P1 reads their own ratings', 'authenticated', p1, null,
        format('select * from public.feedback where patient_id = %L', p1), 'rows', null),
      ('P2 cannot read P1''s ratings', 'authenticated', p2, null,
        format('select * from public.feedback where patient_id = %L', p1), 'zero_rows', null),
      ('a doctor cannot read the feedback table directly', 'authenticated', d1, null,
        'select * from public.feedback', 'zero_rows', null),
      ('P5 is reminded about their unrated consult', 'authenticated', p5, null,
        'select * from public.consults_awaiting_feedback()', 'rows', null),
      ('P1 has nothing left to rate', 'authenticated', p1, null,
        'select * from public.consults_awaiting_feedback()', 'zero_rows', null),
      ('P2 is not reminded (the doctor never took part)', 'authenticated', p2, null,
        'select * from public.consults_awaiting_feedback()', 'zero_rows', null),
      ('P4 is not reminded (14 days over)', 'authenticated', p4, null,
        'select * from public.consults_awaiting_feedback()', 'zero_rows', null),

      -- ===== immutability =====
      ('even the admin role cannot edit a rating', 'admin', null, null,
        'update public.feedback set rating = 1', 'error', 'immutable'),
      ('...or change a comment', 'admin', null, null,
        'update public.feedback set comment = ''edited''', 'error', 'immutable'),

      -- ===== public rating: the REAL average and count, only from 3 ratings =====
      ('with 2 ratings the public sees the count but no average yet', 'authenticated', p2, null,
        format('select * from public.doctor_directory where id = %L and rating is null and rating_count = 2', d1), 'rows', null),

      -- ===== comments: a doctor sees them only once there are 3 visible ones =====
      ('D1 sees NO comments while there is only 1', 'authenticated', d1, null,
        'select * from public.my_feedback_comments', 'zero_rows', null),
      ('P5 rates 5 stars with a comment', 'authenticated', p5, null,
        'select public.submit_feedback(' || q5 || ', 5, ''Kind and clear'')', 'ok', null),
      ('D1 still sees NO comments with only 2', 'authenticated', d1, null,
        'select * from public.my_feedback_comments', 'zero_rows', null),
      ('P6 rates 2 stars with a comment', 'authenticated', p6, null,
        'select public.submit_feedback(' || q6 || ', 2, ''Waited long'')', 'ok', null),
      ('D1 sees all 3 comments once there are 3', 'authenticated', d1, null,
        'select 1 where (select count(*) from public.my_feedback_comments) = 3', 'ok', null),
      ('P7 rates 3 stars with a comment', 'authenticated', p7, null,
        'select public.submit_feedback(' || q7 || ', 3, ''Okay'')', 'ok', null),
      ('D1 now sees 4', 'authenticated', d1, null,
        'select 1 where (select count(*) from public.my_feedback_comments) = 4', 'ok', null),
      ('the comments view has only rating, comment and a loose date (no names, ids or exact times)', 'admin', null, null,
        'select 1 where not exists (select 1 from information_schema.columns where table_schema = ''public'' and table_name = ''my_feedback_comments'' and column_name not in (''rating'', ''comment'', ''when_label''))', 'ok', null),
      ('the loose date is only "this month", "last month" or "earlier"', 'authenticated', d1, null,
        'select 1 where not exists (select 1 from public.my_feedback_comments where when_label not in (''this month'', ''last month'', ''earlier''))', 'ok', null),
      ('D2 (another doctor) sees none of D1''s comments', 'authenticated', d2, null,
        'select * from public.my_feedback_comments', 'zero_rows', null),
      ('a patient sees no doctor comments through the view', 'authenticated', p1, null,
        'select * from public.my_feedback_comments', 'zero_rows', null),
      ('anon cannot read the comments view', 'anon', null, null,
        'select * from public.my_feedback_comments', 'error', 'permission denied'),

      -- ===== the real average and count are public (from 3 ratings) =====
      ('with 5 ratings (5,4,5,2,3) patients see the REAL average 3.8 and the count 5', 'authenticated', p2, null,
        format('select * from public.doctor_directory where id = %L and rating = 3.8 and rating_count = 5', d1), 'rows', null),

      -- ===== hiding comments =====
      ('a patient cannot hide a comment', 'authenticated', p1, null,
        'select public.hide_feedback_comment(' || h1 || ', ''spam'')', 'error', 'Only an admin'),
      ('a doctor cannot hide a comment', 'authenticated', d1, null,
        'select public.hide_feedback_comment(' || h1 || ', ''spam'')', 'error', 'Only an admin'),
      ('anon cannot hide a comment', 'anon', null, null,
        'select public.hide_feedback_comment(gen_random_uuid(), ''spam'')', 'error', 'permission denied'),
      ('an app admin hides a comment (allowed)', 'authenticated', a1, null,
        'select public.hide_feedback_comment(' || h1 || ', ''abusive'')', 'ok', null),
      ('the hide is recorded (who, when, why) and nothing is deleted', 'admin', null, null,
        format('select * from public.feedback where comment = %L and hidden and hidden_by = %L and hidden_at is not null and hidden_reason = %L', 'Waited long', a1, 'abusive'), 'rows', null),
      ('the hidden comment is gone for the doctor', 'authenticated', d1, null,
        'select * from public.my_feedback_comments where comment = ''Waited long''', 'zero_rows', null),
      ('the other 3 visible comments are still shown', 'authenticated', d1, null,
        'select 1 where (select count(*) from public.my_feedback_comments) = 3', 'ok', null),
      ('hiding a comment does not remove the rating from the average or the count', 'authenticated', p2, null,
        format('select * from public.doctor_directory where id = %L and rating = 3.8 and rating_count = 5', d1), 'rows', null),
      ('a database admin can hide one too (SQL / dashboard)', 'admin', null, null,
        'select public.hide_feedback_comment(' || h2 || ', ''test'')', 'ok', null),
      ('with only 2 visible comments left the doctor sees NONE', 'authenticated', d1, null,
        'select * from public.my_feedback_comments', 'zero_rows', null),
      ('unhiding brings the comment back (3 visible again)', 'admin', null, null,
        'select public.unhide_feedback_comment(' || h2 || ')', 'ok', null),
      ('...and the doctor sees 3 again', 'authenticated', d1, null,
        'select 1 where (select count(*) from public.my_feedback_comments) = 3', 'ok', null),
      ('a patient cannot unhide', 'authenticated', p6, null,
        'select public.unhide_feedback_comment(' || h1 || ')', 'error', 'Only an admin'),
      ('hiding a rating that has no comment fails', 'authenticated', a1, null,
        'select public.hide_feedback_comment(' || h3 || ', ''x'')', 'error', 'not found'),
      ('hiding an id that does not exist fails', 'authenticated', a1, null,
        'select public.hide_feedback_comment(gen_random_uuid(), ''x'')', 'error', 'not found'),
      ('even an admin cannot rewrite a comment, only hide it', 'admin', null, null,
        'update public.feedback set comment = ''edited by admin''', 'error', 'immutable')
    ) as v(label, role, who, pre, stmt, expect, needle)
  loop
    reset role;
    if t.pre is not null then execute t.pre; end if;
    perform set_config('t.hid1', coalesce((select id::text from public.feedback where comment = 'Waited long'), ''), true);
    perform set_config('t.hid2', coalesce((select id::text from public.feedback where comment = 'Okay'), ''), true);
    perform set_config('t.hid3', coalesce((select id::text from public.feedback where consult_id = c8), ''), true);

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
