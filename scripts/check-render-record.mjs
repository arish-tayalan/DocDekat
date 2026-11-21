// Checks that the render-record Edge Function only serves the consult's doctor.
//
// What it does (nothing is created or changed; the function only reads when it refuses):
//   1. no login                          -> expect 401
//   2. a fake token                      -> expect 401
//   3. logged in as a PATIENT, on one of their own records   -> expect 403
//   4. logged in as a PATIENT, on a record id that does not exist -> expect 403 (same answer, so ids can't be probed)
//   5. (optional) logged in as the issuing DOCTOR on that record -> expect 200 and created:false
//      (the file already exists, so this proves the call is idempotent and changes nothing)
//
// Run it from the project folder in PowerShell. The passwords exist only in this terminal session
// and are never written to a file. Close the terminal (or run the Remove-Item line) afterwards.
//
//   $env:PATIENT_EMAIL = "patient@example.com"
//   $env:PATIENT_PASSWORD = "..."
//   $env:DOCTOR_EMAIL = "doctor@example.com"        # optional, enables check 5
//   $env:DOCTOR_PASSWORD = "..."                    # optional
//   node --env-file=.env scripts/check-render-record.mjs
//   Remove-Item Env:PATIENT_PASSWORD, Env:DOCTOR_PASSWORD -ErrorAction SilentlyContinue
//
// The patient needs at least one record (a doctor must have issued one in a consult with them).

import { createClient } from '@supabase/supabase-js';

const url = process.env.EXPO_PUBLIC_SUPABASE_URL;
const key = process.env.EXPO_PUBLIC_SUPABASE_KEY;
if (!url || !key) {
  console.error('Missing EXPO_PUBLIC_SUPABASE_URL / EXPO_PUBLIC_SUPABASE_KEY. Run with: node --env-file=.env scripts/check-render-record.mjs');
  process.exit(2);
}
const { PATIENT_EMAIL, PATIENT_PASSWORD, DOCTOR_EMAIL, DOCTOR_PASSWORD } = process.env;
if (!PATIENT_EMAIL || !PATIENT_PASSWORD) {
  console.error('Set PATIENT_EMAIL and PATIENT_PASSWORD first (see the comments at the top of this file).');
  process.exit(2);
}

const endpoint = `${url.replace(/\/$/, '')}/functions/v1/render-record`;
let failed = 0;

async function call(token, recordId) {
  const res = await fetch(endpoint, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify({ record_id: recordId }),
  });
  let body = null;
  try {
    body = await res.json();
  } catch {
    // not JSON
  }
  return { status: res.status, body };
}

function check(label, got, expected, extra = () => true) {
  const ok = got.status === expected && extra(got.body);
  if (!ok) failed += 1;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}  -> HTTP ${got.status} ${JSON.stringify(got.body)}`);
}

async function signIn(email, password) {
  const client = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data, error } = await client.auth.signInWithPassword({ email, password });
  if (error || !data.session) {
    console.error(`Could not log in as ${email}: ${error?.message ?? 'no session'}`);
    process.exit(2);
  }
  return { client, token: data.session.access_token };
}

// ---- patient ----
const patient = await signIn(PATIENT_EMAIL, PATIENT_PASSWORD);
const { data: mine, error: listError } = await patient.client
  .from('records_with_status')
  .select('id, type, file_path')
  .order('created_at', { ascending: false })
  .limit(1);
if (listError || !mine || mine.length === 0) {
  console.error('This patient has no records yet. Have a doctor issue one first, then run this again.');
  process.exit(2);
}
const recordId = mine[0].id;
const fakeId = '00000000-0000-4000-8000-00000000dead';

check('no login', await call(null, recordId), 401);
check('fake token', await call('not-a-real-token', recordId), 401);
check('patient on their own record (not the doctor)', await call(patient.token, recordId), 403);
check('patient on a record that does not exist (same answer)', await call(patient.token, fakeId), 403);

// ---- doctor (optional) ----
if (DOCTOR_EMAIL && DOCTOR_PASSWORD) {
  const doctor = await signIn(DOCTOR_EMAIL, DOCTOR_PASSWORD);
  if (!mine[0].file_path) {
    console.log('SKIP  doctor check: that record has no file yet, so calling it would create one.');
  } else {
    check(
      'issuing doctor on a record that already has a file (idempotent: nothing created)',
      await call(doctor.token, recordId),
      200,
      (b) => b?.created === false && b?.path === mine[0].file_path,
    );
  }
} else {
  console.log('SKIP  doctor check (set DOCTOR_EMAIL and DOCTOR_PASSWORD to enable it)');
}

console.log(failed === 0 ? '\nAll checks passed.' : `\n${failed} check(s) FAILED.`);
process.exit(failed === 0 ? 0 : 1);
