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
| Patient feedback, doctor tiers (Bronze / Silver / Gold, or "New"), doctor dashboard | Done |
| Past consults for patients and doctors (read-only), with "remove from my list" (hides for you only, nothing is deleted) | Done |
| Shareable Android build (EAS APK) | Done (10a) |
| Push notifications (new request, accept, message, document, follow-up; on/off in Profile) | Built and tested by SQL and unit tests (60 + 5 checks); **not yet confirmed on a real device** (needs Firebase set-up and a new APK) |
| Web version for iPhone (Cloudflare Pages, Add to Home Screen) | Built; needs your Cloudflare deploy (10d) |
| Updates to installed apps without a new APK (EAS Update) | Set up; needs one new APK build first |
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
npx supabase db query --remote --file supabase/tests/feedback_security.sql
npx supabase db query --remote --file supabase/tests/tier_logic.sql
npx supabase db query --remote --file supabase/tests/history_security.sql
npx supabase db query --remote --file supabase/tests/push_security.sql
node --test supabase/functions/send-push/message.test.ts     # send-push never uses caller-supplied text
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

## Design: "Warm Batik" and dark mode

All colours, fonts, corner radius and spacing live in **one file: `src/theme/tokens.js`**. Screens use class names such as
`bg-bg`, `text-ink`, `bg-accent`, `rounded-card`; those read the theme, so changing a value in `tokens.js` re-colours every
screen. Raw colours for icons and switches come from `useTheme().c` (or the `Icon` component).

- **Light** (Warm Batik): sand background, white cards with a 1.5px sand border, deep-teal banner, amber main buttons,
  gold ring on the logo and avatars.
- **Dark** (Batik at night): the same layout in dark teal with a lighter amber button.
- **Profile > Appearance**: System / Light / Dark. The choice is remembered on the device (phone storage, or the browser's
  localStorage) and applies at once. "System" follows the phone.
- Font: Nunito (weights 400 to 900). Use `Text` and `TextInput` from `@/components/Text`, not the react-native ones: they pick the
  right Nunito file from the `font-bold` / `font-extrabold` / `font-black` class.
- The batik pattern and the logo are SVG (`react-native-svg`): `BatikHeader.tsx`, `Logo.tsx`.
- Check text contrast (WCAG AA, 4.5:1) after changing a colour: `node scripts/check-contrast.js`.

Malaysia defaults: RM, kg, cm, +60 phone numbers, emergency number 999. The app's text is English; the only non-English
word is the name DocDekat (sample clinics keep their Malay names, e.g. "Klinik Molek Sample", because they are data).

## Sharing the app (Android APK)

The app is built in the cloud with **EAS Build** (free Expo account). One-time setup, then one command per build:

```bash
npx eas-cli login                                   # your Expo account
npx eas-cli init                                    # links this folder to an Expo project (writes a project id into app.json)
npx eas-cli env:push preview --path .env            # sends your two EXPO_PUBLIC_ values to the cloud build (pick "plaintext" if asked)
npx eas-cli build --platform android --profile preview
```

(Use `npx eas-cli`, not `npx eas`: the package is called `eas-cli`.) The first build asks whether to generate an
Android keystore: answer **yes** and let Expo keep it; it is what signs every future build, so do not lose that Expo
account. The build takes roughly 10 to 30 minutes and ends with a download link and QR code for the `.apk`.

**Installing the APK (for testers).** Send the link or the downloaded `.apk` file on WhatsApp.
1. Open the file on the Android phone. If asked, allow your browser or WhatsApp to **install unknown apps**
   (Settings > Apps > special access). This is normal for an app that is not from the Play Store.
2. Google **Play Protect** may say "App not scanned" or "Blocked by Play Protect". This is because the app is new
   and not published, not because it is harmful. Tap **More details** > **Install anyway** (or **Scan app**, then install).
3. Open DocDekat and sign up. Everything in it is **sample data**; it is not a real medical service.

The build is only for people you send it to; it is not on the Play Store. The app id is `com.docdekat.app` for both
Android and iOS (iPhone builds need a paid Apple Developer account; until then iPhone users can use the web version
or Expo Go).

## Updating installed apps (EAS Update)

After one new APK build (the build that adds `expo-updates`), app changes in **JavaScript, screens, styling, text,
images and logic** can reach installed apps without a new APK. Publish to the same **channel** the APK was built with:

```bash
npx eas-cli update --channel preview --message "what changed" --environment preview
```

Installed apps check for an update when they open, download it in the background, and use it the **next time the
app is opened** (open, close, open again). Database changes (migrations) are separate and apply to everyone at once
with `npx supabase db push --remote`; push the migration **before** publishing an update that needs it.

**Still needs a new APK build** (and a bump of `"version"` in `app.json`, which is the runtime version: an update only
reaches builds with the same version, so old APKs are never sent code they cannot run):
- adding or upgrading a native library (any `npx expo install <package>` that has native code, an Expo SDK upgrade)
- changing `app.json` native settings: permissions, plugins, package id, icon, splash, notification channels/icons,
  `google-services.json`
- a new Android keystore or Firebase credential

Rule of thumb: if it is only files under `src/`, an update is enough. If you touched `app.json` plugins/permissions or
installed a native package, build a new APK.

## Web version (for iPhones): Cloudflare Pages

The same app runs in a browser, so iPhone users can try it in Safari and use **Share > Add to Home Screen**.

```bash
npm run build:web        # expo export --platform web, then adds the home-screen tags; output goes to dist/
```

`public/` holds the home-screen icons, `manifest.json`, `_redirects` (so every address opens the app) and `_headers`
(basic security headers). `dist/` is git-ignored. The two `EXPO_PUBLIC_` values are read from `.env` when you build.

Deploy (once): create a free Cloudflare account, then

```bash
npx wrangler login
npx wrangler pages deploy dist --project-name docdekat
```

(the first time it asks to create the project: answer yes, production branch `main`). Each later change is
`npm run build:web` then the same deploy command. If sign-up asks you to confirm an email, add the Pages address under
Supabase > Authentication > URL Configuration (Site URL and Redirect URLs).

**What works differently on the web**

| Feature | On the web |
|---|---|
| Push notifications | Not available (the Profile switch is disabled and says why). Use the Android app. |
| Take a photo (lab results) | Hidden. "Choose a photo" and "Upload a PDF" open the file chooser instead. |
| Location | The browser asks permission (needs HTTPS, which Pages provides); "type your area" works too. |
| Place names / postcodes | Looked up with OpenStreetMap Nominatim (a free third-party service) because browsers have no geocoder. Only the typed area or the coordinates being named are sent. |
| Opening MC / prescription PDFs and labs | Opens in a new tab. |
| Directions | Opens Google Maps or Waze in the browser. |
| Video calls | Not built yet on any platform. |

**Showing the app to iPhone users live with Expo Go** (no web, no build): on your computer run
`npx expo start --tunnel`, then on the iPhone install **Expo Go** from the App Store and scan the QR code with the
**Camera app**. Your computer must stay on and online during the demo. Push notifications do not work in Expo Go.

## Push notifications

Pings go out for: a **new consult request** (to the doctor, plus a second nudge when about 2 minutes are left),
a **doctor accepting**, a **new chat message** (at most one per consult every 2 minutes), a **document** issued
(MC, prescription, summary) and a **follow-up** suggested (to the patient). **No medical detail is ever in a
notification** ("New message from your doctor", never the message): lock screens are visible to anyone. The texts are
fixed sentences in the database (`push_text`), and a test checks that no symptom, chat text or name leaves the database.
Doctors' consult requests use a loud Android channel ("Consult requests": sound and pop-up). Profile has an on/off switch.

How it works: the phone registers an Expo push token (`register_push_token`); database triggers call the
`send-push` Edge Function through `pg_net`; that function sends to Expo, which delivers through Google (FCM) on
Android and Apple (APNs) on iPhone. The database tells the function only **who**, **what kind of event** and **which
consult**; the function looks the fixed words up itself, so even someone who got hold of the shared secret cannot make it
send custom text (unit test: `node --test supabase/functions/send-push/message.test.ts`). The function URL and a shared secret live in **Supabase Vault**, never in Git.

**Status: built and tested by SQL and unit tests, but not yet confirmed on a real phone.** The Firebase set-up, a new
APK and a two-phone check are still to do (see below); until then treat push as unproven.

Push works only in the **installed app** on a real phone: not in Expo Go, not on an emulator, not in the web version
(the switch is shown disabled with a reason). Delivery can be late on phones with aggressive battery saving, so the
in-app request list stays the source of truth. iPhone push needs a paid Apple Developer account (not set up yet).

## Doctor tiers (quality, not volume)

A doctor's tier is **Bronze, Silver or Gold**, or **"New"** until they have enough history. It is
calculated in the database (`recalculate_doctor_tier`) from three signals only:

| Signal | Weight | How it is measured |
|---|---|---|
| Patient feedback | 40% | Average of the last 30 ratings, **smoothed** toward a neutral 4.0 (as if 5 neutral ratings were already there), so one rating cannot swing a tier |
| Reply time | 35% | Median minutes to accept, last 30 requests. A request nobody answered counts as the 5-minute maximum. A "Pass" counts as neither good nor bad |
| Follow-up completion | 25% | Completed / (completed + dropped by the doctor or the system). Cancelled by the patient is not held against the doctor. Needs 3 finished follow-ups, otherwise neutral |

**The number of patients never raises a score.** It is only a gate: no tier before **10 real consults and
5 ratings** (shown as "New"; new doctors sort between Silver and Bronze so an early rating cannot push
them to the bottom). Only the most recent 30 samples count. A very small smoothing effect means a doctor
with a few more ratings is trusted slightly more; the tests show this stays under 5 points.

Guardrails: tiers move **one step at a time**, at most **once per 24 hours**, and a doctor only drops a
tier after falling **5 points below** the line. Silver starts at a score of 60 and Gold at 80.

Patients see the real average and the count (for example "4.6 · 12 ratings"), but an average is only
shown from 3 ratings. A doctor sees patients' comments only once there are **at least 3 visible ones**,
with no names and only loose dates ("this month", "last month", "earlier"). An admin can **hide** an
abusive comment (it is never deleted, and the rating still counts).

All the numbers live in one row of the `tier_config` table (change them with SQL; nothing in the app
can read or edit it). Every change of tier is written to `tier_history` with the numbers behind it.
Sample doctors are never recalculated.

### Admin: hide or restore a comment
Find the comment, then hide it (run in a terminal; nothing is deleted):

```bash
npx supabase db query --remote --read-only "select id, rating, left(comment, 60) as comment, hidden, created_at::date from public.feedback where comment is not null order by created_at desc limit 20;"
npx supabase db query --remote "select public.hide_feedback_comment('<feedback-id>', 'reason');"
npx supabase db query --remote "select public.unhide_feedback_comment('<feedback-id>');"
```

### Trying the tiers on a phone
With the real minimums, a test doctor needs 10 consults and 5 ratings. To see tiers move sooner,
lower the minimums, then restore them:

```bash
npx supabase db query --remote "update public.tier_config set min_consults = 1, min_ratings = 1, cooldown_hours = 0; select public.recalculate_all_tiers();"
npx supabase db query --remote "update public.tier_config set min_consults = 10, min_ratings = 5, cooldown_hours = 24; select public.recalculate_all_tiers();"
```

## Known limits

- **Fake reviews.** A rating needs a completed consult with a doctor who actually replied, one rating per
  consult, and the patient cannot be the doctor. But accounts are free: someone could create fake patient
  accounts, "consult" a friendly doctor and rate them. Real protection needs verified patient identity
  (for example a verified Malaysian phone number or IC check), a limit on ratings per patient per doctor,
  and abuse detection. None of that exists in this prototype, and it is one reason the tier uses three
  signals, needs 5 ratings, and smooths ratings.
- **Dev-only web warning.** In development, refreshing the browser while on the doctor's Clinic or Profile tab
  logs `ROUTE_NAMES_CHANGED` in the console (the browser rebuilds the tab list from the URL in a different
  order). It is a development warning only: nothing breaks, and so far it has only been seen in the browser, not
  on the phone. Known, accepted, not being worked on.
- Sample doctors have a seeded rating and rating count but no real feedback behind them.

## Consult history and "remove from my list"

Patients and doctors each have a **Past consults** list (patients: Home or Visits; doctors and patients: Profile),
newest first. Opening one is read-only: the chat is closed, and the plan, records, follow-up and (for a patient)
the rating card are shown as they were. A doctor can search by the patient's first name. Doctors never see the
patient's health summary once a consult has ended (it stays limited to accepted/active consults).

**Remove from my list** hides a consult for **you only**, with a "Show hidden" option to restore it. Nothing is
deleted: the consult, messages, records, MCs, prescriptions, follow-ups and ratings stay as they are, and the other
person still sees the consult. Only ended consults can be hidden.

**Real deletion is not in the app.** These are medical records, so a real deletion request (for example under
PDPA) will be handled later as an **admin process**, not by the patient or doctor.

## Licence

Not decided yet. Until one is chosen, all rights are reserved. The fonts in `supabase/fonts/` are under the
SIL Open Font License (see the README there).
