-- Step 9: patient feedback, the doctor TIER system, and the numbers the doctor dashboard shows.
--
-- THE TIER REWARDS QUALITY, NOT VOLUME. It is computed from three signals only:
--   * feedback  (average rating of the last 30 ratings, SMOOTHED toward a neutral 4.0)
--   * reply time (median minutes to accept, last 30 requests; an unanswered request counts as the max)
--   * follow-up completion (completed / (completed + dropped by the doctor or the system))
-- The number of patients is only a GATE (a minimum number of real consults and ratings before any
-- tier is given). It never raises a score; only the most recent 30 samples are used.
--
-- GUARDRAILS: minimum 10 consults + 5 ratings before a tier ("New" until then); tiers move one step
-- at a time, at most once per 24 hours; demotion needs the score to fall 5 points below the line.
-- All numbers live in the tier_config table (one row) so they are easy to change.

-- =============================================================================================
-- 1. consults.responded_at: when the doctor accepted (or passed). Used for reply time.
-- =============================================================================================
alter table public.consults add column responded_at timestamptz;
update public.consults set responded_at = accepted_at where accepted_at is not null;

create or replace function public.accept_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  c   public.consults;
begin
  select * into c from public.consults where id = p_id and doctor_id = uid for update;
  if not found then raise exception 'Consult not found.'; end if;
  if c.status <> 'requested' then raise exception 'This request is no longer open.'; end if;
  if c.expires_at <= now() then raise exception 'This request has expired.'; end if;
  if not exists (select 1 from public.doctors d where d.id = uid and d.verified and d.is_online) then
    raise exception 'Go online before accepting requests.';
  end if;
  update public.consults
    set status = 'accepted', accepted_at = now(), responded_at = now()
    where id = p_id;
end;
$$;

create or replace function public.decline_consult(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c public.consults;
begin
  select * into c from public.consults where id = p_id and doctor_id = auth.uid() for update;
  if not found then raise exception 'Consult not found.'; end if;
  if c.status <> 'requested' then raise exception 'This request is no longer open.'; end if;
  update public.consults set status = 'declined', responded_at = now() where id = p_id;
end;
$$;

-- =============================================================================================
-- 2. New protected columns on doctors
-- =============================================================================================
alter table public.doctors
  add column rating_count     int  not null default 0,     -- how many ratings the REAL average covers
  add column tier_provisional boolean not null default true, -- true = "New" (not enough consults/ratings yet)
  add column tier_score       numeric(5, 1);               -- 0-100, shown to the doctor only

-- The guard trigger (app users cannot change protected fields) now covers the new columns too.
create or replace function public.guard_doctor_columns()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then
      if new.verified or new.tier <> 'Bronze' or new.rating is not null
         or new.avg_reply_minutes is not null or new.followup_rate is not null or new.is_sample
         or new.rating_count <> 0 or new.tier_provisional is not true or new.tier_score is not null then
        raise exception 'Protected doctor fields cannot be set from the app';
      end if;
    elsif (new.verified, new.tier, new.rating, new.avg_reply_minutes, new.followup_rate, new.is_sample,
           new.rating_count, new.tier_provisional, new.tier_score)
          is distinct from
          (old.verified, old.tier, old.rating, old.avg_reply_minutes, old.followup_rate, old.is_sample,
           old.rating_count, old.tier_provisional, old.tier_score) then
      raise exception 'Protected doctor fields cannot be changed from the app';
    end if;

    if new.is_online and not new.verified then
      raise exception 'Only verified doctors can go online';
    end if;
  end if;
  return new;
end;
$$;

-- Sample doctors have seeded ratings but no real feedback rows: give them a believable rating count
-- and mark them as established, so they do not show up as "New". (Re-running the seed keeps this.)
update public.doctors
   set rating_count = case tier when 'Gold' then 40 when 'Silver' then 22 else 9 end,
       tier_provisional = false
 where is_sample;

-- Public views gain the new fields at the END (a replaced view cannot get columns in the middle).
create or replace view public.doctor_directory as
select
  d.id,
  p.full_name,
  d.specialty,
  d.clinic_name,
  d.clinic_address,
  extensions.st_y(d.location::extensions.geometry) as clinic_lat,
  extensions.st_x(d.location::extensions.geometry) as clinic_lng,
  d.tier,
  d.rating,
  d.avg_reply_minutes,
  d.is_online,
  d.is_sample,
  d.rating_count,
  d.tier_provisional
from public.doctors d
join public.profiles p on p.id = d.id
where d.verified;

create or replace view public.doctor_self
with (security_invoker = true) as
select
  d.id,
  d.mmc_number,
  d.verified,
  d.specialty,
  d.clinic_name,
  d.clinic_address,
  extensions.st_y(d.location::extensions.geometry) as clinic_lat,
  extensions.st_x(d.location::extensions.geometry) as clinic_lng,
  d.is_online,
  d.tier,
  d.rating,
  d.avg_reply_minutes,
  d.followup_rate,
  d.rating_count,
  d.tier_provisional,
  d.tier_score
from public.doctors d;

-- nearby_doctors returns the new public fields too (a function's return type cannot be altered).
drop function public.nearby_doctors(double precision, double precision, double precision);

create function public.nearby_doctors(lat double precision, lng double precision, radius_km double precision)
returns table (
  id                uuid,
  full_name         text,
  specialty         text,
  clinic_name       text,
  clinic_address    text,
  clinic_lat        double precision,
  clinic_lng        double precision,
  tier              text,
  rating            numeric,
  avg_reply_minutes numeric,
  is_online         boolean,
  is_sample         boolean,
  distance_km       numeric,
  rating_count      int,
  tier_provisional  boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  here extensions.geography;
begin
  if lat is null or lng is null or radius_km is null
     or lat not between -90 and 90 or lng not between -180 and 180
     or radius_km <= 0 or radius_km > 100 then
    raise exception 'Invalid search: lat/lng out of range or radius not between 0 and 100 km';
  end if;

  here := extensions.st_setsrid(extensions.st_makepoint(lng, lat), 4326)::extensions.geography;

  return query
  select
    d.id, p.full_name, d.specialty, d.clinic_name, d.clinic_address,
    extensions.st_y(d.location::extensions.geometry),
    extensions.st_x(d.location::extensions.geometry),
    d.tier, d.rating, d.avg_reply_minutes, d.is_online, d.is_sample,
    round((extensions.st_distance(d.location, here) / 1000)::numeric, 1),
    d.rating_count, d.tier_provisional
  from public.doctors d
  join public.profiles p on p.id = d.id
  where d.verified
    and d.is_online
    and d.location is not null
    and extensions.st_dwithin(d.location, here, radius_km * 1000)
  order by extensions.st_distance(d.location, here)
  limit 30;
end;
$$;

revoke all on function public.nearby_doctors(double precision, double precision, double precision) from public, anon;
grant execute on function public.nearby_doctors(double precision, double precision, double precision) to authenticated;

-- =============================================================================================
-- 3. Tier settings (one row). Nobody using the app can read or change it.
-- =============================================================================================
create table public.tier_config (
  id                boolean primary key default true check (id),   -- exactly one row
  min_consults      int     not null default 10 check (min_consults >= 0),   -- real consults before a tier
  min_ratings       int     not null default 5  check (min_ratings >= 0),    -- ratings before a tier
  silver_at         numeric not null default 60,
  gold_at           numeric not null default 80,
  demote_buffer     numeric not null default 5  check (demote_buffer >= 0),  -- fall this far below the line to drop
  weight_feedback   int     not null default 40,
  weight_reply      int     not null default 35,
  weight_followup   int     not null default 25,
  prior_rating      numeric not null default 4.0 check (prior_rating between 1 and 5),  -- smoothing target
  prior_weight      numeric not null default 5   check (prior_weight >= 0),             -- = this many neutral ratings
  sample_size       int     not null default 30 check (sample_size >= 1),               -- most recent N samples count
  min_followups     int     not null default 3  check (min_followups >= 1),
  reply_cap_minutes numeric not null default 5  check (reply_cap_minutes > 0),          -- unanswered = this many minutes
  cooldown_hours    int     not null default 24 check (cooldown_hours >= 0),            -- min time between tier changes
  check (silver_at < gold_at),
  check (weight_feedback + weight_reply + weight_followup = 100)
);
insert into public.tier_config default values;
alter table public.tier_config enable row level security;   -- no policies, no grants: database admins only

-- Every tier change (or New -> real tier) is written down with the numbers behind it.
create table public.tier_history (
  id               uuid primary key default gen_random_uuid(),
  doctor_id        uuid not null references public.doctors (id) on delete cascade,
  old_tier         text,
  new_tier         text not null,
  old_provisional  boolean,
  new_provisional  boolean not null,
  score            numeric(5, 1),
  inputs           jsonb not null,
  created_at       timestamptz not null default now()
);
create index tier_history_doctor_idx on public.tier_history (doctor_id, created_at desc);
alter table public.tier_history enable row level security;  -- no policies, no grants

-- =============================================================================================
-- 4. Feedback (one per completed consult, immutable) + admin-hidden comments
-- =============================================================================================
create table public.feedback (
  id            uuid primary key default gen_random_uuid(),
  consult_id    uuid not null unique references public.consults (id) on delete cascade,  -- one per consult
  patient_id    uuid not null references public.profiles (id) on delete cascade,
  doctor_id     uuid not null references public.doctors (id) on delete cascade,
  rating        int  not null check (rating between 1 and 5),
  comment       text check (char_length(comment) between 1 and 500),
  hidden        boolean not null default false,       -- an admin hid the comment (the rating still counts)
  hidden_at     timestamptz,
  hidden_by     uuid references public.profiles (id) on delete set null,
  hidden_reason text check (char_length(hidden_reason) <= 200),
  created_at    timestamptz not null default now(),
  check (patient_id <> doctor_id)
);
create index feedback_doctor_idx on public.feedback (doctor_id, created_at desc);

alter table public.feedback enable row level security;

-- A patient sees their own rating. Doctors read feedback only through the views/functions below.
create policy "feedback: patient reads own"
  on public.feedback for select
  to authenticated
  using (patient_id = auth.uid());

grant select on public.feedback to authenticated;   -- read only; ratings come from submit_feedback()

-- Immutable: the app cannot edit or delete; everyone else may only change the "hidden" fields.
create function public.guard_feedback()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if current_user in ('authenticated', 'anon') then raise exception 'Feedback cannot be deleted'; end if;
    return old;
  end if;
  if current_user in ('authenticated', 'anon') then raise exception 'Feedback is immutable'; end if;
  if (to_jsonb(new) - 'hidden' - 'hidden_at' - 'hidden_by' - 'hidden_reason')
     is distinct from (to_jsonb(old) - 'hidden' - 'hidden_at' - 'hidden_by' - 'hidden_reason') then
    raise exception 'Feedback is immutable: only the hidden flag can change';
  end if;
  return new;
end;
$$;

create trigger feedback_guard
  before update or delete on public.feedback
  for each row execute function public.guard_feedback();

-- The patient rates a consult: completed, the doctor actually took part, within 14 days, once.
create function public.submit_feedback(p_consult_id uuid, p_rating int, p_comment text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid    uuid := auth.uid();
  c      public.consults;
  new_id uuid;
begin
  if uid is null then raise exception 'Please log in.'; end if;
  select * into c from public.consults where id = p_consult_id and patient_id = uid;
  if not found then raise exception 'Consult not found.'; end if;
  if c.status <> 'completed' then raise exception 'You can rate a consult once it has ended.'; end if;
  if c.completed_at is null or c.completed_at < now() - interval '14 days' then
    raise exception 'The 14 days for rating this consult are over.';
  end if;
  if not exists (select 1 from public.messages m where m.consult_id = c.id and m.sender_id = c.doctor_id) then
    raise exception 'This consult cannot be rated because the doctor did not take part.';
  end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Please choose 1 to 5 stars.'; end if;
  p_comment := nullif(btrim(coalesce(p_comment, '')), '');
  if p_comment is not null and char_length(p_comment) > 500 then raise exception 'The comment is too long (500 characters at most).'; end if;

  begin
    insert into public.feedback (consult_id, patient_id, doctor_id, rating, comment)
    values (c.id, uid, c.doctor_id, p_rating, p_comment)
    returning id into new_id;
  exception when unique_violation then
    raise exception 'You have already rated this consult.';
  end;
  return new_id;
end;
$$;

-- Consults the patient could still rate (for the reminder on Home).
create function public.consults_awaiting_feedback()
returns table (consult_id uuid, doctor_name text, doctor_clinic text, completed_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select c.id, p.full_name, d.clinic_name, c.completed_at
  from public.consults c
  join public.profiles p on p.id = c.doctor_id
  join public.doctors d on d.id = c.doctor_id
  where c.patient_id = auth.uid()
    and c.status = 'completed'
    and c.completed_at > now() - interval '14 days'
    and exists (select 1 from public.messages m where m.consult_id = c.id and m.sender_id = c.doctor_id)
    and not exists (select 1 from public.feedback f where f.consult_id = c.id)
  order by c.completed_at desc;
$$;

-- An admin hides an abusive comment (the comment disappears for the doctor; the rating still counts;
-- nothing is deleted). Allowed for a profile with role 'admin', or for database admins (SQL/dashboard).
create function public.hide_feedback_comment(p_id uuid, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid     uuid := auth.uid();
  allowed boolean;
begin
  allowed := case
    when uid is not null then exists (select 1 from public.profiles where id = uid and role = 'admin')
    else coalesce(current_setting('role', true), 'none') not in ('authenticated', 'anon')
  end;
  if not allowed then raise exception 'Only an admin can hide comments.'; end if;
  update public.feedback
     set hidden = true, hidden_at = now(), hidden_by = uid, hidden_reason = left(btrim(coalesce(p_reason, '')), 200)
   where id = p_id and comment is not null;
  if not found then raise exception 'Comment not found.'; end if;
end;
$$;

create function public.unhide_feedback_comment(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid     uuid := auth.uid();
  allowed boolean;
begin
  allowed := case
    when uid is not null then exists (select 1 from public.profiles where id = uid and role = 'admin')
    else coalesce(current_setting('role', true), 'none') not in ('authenticated', 'anon')
  end;
  if not allowed then raise exception 'Only an admin can unhide comments.'; end if;
  update public.feedback set hidden = false, hidden_at = null, hidden_by = null, hidden_reason = null where id = p_id;
  if not found then raise exception 'Comment not found.'; end if;
end;
$$;

-- What a doctor may read of their own comments: NO names, NO consult, NO exact time, hidden comments
-- left out, shown in an order unrelated to time, and only once the doctor has at least 3 visible
-- comments (so one patient cannot be picked out).
create view public.my_feedback_comments as
select
  f.rating,
  f.comment,
  case
    when date_trunc('month', f.created_at at time zone 'Asia/Kuala_Lumpur')
       = date_trunc('month', now() at time zone 'Asia/Kuala_Lumpur') then 'this month'
    when date_trunc('month', f.created_at at time zone 'Asia/Kuala_Lumpur')
       = date_trunc('month', now() at time zone 'Asia/Kuala_Lumpur') - interval '1 month' then 'last month'
    else 'earlier'
  end as when_label
from public.feedback f
where f.doctor_id = auth.uid()
  and f.comment is not null
  and not f.hidden
  and (select count(*) from public.feedback f2
        where f2.doctor_id = f.doctor_id and f2.comment is not null and not f2.hidden) >= 3
order by md5(f.id::text);

grant select on public.my_feedback_comments to authenticated;

-- =============================================================================================
-- 5. The tier calculation
-- =============================================================================================

-- All the numbers behind a doctor's tier, in one place (used by the calculation and the dashboard).
create function public.compute_tier_inputs(p_doctor uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  cfg        public.tier_config;
  n_consults int;
  n_ratings  int;
  rating_avg numeric;
  k          int;
  s          numeric;
  smoothed   numeric;
  fscore     numeric;
  rn         int;
  med        double precision;
  rscore     numeric;
  fgood      int;
  fbad       int;
  frate      numeric;
  uscore     numeric;
  total      numeric;
begin
  select * into cfg from public.tier_config;

  -- Real consults: completed AND the doctor took part (the same rule as rating a consult).
  select count(*) into n_consults
  from public.consults c
  where c.doctor_id = p_doctor and c.status = 'completed'
    and exists (select 1 from public.messages m where m.consult_id = c.id and m.sender_id = p_doctor);

  -- Feedback: real average over ALL ratings (shown to patients) ...
  select count(*), avg(rating) into n_ratings, rating_avg from public.feedback where doctor_id = p_doctor;
  -- ... but the tier uses the most recent N ratings, smoothed toward the neutral prior.
  select count(*), coalesce(sum(rating), 0) into k, s
  from (select rating from public.feedback where doctor_id = p_doctor order by created_at desc, id limit cfg.sample_size) t;
  smoothed := (s + cfg.prior_rating * cfg.prior_weight) / (k + cfg.prior_weight);
  fscore := (smoothed - 1) / 4 * 100;

  -- Reply time: median minutes to accept over the last N requests. An unanswered (expired) request
  -- counts as the maximum. A pass counts as neither good nor bad (it is not in the sample).
  select count(*), percentile_cont(0.5) within group (order by m)
    into rn, med
  from (
    select (case when status = 'expired' then cfg.reply_cap_minutes
                 else least(cfg.reply_cap_minutes, extract(epoch from (accepted_at - requested_at)) / 60) end)::double precision as m
    from public.consults
    where doctor_id = p_doctor
      and ((accepted_at is not null and responded_at is not null) or status = 'expired')
    order by requested_at desc
    limit cfg.sample_size
  ) t;
  rscore := case when rn = 0 then 75 else greatest(0, 100 * (1 - med::numeric / cfg.reply_cap_minutes)) end;

  -- Follow-ups the doctor suggested that reached an end: completed = good; dropped by the doctor or
  -- by the system = bad; cancelled by the patient does not count against the doctor.
  select count(*) filter (where good), count(*) filter (where not good)
    into fgood, fbad
  from (
    select (status = 'completed') as good
    from public.visits
    where doctor_id = p_doctor
      and (status = 'completed' or (status = 'cancelled' and (cancelled_by is null or cancelled_by = p_doctor)))
    order by updated_at desc
    limit cfg.sample_size
  ) t;
  frate := case when fgood + fbad >= cfg.min_followups then fgood::numeric / (fgood + fbad) end;
  uscore := coalesce(frate * 100, 75);   -- too few finished follow-ups: neutral

  total := (cfg.weight_feedback * fscore + cfg.weight_reply * rscore + cfg.weight_followup * uscore) / 100;

  return jsonb_build_object(
    'consults', n_consults,
    'ratings', n_ratings,
    'rating_avg', round(rating_avg, 2),
    'feedback_samples', k,
    'smoothed_rating', round(smoothed, 2),
    'feedback_score', round(fscore, 1),
    'reply_samples', rn,
    'reply_median', case when rn > 0 then round(med::numeric, 2) end,
    'reply_score', round(rscore, 1),
    'followups_closed', fgood + fbad,
    'followup_rate', round(frate, 3),
    'followup_score', round(uscore, 1),
    'score', round(total, 1)
  );
end;
$$;

-- Recalculate one doctor. Sample doctors are never touched.
create function public.recalculate_doctor_tier(p_doctor uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  d           public.doctors;
  cfg         public.tier_config;
  inp         jsonb;
  score       numeric;
  prov        boolean;
  newtier     text;
  last_change timestamptz;
begin
  select * into d from public.doctors where id = p_doctor for update;
  if not found or d.is_sample then return; end if;
  select * into cfg from public.tier_config;

  inp := public.compute_tier_inputs(p_doctor);
  score := (inp ->> 'score')::numeric;
  prov := (inp ->> 'consults')::int < cfg.min_consults or (inp ->> 'ratings')::int < cfg.min_ratings;

  newtier := d.tier;
  if prov then
    newtier := 'Bronze';   -- no real tier until enough consults and ratings ("New")
  else
    select max(created_at) into last_change
    from public.tier_history where doctor_id = p_doctor and old_tier is distinct from new_tier;

    -- One step at a time, and not more often than the cooldown. Demotion needs a buffer below the line.
    if last_change is null or last_change <= now() - make_interval(hours => cfg.cooldown_hours) then
      newtier := case d.tier
        when 'Bronze' then case when score >= cfg.silver_at then 'Silver' else 'Bronze' end
        when 'Silver' then case when score >= cfg.gold_at then 'Gold'
                                when score < cfg.silver_at - cfg.demote_buffer then 'Bronze'
                                else 'Silver' end
        else case when score < cfg.gold_at - cfg.demote_buffer then 'Silver' else 'Gold' end
      end;
    end if;
  end if;

  update public.doctors set
    tier              = newtier,
    tier_provisional  = prov,
    tier_score        = round(score, 1),
    -- the REAL average, shown to patients only once there are at least 3 ratings
    rating            = case when (inp ->> 'ratings')::int >= 3 then round((inp ->> 'rating_avg')::numeric, 1) end,
    rating_count      = (inp ->> 'ratings')::int,
    avg_reply_minutes = round((inp ->> 'reply_median')::numeric, 1),
    followup_rate     = round((inp ->> 'followup_rate')::numeric, 3)
  where id = p_doctor;

  if newtier is distinct from d.tier or prov is distinct from d.tier_provisional then
    insert into public.tier_history (doctor_id, old_tier, new_tier, old_provisional, new_provisional, score, inputs)
    values (p_doctor, d.tier, newtier, d.tier_provisional, prov, round(score, 1), inp);
  end if;
end;
$$;

create function public.recalculate_all_tiers()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select id from public.doctors where not is_sample loop
    perform public.recalculate_doctor_tier(r.id);
  end loop;
end;
$$;

-- Not callable by app users at all.
revoke all on function public.compute_tier_inputs(uuid) from public, anon, authenticated;
revoke all on function public.recalculate_doctor_tier(uuid) from public, anon, authenticated;
revoke all on function public.recalculate_all_tiers() from public, anon, authenticated;

-- ---- triggers: recalculate when something that matters changes ------------------------------
create function public.trg_recalc_from_consult()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status is distinct from old.status and new.status in ('accepted', 'completed', 'expired') then
    perform public.recalculate_doctor_tier(new.doctor_id);
  end if;
  return null;
end;
$$;

create trigger consults_tier_recalc
  after update on public.consults
  for each row execute function public.trg_recalc_from_consult();

create function public.trg_recalc_from_feedback()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.recalculate_doctor_tier(new.doctor_id);
  return null;
end;
$$;

create trigger feedback_tier_recalc
  after insert on public.feedback
  for each row execute function public.trg_recalc_from_feedback();

create function public.trg_recalc_from_visit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status is distinct from old.status and new.status in ('completed', 'cancelled') then
    perform public.recalculate_doctor_tier(new.doctor_id);
  end if;
  return null;
end;
$$;

create trigger visits_tier_recalc
  after update on public.visits
  for each row execute function public.trg_recalc_from_visit();

revoke all on function public.trg_recalc_from_consult() from public, anon, authenticated;
revoke all on function public.trg_recalc_from_feedback() from public, anon, authenticated;
revoke all on function public.trg_recalc_from_visit() from public, anon, authenticated;

-- Nightly (03:00 Malaysia time = 19:00 UTC): recalculate everyone, so edits to tier_config apply.
select cron.schedule('recalculate-tiers', '0 19 * * *', $$select public.recalculate_all_tiers()$$);

-- ---- the doctor dashboard ----------------------------------------------------------------
-- Everything the dashboard needs in one call. Only a doctor can call it, and only for themselves.
create function public.my_tier_progress()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  uid      uuid := auth.uid();
  d        public.doctors;
  cfg      public.tier_config;
  inp      jsonb;
  score    numeric;
  progress numeric;
begin
  select * into d from public.doctors where id = uid;
  if not found then raise exception 'Doctors only.'; end if;
  select * into cfg from public.tier_config;
  inp := public.compute_tier_inputs(uid);
  score := (inp ->> 'score')::numeric;

  progress := case
    when d.tier_provisional then null
    when d.tier = 'Bronze' then least(100, greatest(0, score / cfg.silver_at * 100))
    when d.tier = 'Silver' then least(100, greatest(0, (score - cfg.silver_at) / (cfg.gold_at - cfg.silver_at) * 100))
    else 100
  end;

  return jsonb_build_object(
    'tier', d.tier,
    'provisional', d.tier_provisional,
    'score', round(score, 1),
    'next_tier', case d.tier when 'Bronze' then 'Silver' when 'Silver' then 'Gold' else null end,
    'progress_pct', round(progress),
    'inputs', inp,
    'config', jsonb_build_object(
      'min_consults', cfg.min_consults, 'min_ratings', cfg.min_ratings,
      'silver_at', cfg.silver_at, 'gold_at', cfg.gold_at, 'demote_buffer', cfg.demote_buffer,
      'weight_feedback', cfg.weight_feedback, 'weight_reply', cfg.weight_reply, 'weight_followup', cfg.weight_followup,
      'min_followups', cfg.min_followups, 'reply_cap_minutes', cfg.reply_cap_minutes)
  );
end;
$$;

-- ---- grants ------------------------------------------------------------------------------
revoke all on function public.submit_feedback(uuid, int, text) from public, anon;
revoke all on function public.consults_awaiting_feedback() from public, anon;
revoke all on function public.hide_feedback_comment(uuid, text) from public, anon;
revoke all on function public.unhide_feedback_comment(uuid) from public, anon;
revoke all on function public.my_tier_progress() from public, anon;

grant execute on function public.submit_feedback(uuid, int, text) to authenticated;
grant execute on function public.consults_awaiting_feedback() to authenticated;
grant execute on function public.hide_feedback_comment(uuid, text) to authenticated, service_role;   -- checks "admin" inside
grant execute on function public.unhide_feedback_comment(uuid) to authenticated, service_role;
grant execute on function public.my_tier_progress() to authenticated;

-- ---- first calculation for the real doctors that already exist -------------------------------
select public.recalculate_all_tiers();
