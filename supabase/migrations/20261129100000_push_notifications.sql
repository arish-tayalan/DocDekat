-- Step 10b: push notifications.
--
-- HOW IT WORKS
--   The phone registers its Expo push token (register_push_token). Database triggers decide WHEN to
--   notify (a new request, an accept, a message, a document, a follow-up). queue_push() then calls the
--   "send-push" Edge Function through pg_net, and that function hands the message to Expo's push
--   service. The app never sees anyone else's token, and the text of every notification comes from
--   push_text() below: fixed generic sentences. No symptoms, no chat text, no diagnosis, no names,
--   because lock screens are visible to anyone.
--
-- SECRETS (not in Git): the function URL and a shared secret live in Supabase Vault
--   (names 'push_url' and 'push_secret'); see the README. Without them nothing is sent and nothing breaks.

create extension if not exists pg_net;

-- ---- 1. Tokens, preferences, a tiny log ---------------------------------------------------------
create table public.push_tokens (
  token      text primary key check (token ~ '^(Expo|Exponent)PushToken\[.+\]$'),
  user_id    uuid not null references public.profiles (id) on delete cascade,
  platform   text not null check (platform in ('android', 'ios')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index push_tokens_user_idx on public.push_tokens (user_id);
alter table public.push_tokens enable row level security;   -- no policy and no grant: the app can never read tokens

create table public.push_prefs (
  user_id    uuid primary key references public.profiles (id) on delete cascade,
  enabled    boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.push_prefs enable row level security;
create policy "push_prefs: read own" on public.push_prefs for select to authenticated using (user_id = auth.uid());
grant select on public.push_prefs to authenticated;          -- changes go through set_push_enabled()

-- What was sent, when, to whom. NO message text. Used to throttle chat pings and to ping only once
-- about an expiring request.
create table public.push_log (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  consult_id uuid,
  kind       text not null,
  sent_at    timestamptz not null default now()
);
create index push_log_lookup_idx on public.push_log (user_id, kind, consult_id, sent_at desc);
alter table public.push_log enable row level security;       -- no policy and no grant

-- ---- 2. What the app may do --------------------------------------------------------------------
-- A phone that moves to another account (log out, log in as someone else) takes its token with it.
create function public.register_push_token(p_token text, p_platform text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Please log in.'; end if;
  if p_platform not in ('android', 'ios') then raise exception 'Unknown platform.'; end if;
  if p_token is null or p_token !~ '^(Expo|Exponent)PushToken\[.+\]$' then raise exception 'That is not a push token.'; end if;
  insert into public.push_tokens (token, user_id, platform) values (p_token, uid, p_platform)
  on conflict (token) do update set user_id = uid, platform = p_platform, updated_at = now();
end;
$$;

create function public.unregister_push_token(p_token text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Please log in.'; end if;
  delete from public.push_tokens where token = p_token and user_id = auth.uid();   -- only ever your own
end;
$$;

-- The on/off switch in Profile. Off also forgets every token of this user, so nothing can be sent.
create function public.set_push_enabled(p_enabled boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Please log in.'; end if;
  insert into public.push_prefs (user_id, enabled) values (uid, coalesce(p_enabled, true))
  on conflict (user_id) do update set enabled = coalesce(p_enabled, true), updated_at = now();
  if not coalesce(p_enabled, true) then
    delete from public.push_tokens where user_id = uid;
  end if;
end;
$$;

-- ---- 3. The words. Fixed, generic, no medical detail. -------------------------------------------
create function public.push_text(p_kind text)
returns table (title text, body text, channel text)
language sql
immutable
set search_path = ''
as $$
  select t.title, t.body, t.channel from (values
    ('request',          'New consult request',  'A patient is waiting for you. Tap to open.',        'requests'),
    ('request_expiring', 'Request expiring soon','A consult request is about to expire. Tap to open.','requests'),
    ('accepted',         'Doctor accepted',      'Your doctor accepted your request. Tap to chat.',   'default'),
    ('message_doctor',   'New message',          'New message from your doctor',                      'default'),
    ('message_patient',  'New message',          'New message from your patient',                     'default'),
    ('document',         'New document',         'Your doctor sent you a document',                   'default'),
    ('followup',         'Follow-up suggested',  'Your doctor suggested a follow-up',                 'default')
  ) as t(kind, title, body, channel)
  where t.kind = p_kind;
$$;

-- ---- 4. Sending ---------------------------------------------------------------------------------
-- Internal. Never fails the thing that triggered it (a message must be saved even if a push cannot be).
create function public.queue_push(p_user uuid, p_kind text, p_consult uuid, p_throttle interval default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  secret text;
  url    text;
  tx     record;
begin
  if coalesce((select enabled from public.push_prefs where user_id = p_user), true) = false then return; end if;
  if not exists (select 1 from public.push_tokens where user_id = p_user) then return; end if;
  if p_throttle is not null and exists (
       select 1 from public.push_log
       where user_id = p_user and kind = p_kind and consult_id is not distinct from p_consult
         and sent_at > now() - p_throttle) then
    return;
  end if;

  select decrypted_secret into secret from vault.decrypted_secrets where name = 'push_secret';
  select decrypted_secret into url    from vault.decrypted_secrets where name = 'push_url';
  if secret is null or url is null then return; end if;   -- not configured yet

  select * into tx from public.push_text(p_kind);
  if not found then return; end if;

  perform net.http_post(
    url     := url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', secret),
    body    := jsonb_build_object(
                 'user_id', p_user, 'title', tx.title, 'body', tx.body, 'channel', tx.channel,
                 'data', jsonb_build_object('kind', p_kind, 'consult_id', p_consult))
  );
  insert into public.push_log (user_id, consult_id, kind) values (p_user, p_consult, p_kind);
exception when others then
  raise warning 'push not sent: %', sqlerrm;
end;
$$;

-- ---- 5. When ------------------------------------------------------------------------------------
-- A new request -> the doctor.
create function public.push_on_consult_insert()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'requested' then perform public.queue_push(new.doctor_id, 'request', new.id); end if;
  return new;
end;
$$;
create trigger consults_push_insert after insert on public.consults
  for each row execute function public.push_on_consult_insert();

-- The doctor accepted -> the patient.
create function public.push_on_consult_update()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.status = 'requested' and new.status = 'accepted' then
    perform public.queue_push(new.patient_id, 'accepted', new.id);
  end if;
  return new;
end;
$$;
create trigger consults_push_update after update of status on public.consults
  for each row execute function public.push_on_consult_update();

-- A chat message -> the other person, at most once per 2 minutes per consult (no buzz on every line).
create function public.push_on_message()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  c public.consults;
begin
  select * into c from public.consults where id = new.consult_id;
  if not found then return new; end if;
  if new.sender_id = c.patient_id then
    perform public.queue_push(c.doctor_id, 'message_patient', c.id, interval '2 minutes');
  elsif new.sender_id = c.doctor_id then
    perform public.queue_push(c.patient_id, 'message_doctor', c.id, interval '2 minutes');
  end if;
  return new;
end;
$$;
create trigger messages_push after insert on public.messages
  for each row execute function public.push_on_message();

-- A document (MC, prescription, summary) issued -> the patient.
create function public.push_on_record()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.type <> 'lab' then perform public.queue_push(new.patient_id, 'document', new.consult_id); end if;
  return new;
end;
$$;
create trigger records_push after insert on public.records
  for each row execute function public.push_on_record();

-- A follow-up proposed (or proposed again after a change request) -> the patient.
create function public.push_on_visit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'proposed' and (tg_op = 'INSERT' or old.status is distinct from 'proposed') then
    perform public.queue_push(new.patient_id, 'followup', new.consult_id);
  end if;
  return new;
end;
$$;
create trigger visits_push after insert or update of status on public.visits
  for each row execute function public.push_on_visit();

-- A request with about 2 minutes left -> a second nudge to the doctor, once. Run every minute.
create function public.push_expiring_requests()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in
    select c.id, c.doctor_id from public.consults c
    where c.status = 'requested'
      and c.expires_at > now()
      and c.expires_at <= now() + interval '2 minutes'
      and not exists (select 1 from public.push_log l where l.consult_id = c.id and l.kind = 'request_expiring')
  loop
    perform public.queue_push(r.doctor_id, 'request_expiring', r.id);
  end loop;
end;
$$;

select cron.schedule('push-expiring-requests', '* * * * *', $$select public.push_expiring_requests()$$);

-- ---- 6. Who may call what -----------------------------------------------------------------------
revoke all on function public.register_push_token(text, text)       from public, anon;
revoke all on function public.unregister_push_token(text)           from public, anon;
revoke all on function public.set_push_enabled(boolean)             from public, anon;
grant execute on function public.register_push_token(text, text)    to authenticated;
grant execute on function public.unregister_push_token(text)        to authenticated;
grant execute on function public.set_push_enabled(boolean)          to authenticated;

-- Everything else is internal (triggers, the sender, the text, the cron job).
revoke all on function public.push_text(text)                                   from public, anon, authenticated;
revoke all on function public.queue_push(uuid, text, uuid, interval)            from public, anon, authenticated;
revoke all on function public.push_expiring_requests()                          from public, anon, authenticated;
revoke all on function public.push_on_consult_insert()                          from public, anon, authenticated;
revoke all on function public.push_on_consult_update()                          from public, anon, authenticated;
revoke all on function public.push_on_message()                                 from public, anon, authenticated;
revoke all on function public.push_on_record()                                  from public, anon, authenticated;
revoke all on function public.push_on_visit()                                   from public, anon, authenticated;
