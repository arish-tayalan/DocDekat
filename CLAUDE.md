# DocDekat — project brief for Claude Code

## What we're building
DocDekat is a "Grab for doctors" app for Malaysia (starting in Johor Bahru).
A patient describes their symptoms, sees **nearby online doctors**, and consults by
**chat, video, or a clinic visit**. Doctors have a **tier (Bronze / Silver / Gold)**
based on how well they serve patients.

This is a **prototype** to show family and possible partners, and a portfolio project.
It uses sample data only. No real patients or real medical decisions.

Owner: Arish (solo developer, knows JavaScript/Laravel, new to Expo and Supabase).
**Explain new concepts briefly as you go, work in small steps, and tell him what to
run or click when something must be done outside the code (e.g. Supabase dashboard).**

## Tech stack
- **App:** React Native + Expo (latest SDK), TypeScript, Expo Router
- **Styling:** NativeWind (Tailwind for React Native)
- **Data:** @supabase/supabase-js v2, TanStack Query; Zustand for small app state
- **Session storage:** @react-native-async-storage/async-storage
- **Location:** expo-location (+ react-native-maps for the clinic pin, later)
- **Notifications:** expo-notifications (later)
- **Backend:** Supabase (Postgres + PostGIS, Auth, Realtime, Storage, Edge Functions), region Singapore
- **Database changes:** SQL migration files in `supabase/migrations/` (Supabase CLI via `npx supabase`).
  Never change the schema only by clicking in the dashboard; keep it in migrations.
- **Testing on phone:** Expo Go (`npx expo start`, scan QR code)
- **Later:** video (Agora or Daily), payments in RM (Billplz/Stripe), admin web panel
  (Laravel or Next.js on Railway), Sentry

Developer machine: Windows, Node 24, Git 2.56, VS Code.

## Environment variables
In `.env` (never commit it; add to `.gitignore`):
```
EXPO_PUBLIC_SUPABASE_URL=...
EXPO_PUBLIC_SUPABASE_KEY=...   # publishable / anon key only
```
**Never** put the Supabase secret / service_role key in the app or in Git.

## Design
Mockups are on the "Online Clinic App Mockups" canvas. Match their look:
- Background `#F4F7F6`, cards `#FFFFFF`, text `#10201C`, muted text `#4B5B57`
- Primary teal `#0F766E` (pressed `#0B5A54`), light teal `#E3F1EF`, borders `#CBD5D2`
- Tier badges: Gold `#FBEFD9` / `#8A4A0B`, Silver `#E7EBEF` / `#3F4A55`, Bronze `#F5E3D8` / `#7A3B1D`
- Fonts: Space Grotesk for headings, Inter for body
- Rounded cards (14–20px radius), touch targets at least 44px, no emoji icons
- Malaysia defaults: RM, kg, cm, +60 phone numbers, emergency number **999**

## Screens
**Patient**
1. Home: greeting, location, "Not feeling well? Talk to a doctor nearby" card,
   common concerns (fever & flu, skin, medicine refill, MC), nearby doctor preview,
   999 emergency note, bottom tabs (Home, Visits, Records, Profile)
2. Describe symptoms: text box, how long (today / 1–2 days / about a week / longer),
   consult mode (chat / video / clinic visit), emergency warning, "Find doctors near me"
3. Nearby doctors: list with distance, reply time, rating, tier badge;
   sort by nearest / fastest reply / top tier; "Start consult"
4. Consultation chat: real-time chat, doctor's plan card (diagnosis summary, MC,
   prescription, book follow-up)
6. Health profile: name, age, sex, blood type, height/weight, allergies,
   conditions & medicines, emergency contact, "share with my doctor" switch
7. My visits: upcoming / past tabs, join video, directions, reschedule, book again
8. Records: MCs, prescriptions, consult summaries, lab uploads; filters; download

**Doctor**
5. Doctor dashboard: online/offline toggle, tier progress card (avg reply, follow-ups
   done, feedback), incoming requests with Accept / Pass

**Auth:** sign up / log in, choose role (patient or doctor). Doctors also enter MMC
number, specialty, clinic name and pin the clinic location.

## Database (Postgres, all tables with Row Level Security ON)
- `profiles` — id (= auth.users.id), role ('patient' | 'doctor' | 'admin'), full_name, phone, created_at
- `patient_health` — patient_id (pk → profiles), date_of_birth, sex, blood_type, height_cm,
  weight_kg, allergies text[], conditions text, emergency_name, emergency_relation,
  emergency_phone, share_with_doctor boolean default true
- `doctors` — id (pk → profiles), mmc_number, verified boolean default false, specialty,
  clinic_name, clinic_address, location geography(Point, 4326), is_online boolean,
  tier text default 'Bronze', avg_reply_minutes, followup_rate, rating
  (GiST index on `location`)
- `consults` — id, patient_id, doctor_id, status ('requested' | 'accepted' | 'active' |
  'completed' | 'cancelled' | 'declined'), mode ('chat' | 'video' | 'clinic'),
  symptoms, duration, requested_at, accepted_at, completed_at
- `messages` — id, consult_id, sender_id, body, created_at (Realtime enabled)
- `records` — id, patient_id, doctor_id, consult_id, type ('mc' | 'prescription' |
  'note' | 'lab'), title, details jsonb, file_path (Storage), created_at
- `visits` — id, patient_id, doctor_id, consult_id, mode, scheduled_at, reason, status
- `feedback` — id, consult_id (unique), patient_id, doctor_id, rating 1–5, comment, created_at

**Access rules (RLS)**
- Patients read/write only their own profile, health, consults, messages, records, visits, feedback.
- Doctors read/write their own doctor row; read consults and messages where they are the doctor.
- A doctor can read a patient's `patient_health` only during an accepted/active consult
  with that patient **and** if `share_with_doctor` is true.
- Anyone logged in can read the public doctor fields (name, specialty, clinic, tier, rating, online).
- Doctors cannot change their own `tier`, `verified` or `rating` (only database functions/admin).

## Nearby doctor search
- Doctor clinic location stored as `geography(Point, 4326)`; note PostGIS order is
  **longitude, latitude**: `st_makepoint(lng, lat)`.
- SQL function `nearby_doctors(lat, lng, radius_km)` returns online, verified doctors within
  the radius with `distance_km`, nearest first, limit 30 (uses `st_dwithin` + `st_distance`).
- App: ask permission with expo-location, get coords, call `supabase.rpc('nearby_doctors')`.
  Widen radius 10 → 20 → 50 km if empty; then offer online-only doctors anywhere.
- If location permission is denied, let the patient type an area/postcode and use
  `Location.geocodeAsync`.
- Never show a doctor's home location or the patient's exact location to doctors.

## Doctor tier rules
Tier rewards quality, **not** number of patients:
- average reply time to consult requests
- follow-up completion rate
- patient feedback (only from completed consults, one per consult)
Recalculate in a database function (or Edge Function) after each completed consult/feedback.
Start with simple thresholds as constants that are easy to change; show "X% of the way
to next tier" on the doctor dashboard.

## Build order (do one step at a time, test on phone, then commit)
1. Create Expo app (TypeScript, Expo Router), NativeWind, Supabase client, `.env`, Git repo
2. Auth: sign up / log in, role choice, `profiles` table + RLS
3. Health profile screen + `patient_health`
4. Doctor onboarding (MMC, specialty, clinic, location) + seed 5–10 fake doctors around JB
5. Nearby doctors search (PostGIS function) + list with sorting
6. Symptoms → consult request → doctor accepts → real-time chat
7. Doctor's plan: MC, prescription, summary saved to `records`
8. Visits and Records screens
9. Feedback + tier calculation + doctor dashboard stats
10. Push notifications, then EAS build (APK) to share

## Working rules
- TypeScript strict; small reusable components in `components/`, screens in `app/`,
  Supabase queries in `lib/`.
- Every new table gets RLS policies **and explicit GRANTs** (e.g. `grant select on public.x to authenticated`) in the same migration; this project does not auto-expose new tables to the API.
- Use sample/fake data only. Label it as sample in the UI where it could be mistaken as real.
- Keep the 999 emergency notice on symptom and home screens.
- Commit after each working step with a clear message. Don't commit `.env`.
- Phase 2 (don't build yet unless asked): vitals tracking, medication reminders,
  pharmacy delivery, company panel/insurance, payments, BM language, admin panel.
