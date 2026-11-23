-- TEST: patient lab uploads. Patient-owned and deletable; PDF/JPG only, 5 MB, 30 per patient;
-- a doctor sees them ONLY during an accepted/active consult with sharing on; the private "labs"
-- bucket enforces the same rules for the files themselves.
--
-- Run:  npx supabase db query --remote --yes --file supabase/tests/labs_security.sql
--
-- Same idea as the other test files: throw-away users, each test runs as the right database role,
-- and the script ALWAYS ends with an error on purpose so nothing is saved. The report starts with
-- "RESULT: ALL n TESTS PASSED" (or "n of m FAILED"), failures listed first.
--
-- NOT covered here: the Storage API itself (upload size/type limits happen there; see the bucket
-- settings test) and the app's picker/compression code.

do $$
declare
  p1 uuid := 'ffffffff-0000-4000-8000-000000000901';  -- patient who shares with doctors
  p2 uuid := 'ffffffff-0000-4000-8000-000000000902';  -- patient who does NOT share
  p3 uuid := 'ffffffff-0000-4000-8000-000000000903';  -- patient at the 30-file limit
  d1 uuid := 'ffffffff-0000-4000-8000-000000000a01';  -- doctor in an active consult with P1 and P2
  d2 uuid := 'ffffffff-0000-4000-8000-000000000a02';  -- doctor with no consults
  c1 uuid := 'ffffffff-0000-4000-8000-000000000b01';  -- P1-D1 active
  c2 uuid := 'ffffffff-0000-4000-8000-000000000b02';  -- P2-D1 active
  q1 text;
  l1 text := 'nullif(current_setting(''t.l1'', true), '''')::uuid';     -- P1's "Blood test" lab row
  t      record;
  n      int;
  ok     boolean;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
  p1o text; p2o text; p3o text;   -- object paths
begin
  q1 := quote_literal(c1::text);
  p1o := p1::text; p2o := p2::text; p3o := p3::text;

  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (values
    (p1, 'lt.p1@docdekat.invalid', 'patient', 'Alya Rahman'),
    (p2, 'lt.p2@docdekat.invalid', 'patient', 'Ben Tan'),
    (p3, 'lt.p3@docdekat.invalid', 'patient', 'Chandra Devi'),
    (d1, 'lt.d1@docdekat.invalid', 'doctor',  'Dr. One'),
    (d2, 'lt.d2@docdekat.invalid', 'doctor',  'Dr. Two')
  ) as x(id, email, role, name);

  insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, specialty) values
    (d1, 'LT-1', true, true, 'Clinic One', 'General Practice'),
    (d2, 'LT-2', true, true, 'Clinic Two', 'Family Medicine');

  insert into public.patient_health (patient_id, date_of_birth, sex, allergies_reviewed, share_with_doctor) values
    (p1, '1990-01-01', 'female', true, true),
    (p2, '1985-05-05', 'male',   true, false),
    (p3, '1980-03-03', 'male',   true, true);

  insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration, status, accepted_at) values
    (c1, p1, d1, 'chat', 'cough', 'today', 'active', now()),
    (c2, p2, d1, 'chat', 'cough', 'today', 'active', now());

  -- Files already uploaded to Storage (as the Storage API would have stored them).
  insert into storage.objects (bucket_id, name, metadata) values
    ('labs', p1o || '/blood.pdf',  '{"size": 120000,  "mimetype": "application/pdf"}'),
    ('labs', p1o || '/scan.jpg',   '{"size": 300000,  "mimetype": "image/jpeg"}'),
    ('labs', p1o || '/big.pdf',    '{"size": 6000000, "mimetype": "application/pdf"}'),
    ('labs', p1o || '/wrong.jpg',  '{"size": 1000,    "mimetype": "image/png"}'),
    ('labs', p2o || '/theirs.pdf', '{"size": 1000,    "mimetype": "application/pdf"}'),
    ('labs', p3o || '/new.pdf',    '{"size": 1000,    "mimetype": "application/pdf"}');

  for t in
    select * from (values
      -- label, role, who, pre (admin SQL run first), stmt, expect, needle
      -- (expect: ok = 1 row/affected, rows = 1+, zero_rows, error, error_or_zero)

      -- ===== no direct writes =====
      ('P1 cannot insert a lab row directly', 'authenticated', p1, null,
        format('insert into public.lab_uploads (patient_id, title, file_path, mime_type, size_bytes) values (%L, %L, %L, %L, %L)', p1, 'x', p1o || '/x.pdf', 'application/pdf', 100), 'error', 'permission denied'),
      ('P1 cannot update a lab row directly', 'authenticated', p1, null,
        'update public.lab_uploads set title = ''x''', 'error', 'permission denied'),
      ('P1 cannot delete a lab row directly', 'authenticated', p1, null,
        'delete from public.lab_uploads', 'error', 'permission denied'),
      ('anon cannot read lab uploads', 'anon', null, null, 'select * from public.lab_uploads', 'error', 'permission denied'),
      ('anon cannot register an upload', 'anon', null, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/blood.pdf', 'x'), 'error', 'permission denied'),
      ('anon cannot call the doctor-access helper', 'anon', null, null,
        format('select public.doctor_can_read_lab_file(%L)', p1o || '/blood.pdf'), 'error', 'permission denied'),

      -- ===== registering an upload =====
      ('a doctor cannot register lab files', 'authenticated', d1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/blood.pdf', 'x'), 'error', 'Only patients'),
      ('P2 cannot register a file from P1''s folder', 'authenticated', p2, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/scan.jpg', 'stolen'), 'error', 'own folder'),
      ('P1 cannot register a file from P2''s folder', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p2o || '/theirs.pdf', 'stolen'), 'error', 'own folder'),
      ('a path that climbs out of the folder is refused', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/../' || p2o || '/theirs.pdf', 'sneaky'), 'error', 'own folder'),
      ('only PDF/JPG names are accepted (.exe refused)', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/virus.exe', 'x'), 'error', 'own folder'),
      ('a file that was never uploaded is refused', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/missing.pdf', 'x'), 'error', 'upload the file first'),
      ('a file over 5 MB is refused', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/big.pdf', 'Huge scan'), 'error', 'too large'),
      ('a file whose real type is PNG is refused even if named .jpg', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/wrong.jpg', 'Sneaky PNG'), 'error', 'PDF or JPG'),
      ('an empty title is refused', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/scan.jpg', '   '), 'error', 'title'),
      ('a title over 100 characters is refused', 'authenticated', p1, null,
        'select public.register_lab_upload(' || quote_literal(p1o || '/scan.jpg') || ', repeat(''x'', 101))', 'error', 'title'),
      ('a test date in the future is refused', 'authenticated', p1, null,
        'select public.register_lab_upload(' || quote_literal(p1o || '/scan.jpg') || ', ''Future'', current_date + 5)', 'error', 'check the date'),
      ('P1 registers a PDF (allowed)', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L, current_date - 3)', p1o || '/blood.pdf', 'Blood test'), 'ok', null),
      ('P1 registers a JPG (allowed)', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/scan.jpg', 'X-ray report'), 'ok', null),
      ('the same file cannot be added twice', 'authenticated', p1, null,
        format('select public.register_lab_upload(%L, %L)', p1o || '/blood.pdf', 'Again'), 'error', 'already been added'),
      ('stored size and type come from the real file, not from the app', 'admin', null, null,
        format('select * from public.lab_uploads where patient_id = %L and file_path = %L and size_bytes = 120000 and mime_type = %L', p1, p1o || '/blood.pdf', 'application/pdf'), 'rows', null),
      ('the 30-file limit is enforced', 'authenticated', p3,
        format('insert into public.lab_uploads (patient_id, title, file_path, mime_type, size_bytes) select %1$L, ''file '' || g, %2$L || ''/f'' || g || ''.pdf'', ''application/pdf'', 1000 from generate_series(1, 30) g', p3, p3o),
        format('select public.register_lab_upload(%L, %L)', p3o || '/new.pdf', 'One too many'), 'error', 'at most 30'),

      -- ===== who can read the rows =====
      ('P1 reads their own lab rows', 'authenticated', p1, null,
        format('select * from public.lab_uploads where patient_id = %L', p1), 'rows', null),
      ('P2 cannot read P1''s lab rows', 'authenticated', p2, null,
        format('select * from public.lab_uploads where patient_id = %L', p1), 'zero_rows', null),
      ('a doctor cannot read the lab table directly', 'authenticated', d1, null,
        'select * from public.lab_uploads', 'zero_rows', null),

      -- ===== doctor access: only an accepted/active consult with sharing on =====
      ('D1 sees P1''s labs during the active consult (sharing on)', 'authenticated', d1, null,
        'select * from public.consult_lab_uploads where consult_id = ' || q1, 'rows', null),
      ('the doctor view lists only title, date, type, size and path', 'admin', null, null,
        'select 1 where not exists (select 1 from information_schema.columns where table_schema = ''public'' and table_name = ''consult_lab_uploads'' and column_name not in (''consult_id'', ''id'', ''patient_id'', ''title'', ''taken_on'', ''mime_type'', ''size_bytes'', ''file_path'', ''created_at''))', 'ok', null),
      ('D2 (no consult) sees nothing', 'authenticated', d2, null,
        'select * from public.consult_lab_uploads', 'zero_rows', null),
      ('P1 gets nothing from the doctor view', 'authenticated', p1, null,
        'select * from public.consult_lab_uploads', 'zero_rows', null),
      ('D1 sees nothing of P2''s labs when P2 does not share', 'authenticated', d1,
        format('insert into public.lab_uploads (patient_id, title, file_path, mime_type, size_bytes) values (%L, %L, %L, %L, 1000)', p2, 'Private result', p2o || '/theirs.pdf', 'application/pdf'),
        format('select * from public.consult_lab_uploads where patient_id = %L', p2), 'zero_rows', null),
      ('D1 loses access when P1 switches sharing off', 'authenticated', d1,
        format('update public.patient_health set share_with_doctor = false where patient_id = %L', p1),
        'select * from public.consult_lab_uploads where consult_id = ' || q1, 'zero_rows', null),
      ('D1 sees them again when sharing is back on', 'authenticated', d1,
        format('update public.patient_health set share_with_doctor = true where patient_id = %L', p1),
        'select * from public.consult_lab_uploads where consult_id = ' || q1, 'rows', null),
      ('D1 loses access once the consult is completed', 'authenticated', d1,
        format('update public.consults set status = %L where id = %L', 'completed', c1),
        'select * from public.consult_lab_uploads where consult_id = ' || q1, 'zero_rows', null),
      ('D1 has no access while the consult is only requested', 'authenticated', d1,
        format('update public.consults set status = %L where id = %L', 'requested', c1),
        'select * from public.consult_lab_uploads where consult_id = ' || q1, 'zero_rows', null),
      ('access is back when the consult is active again', 'authenticated', d1,
        format('update public.consults set status = %L where id = %L', 'active', c1),
        'select * from public.consult_lab_uploads where consult_id = ' || q1, 'rows', null),

      -- ===== the files themselves (private "labs" bucket policies) =====
      ('P1 can read their own file', 'authenticated', p1, null,
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'rows', null),
      ('P2 cannot read P1''s file', 'authenticated', p2, null,
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'zero_rows', null),
      ('D2 (no consult) cannot read it', 'authenticated', d2, null,
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'zero_rows', null),
      ('D1 can read it during the active consult (sharing on)', 'authenticated', d1, null,
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'rows', null),
      ('D1 cannot read an unregistered stray file of P1', 'authenticated', d1, null,
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/big.pdf'), 'zero_rows', null),
      ('D1 cannot read P2''s file (P2 does not share)', 'authenticated', d1, null,
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p2o || '/theirs.pdf'), 'zero_rows', null),
      ('D1 loses the file once the consult is completed', 'authenticated', d1,
        format('update public.consults set status = %L where id = %L', 'completed', c1),
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'zero_rows', null),
      ('D1 cannot upload into a patient''s folder', 'authenticated', d1,
        format('update public.consults set status = %L where id = %L', 'active', c1),
        format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'labs', p1o || '/doctor.pdf'), 'error', null),
      ('P1 can upload into their own folder', 'authenticated', p1, null,
        format('insert into storage.objects (bucket_id, name, owner) values (%L, %L, %L)', 'labs', p1o || '/tmp.pdf', p1), 'ok', null),
      ('P1 cannot upload into P2''s folder', 'authenticated', p1, null,
        format('insert into storage.objects (bucket_id, name, owner) values (%L, %L, %L)', 'labs', p2o || '/planted.pdf', p1), 'error', null),
      ('P2 cannot delete P1''s file', 'authenticated', p2, null,
        format('delete from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'zero_rows', null),
      ('P1 can delete their own file', 'authenticated', p1, null,
        format('delete from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/tmp.pdf'), 'ok', null),
      ('P1 cannot rename or replace a file in place', 'authenticated', p1, null,
        format('update storage.objects set name = name || ''x'' where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'error_or_zero', null),

      -- ===== deleting a lab upload =====
      ('P2 cannot delete P1''s lab upload', 'authenticated', p2, null,
        'select public.delete_lab_upload(' || l1 || ')', 'error', 'not found'),
      ('D1 (the doctor) cannot delete it', 'authenticated', d1, null,
        'select public.delete_lab_upload(' || l1 || ')', 'error', 'not found'),
      ('P1 deletes their upload (allowed) and gets the file path back', 'authenticated', p1, null,
        'select 1 where public.delete_lab_upload(' || l1 || ') = ' || quote_literal(p1o || '/blood.pdf'), 'ok', null),
      ('the row is gone', 'admin', null, null,
        format('select * from public.lab_uploads where file_path = %L', p1o || '/blood.pdf'), 'zero_rows', null),
      ('the doctor no longer sees the deleted upload', 'authenticated', d1, null,
        format('select * from public.consult_lab_uploads where file_path = %L', p1o || '/blood.pdf'), 'zero_rows', null),
      ('...and the doctor can no longer open its file', 'authenticated', d1, null,
        format('select * from storage.objects where bucket_id = %L and name = %L', 'labs', p1o || '/blood.pdf'), 'zero_rows', null),
      ('deleting twice fails', 'authenticated', p1, null,
        'select public.delete_lab_upload(' || l1 || ')', 'error', 'not found'),
      ('the other upload (X-ray) is untouched', 'authenticated', p1, null,
        format('select * from public.lab_uploads where file_path = %L', p1o || '/scan.jpg'), 'rows', null),

      -- ===== bucket settings =====
      ('the labs bucket is private, 5 MB, PDF and JPEG only', 'admin', null, null,
        'select * from storage.buckets where id = ''labs'' and public = false and file_size_limit = 5242880 and allowed_mime_types @> array[''application/pdf'', ''image/jpeg''] and cardinality(allowed_mime_types) = 2', 'rows', null)
    ) as v(label, role, who, pre, stmt, expect, needle)
  loop
    -- back to the admin role; run any setup SQL; refresh the id used by later tests
    reset role;
    if t.pre is not null then execute t.pre; end if;
    perform set_config('t.l1', coalesce((select id::text from public.lab_uploads
                                          where patient_id = p1 and file_path = p1o || '/blood.pdf'), ''), true);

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

  -- Failures come first: the CLI cuts long error messages, so the important lines go at the top.
  raise exception E'RESULT: %\n%\n(Rolled back on purpose; nothing was saved.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    coalesce((select string_agg(l, E'\n') from unnest(string_to_array(report, E'\n')) l where l like 'FAIL%'), ''),
    report;
end;
$$;
