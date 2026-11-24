-- TEST: push notifications (tokens, the on/off switch, when pings are queued, and what they say).
--   * The app can register / forget ITS OWN phone and flip its own switch, and nothing else: it cannot read
--     tokens or the send log, and cannot call the sending functions.
--   * Pings are queued at the right moments, only to the right person, only if they have a token and
--     notifications are on, chat pings are throttled, an expiring request is nudged once.
--   * No medical detail ever leaves the database: the queued web requests contain only fixed generic
--     text, a kind and a consult id.
--
-- Nothing is actually sent: the script uses its own throw-away vault secrets and ALWAYS ends with an
-- error on purpose, so every queued web request and every row is rolled back.
--
-- Needs migration 20261130100000_push_fixed_text.sql (the queued request holds only user_id, kind, consult_id).
-- Run:  npx supabase db query --remote --yes --file supabase/tests/push_security.sql
-- The report starts with "RESULT: ALL n TESTS PASSED" (or "n of m FAILED"), failures listed first.

do $$
declare
  p1 uuid := 'ffffffff-0000-4000-8000-000000004001';  -- Alya Rahman, has a phone
  p2 uuid := 'ffffffff-0000-4000-8000-000000004002';  -- Ben Tan, no phone registered
  p3 uuid := 'ffffffff-0000-4000-8000-000000004003';
  d1 uuid := 'ffffffff-0000-4000-8000-000000004101';  -- has a phone
  d2 uuid := 'ffffffff-0000-4000-8000-000000004102';  -- has a phone but notifications OFF
  c1 uuid := 'ffffffff-0000-4000-8000-000000004201';  -- P1 -> D1
  c2 uuid := 'ffffffff-0000-4000-8000-000000004202';  -- P2 -> D2
  c3 uuid := 'ffffffff-0000-4000-8000-000000004203';  -- P3 -> D1, about to expire
  t_p1 text := 'ExponentPushToken[p1-phone]';
  t_d1 text := 'ExponentPushToken[d1-phone]';
  t_d2 text := 'ExponentPushToken[d2-phone]';
  q1 text; q3 text;
  t      record;
  n      int;
  ok     boolean;
  detail text;
  report text := '';
  total  int := 0;
  failed int := 0;
begin
  q1 := quote_literal(c1::text); q3 := quote_literal(c3::text);

  -- ---- setup (admin role) --------------------------------------------------------------
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
         x.email, '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('role', x.role, 'full_name', x.name), now(), now(), '', '', '', ''
  from (values
    (p1, 'pu.p1@docdekat.invalid', 'patient', 'Alya Rahman'),
    (p2, 'pu.p2@docdekat.invalid', 'patient', 'Ben Tan'),
    (p3, 'pu.p3@docdekat.invalid', 'patient', 'Chandra Devi'),
    (d1, 'pu.d1@docdekat.invalid', 'doctor',  'Dr. One'),
    (d2, 'pu.d2@docdekat.invalid', 'doctor',  'Dr. Two')
  ) as x(id, email, role, name);

  insert into public.doctors (id, mmc_number, verified, is_online, clinic_name, specialty) values
    (d1, 'PU-1', true, true, 'Clinic One', 'General Practice'),
    (d2, 'PU-2', true, true, 'Clinic Two', 'Family Medicine');

  insert into public.push_tokens (token, user_id, platform) values (t_p1, p1, 'android'), (t_d1, d1, 'android'), (t_d2, d2, 'ios');
  insert into public.push_prefs (user_id, enabled) values (d2, false);

  -- The test's own vault entries (the real ones, if you set them up, come back when this rolls back).
  delete from vault.secrets where name in ('push_secret', 'push_url');
  perform vault.create_secret('test-only-secret', 'push_secret');
  perform vault.create_secret('https://example.invalid/functions/v1/send-push', 'push_url');

  for t in
    select * from (values
      -- label, role, who, stmt, expect, needle
      -- (expect: ok = 1 row/affected, rows = 1+, zero_rows, error)

      -- ===== the app can only manage its own phone and switch =====
      ('P2 registers a phone', 'authenticated', p2,
        'select public.register_push_token(''ExponentPushToken[p2-phone]'', ''android'')', 'ok', null),
      ('a malformed token is refused', 'authenticated', p2,
        'select public.register_push_token(''not-a-token'', ''android'')', 'error', 'not a push token'),
      ('an unknown platform is refused', 'authenticated', p2,
        'select public.register_push_token(''ExponentPushToken[x]'', ''windows'')', 'error', 'Unknown platform'),
      ('anon cannot register a phone', 'anon', null,
        'select public.register_push_token(''ExponentPushToken[x]'', ''android'')', 'error', 'permission denied'),
      ('the app cannot read tokens', 'authenticated', p1,
        'select * from public.push_tokens', 'error', 'permission denied'),
      ('the app cannot insert tokens directly', 'authenticated', p1,
        format('insert into public.push_tokens (token, user_id, platform) values (%L, %L, ''android'')', 'ExponentPushToken[sneaky]', p1), 'error', 'permission denied'),
      ('the app cannot read the send log', 'authenticated', p1,
        'select * from public.push_log', 'error', 'permission denied'),
      ('anon cannot flip the switch', 'anon', null,
        'select public.set_push_enabled(false)', 'error', 'permission denied'),
      ('P1 cannot call the sender', 'authenticated', p1,
        format('select public.queue_push(%L, ''request'', null)', d1), 'error', 'permission denied'),
      ('P1 cannot read the notification texts function', 'authenticated', p1,
        'select * from public.push_text(''request'')', 'error', 'permission denied'),
      ('P1 cannot run the expiry job', 'authenticated', p1,
        'select public.push_expiring_requests()', 'error', 'permission denied'),
      ('P1 cannot call a trigger function directly', 'authenticated', p1,
        'select public.push_on_message()', 'error', 'permission denied'),
      ('P2 cannot forget P1''s phone (no effect)', 'authenticated', p2,
        format('select public.unregister_push_token(%L)', t_p1), 'ok', null),
      ('...P1''s phone is still registered', 'admin', null,
        format('select * from public.push_tokens where token = %L and user_id = %L', t_p1, p1), 'rows', null),
      ('a phone that logs in as someone else moves to that account (P1 registers, then P2)', 'authenticated', p1,
        'select public.register_push_token(''ExponentPushToken[shared-phone]'', ''android'')', 'ok', null),
      ('...P2 registers the same phone', 'authenticated', p2,
        'select public.register_push_token(''ExponentPushToken[shared-phone]'', ''android'')', 'ok', null),
      ('...now it belongs to P2 only', 'admin', null,
        'select 1 where (select count(*) from public.push_tokens where token = ''ExponentPushToken[shared-phone]'' and user_id = ' || quote_literal(p2::text) || ') = 1', 'ok', null),
      ('P2 forgets their own phone on log out', 'authenticated', p2,
        'select public.unregister_push_token(''ExponentPushToken[shared-phone]'')', 'ok', null),
      ('...it is gone', 'admin', null,
        'select 1 where not exists (select 1 from public.push_tokens where token = ''ExponentPushToken[shared-phone]'')', 'ok', null),
      ('P1 cannot read P2''s notification setting', 'authenticated', p1,
        format('select * from public.push_prefs where user_id = %L', d2), 'zero_rows', null),

      -- ===== a new request pings the doctor =====
      ('a request is created (P1 -> D1)', 'admin', null,
        format('insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration) values (%L, %L, %L, ''chat'', ''SECRETSYMPTOM headache and fever'', ''today'')', c1, p1, d1), 'ok', null),
      ('D1 (has a phone) is pinged once', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''request'' and consult_id = %L) = 1', d1, c1), 'ok', null),
      ('a request to D2 (notifications OFF) pings nobody', 'admin', null,
        format('insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration) values (%L, %L, %L, ''chat'', ''SECRETSYMPTOM rash'', ''today'')', c2, p2, d2), 'ok', null),
      ('...D2 got nothing', 'admin', null,
        format('select 1 where not exists (select 1 from public.push_log where user_id = %L)', d2), 'ok', null),

      -- ===== accept, messages, documents, follow-ups ping the patient =====
      ('D1 accepts', 'admin', null,
        format('update public.consults set status = ''accepted'', accepted_at = now(), responded_at = now() where id = %L', c1), 'ok', null),
      ('P1 is told once', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''accepted'') = 1', p1), 'ok', null),
      ('the doctor writes (with secret words in it)', 'admin', null,
        format('insert into public.messages (consult_id, sender_id, body) values (%L, %L, ''SECRETMSG you have a chest infection'')', c1, d1), 'ok', null),
      ('P1 is pinged', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''message_doctor'') = 1', p1), 'ok', null),
      ('a second message right away does NOT ping again (2-minute throttle)', 'admin', null,
        format('insert into public.messages (consult_id, sender_id, body) values (%L, %L, ''SECRETMSG second'')', c1, d1), 'ok', null),
      ('...still one ping', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''message_doctor'') = 1', p1), 'ok', null),
      ('the patient writes back', 'admin', null,
        format('insert into public.messages (consult_id, sender_id, body) values (%L, %L, ''SECRETMSG thank you'')', c1, p1), 'ok', null),
      ('D1 is pinged "from your patient"', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''message_patient'') = 1', d1), 'ok', null),
      ('a document is issued', 'admin', null,
        format('insert into public.records (patient_id, doctor_id, consult_id, type, title, details, patient_name, doctor_name) values (%L, %L, %L, ''note'', ''Consult summary'', ''{"summary":"SECRETSUMMARY"}'', ''Alya Rahman'', ''Dr. One'')', p1, d1, c1), 'ok', null),
      ('P1 is pinged about the document', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''document'') = 1', p1), 'ok', null),
      ('a follow-up is proposed', 'admin', null,
        format('insert into public.visits (consult_id, patient_id, doctor_id, mode, scheduled_at, reason) values (%L, %L, %L, ''clinic'', now() + interval ''3 days'', ''SECRETREASON recheck'')', c1, p1, d1), 'ok', null),
      ('P1 is pinged about the follow-up', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''followup'') = 1', p1), 'ok', null),
      ('the patient confirming it pings nobody', 'admin', null,
        format('update public.visits set status = ''confirmed'', confirmed_at = now() where consult_id = %L', c1), 'ok', null),
      ('...the doctor got no follow-up ping', 'admin', null,
        format('select 1 where not exists (select 1 from public.push_log where user_id = %L and kind = ''followup'')', d1), 'ok', null),

      -- ===== the "request expiring soon" nudge =====
      ('a second request to D1 that expires in 1 minute', 'admin', null,
        format('insert into public.consults (id, patient_id, doctor_id, mode, symptoms, duration, expires_at) values (%L, %L, %L, ''chat'', ''SECRETSYMPTOM cough'', ''today'', now() + interval ''1 minute'')', c3, p3, d1), 'ok', null),
      ('the expiry job runs', 'admin', null,
        'select public.push_expiring_requests()', 'ok', null),
      ('D1 is nudged once about c3', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''request_expiring'' and consult_id = %L) = 1', d1, c3), 'ok', null),
      ('the job runs again: still only one nudge', 'admin', null,
        'select public.push_expiring_requests()', 'ok', null),
      ('...count is still 1', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where kind = ''request_expiring'') = 1', null), 'ok', null),
      ('...and the accepted request c1 was never nudged', 'admin', null,
        'select 1 where not exists (select 1 from public.push_log where kind = ''request_expiring'' and consult_id = ' || q1 || ')', 'ok', null),

      -- ===== what actually leaves the database =====
      ('web requests were queued for the sender', 'admin', null,
        'select 1 where (select count(*) from net.http_request_queue where url like ''https://example.invalid/%'') >= 6', 'ok', null),
      ('NO symptoms, chat text, summary, reason or name in any queued request', 'admin', null,
        'select 1 where not exists (select 1 from net.http_request_queue q where convert_from(q.body, ''utf8'') ~* ''SECRET|chest|infection|Alya|Ben Tan|Chandra|recheck|headache'')', 'ok', null),
      ('every queued request carries ONLY user_id, kind and consult_id (no title, text, channel or data)', 'admin', null,
        'select 1 where exists (select 1 from net.http_request_queue q where q.url like ''https://example.invalid/%'') and not exists (select 1 from net.http_request_queue q where (select array_agg(k order by k) from jsonb_object_keys(convert_from(q.body, ''utf8'')::jsonb) k) is distinct from array[''consult_id'',''kind'',''user_id''])', 'ok', null),
      ('new requests are sent as kind "request"; the loud channel and the words come from the fixed text', 'admin', null,
        'select 1 where exists (select 1 from net.http_request_queue q where convert_from(q.body, ''utf8'')::jsonb ->> ''kind'' = ''request'') and exists (select 1 from public.push_text(''request'') where channel = ''requests'' and title = ''New consult request'')', 'ok', null),
      ('the sender (service role) can read the fixed texts', 'service_role', null,
        'select * from public.push_text(''message_doctor'')', 'rows', null),
      ('an unknown kind has no text, so nothing can be sent for it', 'service_role', null,
        'select * from public.push_text(''free_text'')', 'zero_rows', null),
      ('every fixed text is short, generic and free of medical detail', 'admin', null,
        'select 1 where not exists (select 1 from unnest(array[''request'',''request_expiring'',''accepted'',''message_doctor'',''message_patient'',''document'',''followup'']) k, lateral public.push_text(k) t where length(t.title) > 40 or length(t.body) > 70 or t.body ~* ''[0-9]|symptom|diagnos|fever|cough|prescri'')', 'ok', null),
      ('the shared secret travels in a header, never in the body', 'admin', null,
        'select 1 where not exists (select 1 from net.http_request_queue q where convert_from(q.body, ''utf8'') like ''%test-only-secret%'') and exists (select 1 from net.http_request_queue q where q.headers ->> ''x-push-secret'' = ''test-only-secret'')', 'ok', null),

      -- ===== the switch =====
      ('P1 turns notifications off', 'authenticated', p1,
        'select public.set_push_enabled(false)', 'ok', null),
      ('...P1''s phones are forgotten', 'admin', null,
        format('select 1 where not exists (select 1 from public.push_tokens where user_id = %L)', p1), 'ok', null),
      ('...P1 sees the setting as off', 'authenticated', p1,
        'select * from public.push_prefs where enabled = false', 'rows', null),
      ('another document for P1', 'admin', null,
        format('insert into public.records (patient_id, doctor_id, consult_id, type, title, details, patient_name, doctor_name) values (%L, %L, %L, ''note'', ''Another'', ''{}'', ''Alya Rahman'', ''Dr. One'')', p1, d1, c1), 'ok', null),
      ('...no new ping (still just the one earlier)', 'admin', null,
        format('select 1 where (select count(*) from public.push_log where user_id = %L and kind = ''document'') = 1', p1), 'ok', null),

      -- ===== not set up yet: nothing breaks =====
      ('remove the vault secrets (as if push was never set up)', 'admin', null,
        'delete from vault.secrets where name in (''push_secret'', ''push_url'')', 'rows', null),
      ('a message still saves fine', 'admin', null,
        format('insert into public.messages (consult_id, sender_id, body) values (%L, %L, ''hello'')', c3, p3), 'ok', null),
      ('...and no ping is logged for it', 'admin', null,
        format('select 1 where not exists (select 1 from public.push_log where consult_id = %L and kind = ''message_patient'')', c3), 'ok', null)
    ) as v(label, role, who, stmt, expect, needle)
  loop
    reset role;

    if t.role = 'authenticated' then
      perform set_config('request.jwt.claims', json_build_object('sub', t.who, 'role', 'authenticated')::text, true);
      set local role authenticated;
    elsif t.role = 'service_role' then
      perform set_config('request.jwt.claims', '', true);
      set local role service_role;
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
  raise exception E'RESULT: %\n%\n(Rolled back on purpose; nothing was saved or sent.)\n%',
    case when failed = 0 then 'ALL ' || total || ' TESTS PASSED'
         else failed || ' of ' || total || ' FAILED' end,
    coalesce((select string_agg(l, E'\n') from unnest(string_to_array(report, E'\n')) l where l like 'FAIL%'), ''),
    report;
end;
$$;
