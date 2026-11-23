# DocDekat

**A "Grab for doctors" prototype for Malaysia, starting in Johor Bahru.**
A patient describes their symptoms, sees nearby online doctors, and consults by chat (video and clinic
visits are on the way). Doctors earn a **Bronze / Silver / Gold** tier for how well they serve patients,
not for how many they see.

> **This is a prototype.** It uses **sample data only**: no real patients, no real doctors and no real
> medical decisions. Every MC and prescription carries the watermark **SAMPLE – NOT VALID**.
> **In an emergency, call 999.**

## What works today

| Area | Status |
|---|---|
| Sign up / log in, patient or doctor role | Done |
| Patient health profile (age, sex and allergies required) | Done |
| Doctor onboarding: MMC number, specialty, clinic, location | Done |
| Nearby doctors (PostGIS search, radius 10 → 20 → 50 km, sort by nearest / fastest / top tier) | Done |
| Consult requests, accept / pass, 5-minute expiry, real-time chat, leave / auto-close | Done |
| Doctor's plan: summary, MC, prescription as versioned, immutable records with watermarked PDFs | Done |
| Visits and follow-ups (doctor suggests, patient confirms), directions (Google Maps / Waze), patient lab uploads | Done (video join is "coming soon") |
| Feedback, tier calculation, doctor dashboard stats | Planned (step 9) |
| Push notifications, shareable Android build | Planned (step 10) |
| Video calls, payments in RM, admin panel, BM language | Later |

## Tech stack

- **App:** React Native + Expo (SDK 58), TypeScript (strict), Expo Router, NativeWind (Tailwind)
- **Data:** Supabase JS v2, TanStack Query, Realtime for requests and chat
- **Backend:** Supabase: Postgres + PostGIS, Auth, Realtime, Storage, Edge Functions, `pg_cron` (region: Singapore)
- **PDFs:** an Edge Function (Deno + `pdf-lib`) with Noto Sans fonts for Chinese and Tamil names

## How the data is protected

Every table has Row Level Security **and** explicit `GRANT`s (this project does not auto-expose new tables).
The important rules live in the database, not only in the app:

- Patients and doctors can only read their own consults, messages and records.
- Consult status changes go through database functions (`request_consult`, `accept_consult`, ...).
  The app has no direct write access to `consults`.
- Doctors cannot change their own `verified`, `tier` or `rating` (column grants plus a guard trigger).
- A doctor sees a patient's **age, sex, blood type, allergies and conditions** only during an accepted or
  active consult, and only if the patient has "share with my doctor" switched on. Never the phone or the
  emergency contact.
- Records are immutable once issued; a correction is a new version. Files live in a **private** Storage
  bucket and are opened through short-lived signed URLs.
- Lab uploads are patient-owned and deletable; a doctor sees them only during an active consult with sharing on.
- Each area has a rolled-back SQL test in `supabase/tests/` that tries to break these rules.

## Getting started

You need Node 20+ (developed on Node 24) and the **Expo Go** app on your phone.

```bash
npm install
cp .env.example .env        # then fill in your own Supabase values (see below)
npx expo start -c           # scan the QR code with Expo Go
```

`.env` (never commit it; it is git-ignored):

```
EXPO_PUBLIC_SUPABASE_URL=https://<your-project-ref>.supabase.co
EXPO_PUBLIC_SUPABASE_KEY=<your publishable / anon key>
```

Only the **publishable (anon)** key belongs in the app. **Never** put the Supabase `service_role` / secret
key in the app or in Git.

Press `w` in the Expo terminal to open the web build, handy for testing two logins at once (one on the
phone, one in the browser).

## Database and backend

Database changes are SQL files in `supabase/migrations/`, applied with the Supabase CLI (`npx supabase`).
Newer CLI versions default to a local stack, so use `--remote` for the hosted project.

```bash
npx supabase login
npx supabase link --project-ref <your-project-ref>
npx supabase db push --remote                      # apply migrations

# 48 fake doctors across Malaysia (all marked is_sample, no usable passwords)
npx supabase db query --remote --file supabase/seeds/sample_doctors.sql
npx supabase db query --remote --file supabase/seeds/remove_sample_doctors.sql   # remove them again

# upload the PDF fonts, then deploy the PDF function
npx supabase storage cp --experimental --remote supabase/fonts/NotoSansSC-Subset.ttf ss:///fonts/NotoSansSC-Subset.ttf
npx supabase storage cp --experimental --remote supabase/fonts/NotoSansTamil-Regular.ttf ss:///fonts/NotoSansTamil-Regular.ttf
npx supabase functions deploy render-record --use-api --remote=<your-project-ref>
```

Security tests (each runs inside a transaction that **always rolls back**, so nothing is saved; read the
`RESULT:` line at the top of the output):

```bash
npx supabase db query --remote --file supabase/tests/doctor_protection.sql
npx supabase db query --remote --file supabase/tests/consult_security.sql
npx supabase db query --remote --file supabase/tests/records_security.sql
npx supabase db query --remote --file supabase/tests/visits_security.sql
npx supabase db query --remote --file supabase/tests/labs_security.sql
```

`scripts/check-render-record.mjs` checks the PDF function from outside (401 / 403 / idempotency); the
usage is in the comment at the top of that file.

## Project layout

```
src/app/            screens (Expo Router): (auth) login / sign-up, (app) tabs, consult chat, ...
src/components/     small reusable components
src/lib/            data and Supabase queries (auth, consults, records, nearby, ...)
supabase/
  migrations/       every schema change, in order
  functions/        Edge Functions (render-record)
  seeds/            sample doctors
  tests/            security tests
  fonts/            Noto Sans SC (subset) and Tamil, with licence notes
```

Design: background `#F4F7F6`, cards white, primary teal `#0F766E`, Space Grotesk for headings and Inter for
body text. Malaysia defaults: RM, kg, cm, +60 phone numbers, emergency number 999.

## Licence

Not decided yet. Until one is chosen, all rights are reserved. The fonts in `supabase/fonts/` are under the
SIL Open Font License (see the README there).
