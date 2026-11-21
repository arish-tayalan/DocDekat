-- TEST: records (MC / prescription / summary) are issued only by the consult's doctor, are
-- validated, immutable once issued, versioned on correction, watermarked, and their files in the
-- private "records" bucket are readable only by the patient and the issuing doctor.
--
-- Run:  npx supabase db query --remote --file supabase/tests/records_security.sql
--
-- Same idea as the other test files: throw-away users, each test runs as the right database role,
-- and the script ALWAYS ends with an error on purpose so that nothing is saved. Read the report:
-- "RESULT: ALL n TESTS PASSED" or "RESULT: n of m FAILED".
--
-- NOT covered here: the Edge Function itself (it runs outside the database). See the checklist
-- that came with the deploy commands.

do $$
declare
  p1 uuid := 'ffffffff-0000-4000-8000-000000000301';
  p2 uuid := 'ffffffff-0000-4000-8000-000000000302';
  d1 uuid := 'ffffffff-0000-4000-8000-000000000401';
  d2 uuid := 'ffffffff-0000-4000-8000-000000000402';
  c1 uuid := 'ffffffff-0000-4000-8000-000000000501';  -- P1-D1 active
  c2 uuid := 'ffffffff-0000-4000-8000-000000000502';  -- P1-D1 completed 2 hours ago
  c3 uuid := 'ffffffff-0000-4000-8000-000000000503';  -- P1-D1 completed 30 hours ago
  c4 uuid := 'ffffffff-0000-4000-8000-000000000504';  -- P1-D1 cancelled
  c5 uuid := 'ffffffff-0000-4000-8000-000000000505';  -- P2-D1 only requested
  q1 text; q2 text; q3 text; q4 text; q5 text;
  td text := '(now() at time zone ''Asia/Kuala_Lumpur'')::date';   -- today, Malaysia time
  mc1 text := 'nullif(current_setting(''t.mc1'', true), '''')::uuid';
  mc2 text := 'nullif(current_setting(''t.mc2'', true), '''')::uuid';
  rx1 text := 'nullif(current_setting(''t.rx1'', true), '''')::uuid';
  nt1 text := 'nullif(current_setting(''t.nt1'', true), '''')::uuid';
  old3 text := 'nullif(current_setting(''t.old3'', true), '''')::uuid';
  file_nt1 text;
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
  file_nt1 := 'issued/' || p1 || '/stray.pdf';

  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (values
    (p1, 'rt.p1@docdekat.invalid', 'patient', 'Alya Rahman'),
    (p2, 'rt.p2@docdekat.invalid', 'patient', 'Ben Tan'),
    (d1, 'rt.d1@docdekat.invalid', 'doctor',  'Dr. One'),
    (d2, 'rt.d2@docdekat.invalid', 'doctor',  'Dr. Two')
  ) as x(id, email, role, name);

  insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, clinic_address, specialty) values
    (d1, 'RT-1', true, true, 'Clinic One', 'Jalan Test 1, 81100 Johor Bahru', 'General Practice'),
    (d2, 'RT-2', true, true, 'Clinic Two', 'Jalan Test 2, 81100 Johor Bahru', 'Family Medicine');

  insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration, status, accepted_at, completed_at) values
    (c1, p1, d1, 'chat', 'cough', 'today', 'active',    now(), null),
    (c2, p1, d1, 'chat', 'cough', 'today', 'completed', now() - interval '3 hours',  now() - interval '2 hours'),
    (c3, p1, d1, 'chat', 'cough', 'today', 'completed', now() - interval '31 hours', now() - interval '30 hours'),
    (c4, p1, d1, 'chat', 'cough', 'today', 'cancelled', null, null),
    (c5, p2, d1, 'chat', 'cough', 'today', 'requested', null, null);

  for t in
    select * from (values
      -- label, role, who, pre (admin SQL run first), stmt, expect, needle
      -- (expect: ok = 1 row/affected, rows = 1+, zero_rows, error, error_or_zero)

      -- ===== the app cannot write records directly =====
      ('D1 cannot insert a record directly', 'authenticated', d1,
        format('insert into public.records (patient_id, doctor_id, consult_id, type, title, details, patient_name, doctor_name) values (%L, %L, %L, %L, %L, %L, %L, %L)', p1, d1, c3, 'note', 'Old note', '{"summary":"x"}', 'Alya Rahman', 'Dr. One'),
        format('insert into public.records (patient_id, doctor_id, consult_id, type, title) values (%L, %L, %L, %L, %L)', p1, d1, c1, 'note', 'sneaky'), 'error', 'permission denied'),
      ('D1 cannot update a record directly', 'authenticated', d1, null,
        'update public.records set title = ''changed''', 'error', 'permission denied'),
      ('D1 cannot delete a record directly', 'authenticated', d1, null,
        'delete from public.records', 'error', 'permission denied'),
      ('P1 cannot insert a record directly', 'authenticated', p1, null,
        format('insert into public.records (patient_id, doctor_id, consult_id, type, title) values (%L, %L, %L, %L, %L)', p1, d1, c1, 'note', 'forged'), 'error', 'permission denied'),
      ('anon cannot read records', 'anon', null, null, 'select * from public.records', 'error', 'permission denied'),
      ('anon cannot issue records', 'anon', null, null,
        'select public.issue_record(' || q1 || ', ''note'', ''x'', ''{"summary":"x"}'')', 'error', 'permission denied'),

      -- ===== who may issue =====
      ('D2 (not the consult''s doctor) cannot issue', 'authenticated', d2, null,
        'select public.issue_record(' || q1 || ', ''note'', ''Note'', ''{"summary":"x"}'')', 'error', 'consult''s doctor'),
      ('P1 (the patient) cannot issue', 'authenticated', p1, null,
        'select public.issue_record(' || q1 || ', ''note'', ''Note'', ''{"summary":"x"}'')', 'error', 'consult''s doctor'),
      ('cannot issue on a consult that is only requested', 'authenticated', d1, null,
        'select public.issue_record(' || q5 || ', ''note'', ''Note'', ''{"summary":"x"}'')', 'error', 'during the consult'),
      ('cannot issue on a cancelled consult', 'authenticated', d1, null,
        'select public.issue_record(' || q4 || ', ''note'', ''Note'', ''{"summary":"x"}'')', 'error', 'during the consult'),
      ('cannot issue 30 hours after completion', 'authenticated', d1, null,
        'select public.issue_record(' || q3 || ', ''note'', ''Note'', ''{"summary":"x"}'')', 'error', 'within 24 hours'),
      ('CAN issue 2 hours after completion', 'authenticated', d1, null,
        'select public.issue_record(' || q2 || ', ''note'', ''Late note'', ''{"summary":"issued after the consult"}'')', 'ok', null),
      ('lab records cannot be issued here', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''lab'', ''Lab'', ''{}'')', 'error', 'cannot be issued'),
      ('unknown record type is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''xray'', ''X'', ''{}'')', 'error', 'cannot be issued'),
      ('empty title is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''note'', ''   '', ''{"summary":"x"}'')', 'error', 'title'),

      -- ===== MC limits =====
      ('MC with 0 days is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC'', jsonb_build_object(''days'', 0, ''from_date'', ' || td || '))', 'error', 'between 1 and 14'),
      ('MC with 15 days is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC'', jsonb_build_object(''days'', 15, ''from_date'', ' || td || '))', 'error', 'between 1 and 14'),
      ('MC with non-numeric days is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC'', jsonb_build_object(''days'', ''abc'', ''from_date'', ' || td || '))', 'error', 'valid MC'),
      ('MC starting 10 days ago is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC'', jsonb_build_object(''days'', 2, ''from_date'', ' || td || ' - 10))', 'error', 'start date'),
      ('MC starting in 30 days is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC'', jsonb_build_object(''days'', 2, ''from_date'', ' || td || ' + 30))', 'error', 'start date'),
      ('MC with a nonsense date is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC'', jsonb_build_object(''days'', 2, ''from_date'', ''not-a-date''))', 'error', 'valid MC'),
      ('MC reason over 200 characters is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC'', jsonb_build_object(''days'', 2, ''from_date'', ' || td || ', ''reason'', repeat(''x'', 201)))', 'error', 'too long'),
      ('valid MC, 3 days from today (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC first'', jsonb_build_object(''days'', 3, ''from_date'', ' || td || ', ''reason'', ''Fever'', ''evil'', ''<script>''))', 'ok', null),
      ('MC boundary: 14 days (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC 14'', jsonb_build_object(''days'', 14, ''from_date'', ' || td || '))', 'ok', null),
      ('MC boundary: 1 day starting 3 days ago (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC back'', jsonb_build_object(''days'', 1, ''from_date'', ' || td || ' - 3))', 'ok', null),
      ('MC boundary: starting 7 days ahead (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC ahead'', jsonb_build_object(''days'', 2, ''from_date'', ' || td || ' + 7))', 'ok', null),

      -- ===== prescription rules =====
      ('prescription with no items is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''prescription'', ''Rx'', ''{}'')', 'error', '1 to 10'),
      ('prescription with an empty list is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''prescription'', ''Rx'', ''{"items":[]}'')', 'error', '1 to 10'),
      ('prescription with 11 medicines is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''prescription'', ''Rx'', jsonb_build_object(''items'', (select jsonb_agg(jsonb_build_object(''name'', ''Drug '' || g)) from generate_series(1, 11) g)))', 'error', '1 to 10'),
      ('medicine without a name is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''prescription'', ''Rx'', ''{"items":[{"dose":"1 tab"}]}'')', 'error', 'needs a name'),
      ('medicine name over 100 characters is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''prescription'', ''Rx'', jsonb_build_object(''items'', jsonb_build_array(jsonb_build_object(''name'', repeat(''x'', 101)))))', 'error', 'needs a name'),
      ('medicine dose over 50 characters is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''prescription'', ''Rx'', jsonb_build_object(''items'', jsonb_build_array(jsonb_build_object(''name'', ''Paracetamol'', ''dose'', repeat(''x'', 51)))))', 'error', 'too long'),
      ('valid prescription (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''prescription'', ''Rx first'', ''{"items":[{"name":"Paracetamol","dose":"500 mg","frequency":"3 times a day","duration":"3 days","notes":"After food"},{"name":"Lozenges"}]}'')', 'ok', null),

      -- ===== consult summary =====
      ('summary note without a summary is refused', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''note'', ''Note'', ''{"advice":"rest"}'')', 'error', 'summary'),
      ('valid summary note (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''note'', ''Note first'', ''{"summary":"Viral URTI","advice":"Rest, fluids","follow_up":"Review in 3 days if no better"}'')', 'ok', null),

      -- ===== stored content =====
      ('MC and prescription are watermarked SAMPLE – NOT VALID', 'admin', null, null,
        'select * from public.records where consult_id = ' || q1 || ' and type in (''mc'', ''prescription'') and watermark = ''SAMPLE – NOT VALID''', 'rows', null),
      ('no MC or prescription is stored without the watermark', 'admin', null, null,
        'select * from public.records where type in (''mc'', ''prescription'') and watermark is distinct from ''SAMPLE – NOT VALID''', 'zero_rows', null),
      ('MC stores dates, snapshot of doctor and patient', 'admin', null, null,
        'select * from public.records where id = ' || mc1 || ' and (details->>''days'')::int = 3 and details->>''to_date'' = ((details->>''from_date'')::date + 2)::text and patient_name = ''Alya Rahman'' and doctor_name = ''Dr. One'' and doctor_mmc = ''RT-1'' and doctor_clinic = ''Clinic One''', 'rows', null),
      ('the clinic address is snapshotted on the record', 'admin', null, null,
        'select * from public.records where id = ' || mc1 || ' and doctor_address = ''Jalan Test 1, 81100 Johor Bahru''', 'rows', null),
      ('the status view exposes the address snapshot', 'authenticated', p1, null,
        'select * from public.records_with_status where id = ' || mc1 || ' and doctor_address is not null', 'rows', null),
      ('unknown fields in the details are dropped', 'admin', null, null,
        'select * from public.records where consult_id = ' || q1 || ' and details ? ''evil''', 'zero_rows', null),
      ('the database refuses an unwatermarked MC', 'admin', null, null,
        format('insert into public.records (patient_id, doctor_id, consult_id, type, title, details) values (%L, %L, %L, %L, %L, %L)', p1, d1, c1, 'mc', 'bad', '{}'), 'error', 'check constraint'),

      -- ===== immutability =====
      ('even the admin role cannot edit a record', 'admin', null, null,
        'update public.records set title = ''edited'' where id = ' || mc1, 'error', 'immutable'),
      ('...but a file can be attached once (null -> value)', 'admin', null, null,
        'update public.records set file_path = ''x'' where id = ' || rx1, 'ok', null),
      ('...and not changed afterwards', 'admin', null, null,
        'update public.records set file_path = ''y'' where id = ' || rx1, 'error', 'immutable'),

      -- ===== set_record_file (Edge Function only) =====
      ('an app user cannot call set_record_file', 'authenticated', d1, null,
        'select public.set_record_file(' || mc1 || ', ''issued/x/y.pdf'')', 'error', 'permission denied'),
      ('anon cannot call set_record_file', 'anon', null, null,
        'select public.set_record_file(' || mc1 || ', ''issued/x/y.pdf'')', 'error', 'permission denied'),
      ('service role: a wrong path is refused', 'service_role', null, null,
        'select public.set_record_file(' || mc1 || ', ''issued/someone-else/file.pdf'')', 'error', 'Unexpected file path'),
      ('service role can attach the file (first time)', 'service_role', null, null,
        'select 1 where public.set_record_file(' || mc1 || ', (select ''issued/'' || patient_id || ''/'' || id || ''.pdf'' from public.records where id = ' || mc1 || '))', 'ok', null),
      ('service role again: nothing changes (idempotent)', 'service_role', null, null,
        'select 1 where public.set_record_file(' || mc1 || ', (select ''issued/'' || patient_id || ''/'' || id || ''.pdf'' from public.records where id = ' || mc1 || '))', 'zero_rows', null),

      -- ===== who can read =====
      ('P1 reads their own records', 'authenticated', p1, null,
        format('select * from public.records where patient_id = %L', p1), 'rows', null),
      ('D1 reads the records they issued', 'authenticated', d1, null,
        format('select * from public.records where doctor_id = %L', d1), 'rows', null),
      ('P2 cannot read P1''s records', 'authenticated', p2, null,
        format('select * from public.records where patient_id = %L', p1), 'zero_rows', null),
      ('D2 cannot read D1''s records', 'authenticated', d2, null,
        'select * from public.records', 'zero_rows', null),

      -- ===== corrections create new versions =====
      ('D1 corrects the MC: version 2 (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC first (corrected)'', jsonb_build_object(''days'', 2, ''from_date'', ' || td || '), ' || mc1 || ')', 'ok', null),
      ('version 2 points at version 1', 'admin', null, null,
        'select * from public.records where id = ' || mc2 || ' and version = 2 and supersedes_id = ' || mc1, 'rows', null),
      ('the original version 1 is still there, unchanged', 'admin', null, null,
        'select * from public.records where id = ' || mc1 || ' and version = 1 and (details->>''days'')::int = 3', 'rows', null),
      ('version 1 cannot be replaced twice', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''again'', jsonb_build_object(''days'', 2, ''from_date'', ' || td || '), ' || mc1 || ')', 'error', 'already been replaced'),
      ('D1 corrects version 2: version 3 (allowed)', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''MC first (corrected again)'', jsonb_build_object(''days'', 1, ''from_date'', ' || td || '), ' || mc2 || ')', 'ok', null),
      ('a correction must be the same type', 'authenticated', d1, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''wrong'', jsonb_build_object(''days'', 1, ''from_date'', ' || td || '), ' || rx1 || ')', 'error', 'not found'),
      ('a correction must be in the same consult', 'authenticated', d1, null,
        'select public.issue_record(' || q2 || ', ''mc'', ''wrong'', jsonb_build_object(''days'', 1, ''from_date'', ' || td || '), ' || mc2 || ')', 'error', 'not found'),
      ('another doctor cannot correct it', 'authenticated', d2, null,
        'select public.issue_record(' || q1 || ', ''mc'', ''hijack'', jsonb_build_object(''days'', 1, ''from_date'', ' || td || '), ' || mc2 || ')', 'error', 'consult''s doctor'),
      ('no corrections after the 24-hour window', 'authenticated', d1, null,
        'select public.issue_record(' || q3 || ', ''note'', ''late fix'', ''{"summary":"x"}'', ' || old3 || ')', 'error', 'within 24 hours'),
      ('the app shows "replaced by version 2" on version 1', 'authenticated', p1, null,
        'select * from public.records_with_status where id = ' || mc1 || ' and replaced_by_version = 2', 'rows', null),
      ('...and "replaced by version 3" on version 2', 'authenticated', p1, null,
        'select * from public.records_with_status where id = ' || mc2 || ' and replaced_by_version = 3', 'rows', null),
      ('...and nothing on the latest version', 'authenticated', p1, null,
        'select * from public.records_with_status where supersedes_id = ' || mc2 || ' and replaced_by_version is null', 'rows', null),
      ('P2 sees nothing through the status view', 'authenticated', p2, null,
        'select * from public.records_with_status', 'zero_rows', null),

      -- ===== private storage bucket =====
      ('the records bucket is private with a size limit', 'admin', null, null,
        'select * from storage.buckets where id = ''records'' and public = false and file_size_limit = 5242880', 'rows', null),
      ('P1 can read the file of their own record', 'authenticated', p1,
        format('insert into storage.objects (bucket_id, name) values (%L, (select ''issued/'' || patient_id || ''/'' || id || ''.pdf'' from public.records where id = nullif(current_setting(''t.nt1'', true), '''')::uuid)); update public.records set file_path = (select ''issued/'' || patient_id || ''/'' || id || ''.pdf'' from public.records where id = nullif(current_setting(''t.nt1'', true), '''')::uuid) where id = nullif(current_setting(''t.nt1'', true), '''')::uuid', 'records'),
        'select * from storage.objects where bucket_id = ''records'' and name = ''issued/' || p1 || '/'' || ' || nt1 || '::text || ''.pdf''', 'rows', null),
      ('D1 (issuing doctor) can read the file', 'authenticated', d1, null,
        'select * from storage.objects where bucket_id = ''records'' and name = ''issued/' || p1 || '/'' || ' || nt1 || '::text || ''.pdf''', 'rows', null),
      ('P2 cannot read it', 'authenticated', p2, null,
        'select * from storage.objects where bucket_id = ''records'' and name = ''issued/' || p1 || '/'' || ' || nt1 || '::text || ''.pdf''', 'zero_rows', null),
      ('D2 cannot read it', 'authenticated', d2, null,
        'select * from storage.objects where bucket_id = ''records'' and name = ''issued/' || p1 || '/'' || ' || nt1 || '::text || ''.pdf''', 'zero_rows', null),
      ('a stray file that no record points to is unreadable even by P1', 'authenticated', p1,
        format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'records', file_nt1),
        format('select * from storage.objects where bucket_id = %L and name = %L', 'records', file_nt1), 'zero_rows', null),
      ('P1 cannot upload into the bucket', 'authenticated', p1, null,
        format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'records', 'issued/' || p1 || '/mine.pdf'), 'error', null),
      ('D1 cannot upload into the bucket', 'authenticated', d1, null,
        format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'records', 'issued/' || p1 || '/doctor.pdf'), 'error', null),
      ('P1 cannot delete a file', 'authenticated', p1, null,
        'delete from storage.objects where bucket_id = ''records''', 'error_or_zero', null),
      ('P1 cannot rename or overwrite a file', 'authenticated', p1, null,
        'update storage.objects set name = name || ''x'' where bucket_id = ''records''', 'error_or_zero', null),

      -- ===== private "fonts" bucket (used only by the Edge Function) =====
      ('the fonts bucket is private', 'admin', null, null,
        'select * from storage.buckets where id = ''fonts'' and public = false', 'rows', null),
      ('no storage policy mentions the fonts bucket (app users get nothing)', 'admin', null, null,
        'select * from pg_policies where schemaname = ''storage'' and tablename = ''objects'' and (coalesce(qual, '''') ilike ''%fonts%'' or coalesce(with_check, '''') ilike ''%fonts%'')', 'zero_rows', null),
      ('P1 cannot list or read the fonts', 'authenticated', p1,
        'insert into storage.objects (bucket_id, name) values (''fonts'', ''zz-test-only-font.ttf'')',
        'select * from storage.objects where bucket_id = ''fonts''', 'zero_rows', null),   -- also hides the REAL fonts
      ('D1 cannot upload a font', 'authenticated', d1, null,
        'insert into storage.objects (bucket_id, name) values (''fonts'', ''evil.ttf'')', 'error', null)
    ) as v(label, role, who, pre, stmt, expect, needle)
  loop
    -- back to the admin role; run any setup SQL; refresh the ids used by later tests
    reset role;
    if t.pre is not null then execute t.pre; end if;
    perform set_config('t.mc1', coalesce((select id::text from public.records where consult_id = c1 and title = 'MC first'), ''), true);
    perform set_config('t.mc2', coalesce((select r.id::text from public.records r where r.supersedes_id = nullif(current_setting('t.mc1', true), '')::uuid), ''), true);
    perform set_config('t.rx1', coalesce((select id::text from public.records where consult_id = c1 and title = 'Rx first'), ''), true);
    perform set_config('t.nt1', coalesce((select id::text from public.records where consult_id = c1 and title = 'Note first'), ''), true);
    perform set_config('t.old3', coalesce((select id::text from public.records where consult_id = c3 limit 1), ''), true);

    if t.role = 'authenticated' then
      perform set_config('request.jwt.claims', json_build_object('sub', t.who, 'role', 'authenticated')::text, true);
      set local role authenticated;
    elsif t.role = 'anon' then
      perform set_config('request.jwt.claims', '', true);
      set local role anon;
    elsif t.role = 'service_role' then
      perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
      set local role service_role;
    end if;

    total := total + 1;
    begin
      execute t.stmt;
      get diagnostics n = row_count;
      ok := (t.expect = 'ok' and n = 1) or (t.expect = 'rows' and n >= 1)
            or (t.expect in ('zero_rows', 'error_or_zero') and n = 0);
      detail := 'rows: ' || n;
    exception when others then
      ok := (t.expect = 'error' and (t.needle is null or sqlerrm ilike '%' || t.needle || '%'))
            or t.expect = 'error_or_zero';
      detail := sqlstate || ': ' || sqlerrm;
    end;

    if not ok then failed := failed + 1; end if;
    report := report || E'\n' || case when ok then 'PASS  ' else 'FAIL  ' end || t.label || '  -> ' || detail;
  end loop;

  reset role;

  -- Always abort so nothing is saved (test users, consults, records and storage rows vanish).
  -- Failures come first: the CLI cuts long error messages, so the important lines go at the top.
  raise exception E'RESULT: %\n%\n(Rolled back on purpose; nothing was saved.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    coalesce((select string_agg(l, E'\n') from unnest(string_to_array(report, E'\n')) l where l like 'FAIL%'), ''),
    report;
end;
$$;
