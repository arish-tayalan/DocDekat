-- TEST: a logged-in doctor must NOT be able to change tier / verified / rating, etc.
--
-- Run:  npx supabase db query --remote --file supabase/tests/doctor_protection.sql
--
-- HOW IT WORKS
--   * Creates two throw-away unverified doctors, then acts as doctor A (role "authenticated"
--     with A's user id in the JWT claims) and tries forbidden and allowed updates.
--   * Phase 1 tests the column-level GRANTs.
--   * Phase 2 temporarily GRANTs update on tier/verified (as if someone made a mistake) and
--     checks the guard TRIGGER still blocks it.
--   * The script ALWAYS ends with an error on purpose: raising an error undoes everything
--     (the fake users, the temporary grant), so nothing is saved. Read the report in the
--     error message: it starts with "RESULT: ALL n TESTS PASSED" or "RESULT: n FAILED".

do $$
declare
  a      uuid := 'ffffffff-0000-4000-8000-00000000000a';
  b      uuid := 'ffffffff-0000-4000-8000-00000000000b';
  t      record;
  n      int;
  ok     boolean;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
  phase2 boolean := false;
  extra  text;
begin
  -- ---- setup (as the admin role): two unverified doctors --------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', 'doctor', 'full_name', x.name), now(), now(), '', '', '', ''
  from (values (a, 'test.a@docdekat.invalid', 'Test Doctor A'),
               (b, 'test.b@docdekat.invalid', 'Test Doctor B')) as x(id, email, name);

  insert into public.doctors (id, mmc_number, clinic_name)
  values (a, 'TEST-A', 'Clinic A'), (b, 'TEST-B', 'Clinic B');

  -- Structural check: doctor_directory exposes only the intended public columns.
  select string_agg(column_name, ', ') into extra
  from information_schema.columns
  where table_schema = 'public' and table_name = 'doctor_directory'
    and column_name not in ('id', 'full_name', 'specialty', 'clinic_name', 'clinic_address',
                            'clinic_lat', 'clinic_lng', 'tier', 'rating', 'avg_reply_minutes',
                            'is_online', 'is_sample');
  total := total + 1;
  if extra is null then
    report := report || E'\nPASS  doctor_directory has only public columns';
  else
    failed := failed + 1;
    report := report || E'\nFAIL  doctor_directory has unexpected columns: ' || extra;
  end if;

  -- ---- act as doctor A ----------------------------------------------------------------
  perform set_config('request.jwt.claims',
                     json_build_object('sub', a, 'role', 'authenticated')::text, true);
  set local role authenticated;

  for t in
    select * from (values
      (1, 'update tier to Gold',        format('update public.doctors set tier = %L where id = %L', 'Gold', a),           'error',     'permission denied'),
      (1, 'update verified to true',    format('update public.doctors set verified = true where id = %L', a),             'error',     'permission denied'),
      (1, 'update rating to 5',         format('update public.doctors set rating = 5 where id = %L', a),                  'error',     'permission denied'),
      (1, 'update avg_reply_minutes',   format('update public.doctors set avg_reply_minutes = 1 where id = %L', a),       'error',     'permission denied'),
      (1, 'update followup_rate',       format('update public.doctors set followup_rate = 1 where id = %L', a),           'error',     'permission denied'),
      (1, 'update is_sample',           format('update public.doctors set is_sample = true where id = %L', a),            'error',     'permission denied'),
      (1, 'insert row with verified',   format('insert into public.doctors (id, verified) values (%L, true)', a),         'error',     'permission denied'),
      (1, 'go online while unverified', format('update public.doctors set is_online = true where id = %L', a),            'error',     'Only verified'),
      (1, 'edit own clinic_name (allowed)', format('update public.doctors set clinic_name = %L where id = %L', 'Edited', a), 'ok',      null),
      (1, 'edit doctor B (RLS: 0 rows)', format('update public.doctors set clinic_name = %L where id = %L', 'Hacked', b),  'zero_rows', null),
      (1, 'read doctor B from doctors table (0 rows)', format('select * from public.doctors where id = %L', b),          'zero_rows', null),
      (1, 'unverified doctor B not in directory', format('select * from public.doctor_directory where id = %L', b),      'zero_rows', null),
      -- Phase 2: GRANT is (wrongly) widened; the trigger must still block.
      (2, 'trigger: tier to Gold',      format('update public.doctors set tier = %L where id = %L', 'Gold', a),           'error',     'Protected doctor fields'),
      (2, 'trigger: verified to true',  format('update public.doctors set verified = true where id = %L', a),             'error',     'Protected doctor fields'),
      (2, 'trigger: tier + verified together', format('update public.doctors set tier = %L, verified = true where id = %L', 'Gold', a), 'error', 'Protected doctor fields')
    ) as v(phase, label, stmt, expect, needle)
  loop
    if t.phase = 2 and not phase2 then
      phase2 := true;
      reset role;
      grant update (tier, verified, rating) on public.doctors to authenticated;  -- undone by rollback
      set local role authenticated;
    end if;

    total := total + 1;
    begin
      execute t.stmt;
      get diagnostics n = row_count;
      ok := (t.expect = 'ok' and n = 1) or (t.expect = 'zero_rows' and n = 0);
      detail := 'rows affected: ' || n;
    exception when others then
      ok := t.expect = 'error' and (t.needle is null or sqlerrm ilike '%' || t.needle || '%');
      detail := sqlstate || ': ' || sqlerrm;
    end;

    if not ok then failed := failed + 1; end if;
    report := report || E'\n' || case when ok then 'PASS  ' else 'FAIL  ' end
              || '[phase ' || t.phase || '] ' || t.label || '  -> ' || detail;
  end loop;

  reset role;

  -- Always abort so nothing is saved (fake users and the temporary grant vanish).
  -- Failures come first: the CLI cuts long error messages, so the important lines go at the top.
  raise exception E'RESULT: %\n%\n(Rolled back on purpose; nothing was saved.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    coalesce((select string_agg(l, E'\n') from unnest(string_to_array(report, E'\n')) l where l like 'FAIL%'), ''),
    report;
end;
$$;
