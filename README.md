# DocDekat

**A "Grab for doctors" app for Malaysia, starting in Johor Bahru.** A patient describes their symptoms,
finds online doctors nearby and consults them by chat. Doctors earn a Bronze, Silver or Gold tier for how
well they look after patients, not for how many they see. One codebase runs on Android and the web, built
with React Native (Expo) and Supabase.

**Live demo:** https://docdekat.pages.dev

> **Prototype · sample data only.** No real patients, no real doctors and no real medical decisions. Every
> MC and prescription is watermarked **SAMPLE – NOT VALID**. The demo is a shared test system, so please do
> not enter real personal or health information. **In an emergency, call 999.**

## Screenshots

| Log in | Home | Nearby doctors | Consult |
|---|---|---|---|
| <img src="docs/screenshots/login-light.jpg" width="200" alt="Log in screen, light theme"> | <img src="docs/screenshots/home-light.jpg" width="200" alt="Patient home screen, light theme"> | <img src="docs/screenshots/doctors-light.jpg" width="200" alt="Nearby doctors list with tier badges, light theme"> | <img src="docs/screenshots/consult-light.jpg" width="200" alt="Consult chat with the doctor's plan, light theme"> |
| <img src="docs/screenshots/login-dark.jpg" width="200" alt="Log in screen, dark theme"> | <img src="docs/screenshots/home-dark.jpg" width="200" alt="Patient home screen, dark theme"> | <img src="docs/screenshots/doctors-dark.jpg" width="200" alt="Nearby doctors list with tier badges, dark theme"> | <img src="docs/screenshots/consult-dark.jpg" width="200" alt="Consult chat with the doctor's plan, dark theme"> |

<sub>Rendered with the app's own components and made-up sample data.</sub>

## Key features

**Patients**
- Describe symptoms, then see verified online doctors nearby (PostGIS search that widens from 10 to 20 to
  50 km), sorted by distance, reply time or tier. If location is refused, type an area or postcode.
- Request a consult (it expires after 5 minutes) and chat in real time.
- Receive the doctor's summary, MC and prescription as PDFs, with Chinese and Tamil names supported.
- Confirm follow-up visits, get directions, upload lab results, rate completed consults.
- Health profile that the doctor can see only during a consult, and only while sharing is switched on.

**Doctors**
- Onboard with MMC number, specialty and clinic location; go online once verified.
- Accept or pass requests, write the plan, issue corrected versions of documents, suggest follow-ups.
- See a performance page: tier, reply time, follow-up completion and anonymous patient comments.

**Across the app**
- Doctor tiers calculated in the database from smoothed feedback (40%), reply time (35%) and follow-up
  completion (25%). Patient numbers never raise a score.
- "Warm Batik" design with light, dark and follow-the-system themes from a single token file; text colour
  pairs are checked for 4.5:1 contrast by a script.
- Push notifications that never contain medical details (built and tested in SQL and unit tests, **not yet
  confirmed on a real device**).

## Tech stack

| Layer | Tools |
|---|---|
| App | React Native, Expo (SDK 58), TypeScript (strict), Expo Router, NativeWind (Tailwind) |
| Data | Supabase JS v2, TanStack Query, Realtime |
| Backend | Supabase: Postgres + PostGIS, Auth, Storage, Edge Functions (Deno), `pg_cron`, `pg_net`, Vault |
| Documents | `pdf-lib` in an Edge Function, Noto fonts |
| Delivery | Cloudflare Pages (web), EAS Build and EAS Update (Android) |

## How security works

The app is treated as untrusted: anyone can call the API with their own account, so the rules live in the
database.

- **Row Level Security on every table, plus explicit `GRANT`s.** New tables are not exposed automatically.
  Patients and doctors read only the consults, messages and records they are part of.
- **State changes go through database functions** (`request_consult`, `accept_consult` and so on). The app
  has no direct write access to consults.
- **Guarded columns.** Doctors cannot change their own `verified`, `tier` or `rating`: column grants, with a
  trigger as a second layer.
- **Minimal health sharing.** During an accepted or active consult, and only with sharing on, the doctor
  sees age, sex, blood type, allergies and conditions. Never the phone number or emergency contact.
- **Immutable records.** An issued MC, prescription or summary cannot be edited or deleted by app users; a
  correction is a new version, and a trigger enforces this. PDFs sit in a private bucket and open through
  short-lived signed URLs.
- **Quiet notifications.** The database sends the push function only who, what kind of event and which
  consult. The wording is a fixed list in the database, so the caller cannot choose the text.
- **Secrets stay out of Git.** The app ships only Supabase's publishable key. Server secrets live in
  Supabase function secrets and Vault.

### Security and logic tests

Nine SQL files in [`supabase/tests/`](supabase/tests) act as different users and try to break the rules.
Each runs in a transaction that **always rolls back**.

| Test file | What it covers | Checks |
|---|---|---:|
| `doctor_protection.sql` | Doctors cannot verify or promote themselves | 16 |
| `consult_security.sql` | Requests, chat, health sharing, leave and auto-close | 77 |
| `records_security.sql` | Issuing, versioning, immutability, file access | 81 |
| `visits_security.sql` | Follow-up visits | 59 |
| `labs_security.sql` | Patient lab uploads | 57 |
| `feedback_security.sql` | Ratings and comments | 56 |
| `tier_logic.sql` | Tier scoring, minimums, cooldown, demotion buffer | 40 |
| `history_security.sql` | Past consults and per-user hiding | 58 |
| `push_security.sql` | Push tokens, triggers, no medical detail leaves the database | 60 |
| **Total** | | **504** |

Plus 5 unit tests for the push function
(`node --test supabase/functions/send-push/message.test.ts`). The SQL tests are run by hand; there is no CI
yet.

## Project structure

```
src/
  app/          screens (Expo Router): (auth) log in and sign up, (app) tabs, consult chat, ...
  components/   small reusable components
  lib/          Supabase queries and app logic (auth, consults, records, nearby, ...)
  theme/        colours, fonts, spacing; light and dark
supabase/
  migrations/   every schema change, in order
  functions/    Edge Functions: render-record (PDFs), send-push
  seeds/        sample doctors
  tests/        security and logic tests
  fonts/        fonts for the PDFs, with licence notes
public/         web app manifest, icons, headers
scripts/        web build step, contrast check, PDF function check
docs/           screenshots and operations guide
```

## Run it locally

You need Node 20 or newer (developed on Node 24), a free Supabase project, and optionally **Expo Go** on a
phone.

**1. Install and configure**

```bash
git clone https://github.com/arish-tayalan/DocDekat.git
cd DocDekat
npm install
cp .env.example .env     # then fill in your project URL and publishable key
```

Use only the **publishable (anon)** key. Never put the secret / `service_role` key in the app or in Git.

**2. Set up the database**

```bash
npx supabase login
npx supabase link --project-ref <your-project-ref>
npx supabase db push --remote
npx supabase db query --remote --file supabase/seeds/sample_doctors.sql     # sample doctors

# PDF fonts and the PDF function
npx supabase storage cp --experimental --remote supabase/fonts/NotoSansSC-Subset.ttf ss:///fonts/NotoSansSC-Subset.ttf
npx supabase storage cp --experimental --remote supabase/fonts/NotoSansTamil-Regular.ttf ss:///fonts/NotoSansTamil-Regular.ttf
npx supabase functions deploy render-record --use-api --remote=<your-project-ref>
```

**3. Start the app**

```bash
npx expo start -c        # press w for the browser, or scan the QR code with Expo Go
```

Sign up once as a patient and once as a doctor. To verify your test doctor (the app cannot do this itself):

```bash
npx supabase db query --remote "update public.doctors set verified = true where mmc_number = '<the test MMC number>';"
```

**4. Run a test** (the result is the `RESULT:` line; the "error" status is the deliberate rollback)

```bash
npx supabase db query --remote --file supabase/tests/consult_security.sql
```

Builds, deployment, push set-up and admin commands are in [docs/OPERATIONS.md](docs/OPERATIONS.md).

## Known limits

- **Not a medical service.** There is no clinical validation, regulatory approval or real doctor. MMC
  numbers are checked by hand, if at all.
- **Fake reviews are possible.** A rating needs a completed consult with a reply, one per consult, but
  accounts are free. Real protection needs verified identity and abuse detection.
- **Video calls and payments are not built.** The app offers "video" as a consult type, but it is chat only
  for now.
- **Push is unconfirmed on a real phone**, and is not available on the web or in Expo Go.
- **No iPhone build** (needs a paid Apple Developer account); iPhone users use the web version.
- **No real deletion in the app.** "Remove from my list" hides a consult for one user. Medical records
  deletion (for example a PDPA request) would be an admin process, which does not exist yet.
- **Testing gaps:** no CI and no automated UI tests.
- On the web, place names are looked up with OpenStreetMap Nominatim, a third-party service.
- A development-only `ROUTE_NAMES_CHANGED` warning can appear after refreshing some tabs in the browser.
- Sample doctors have made-up ratings.

## How it was built

Developed with AI-assisted tooling (Claude Code). Requirements, architecture, security design, testing and
review by me.

## Licence

All rights reserved. The code is public for viewing; no permission is given to copy, change or
redistribute it. The fonts in `supabase/fonts/` are under the SIL Open Font License (see the
[README there](supabase/fonts/README.md)).
