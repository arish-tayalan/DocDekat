-- Push notifications: the sender (Edge Function) now looks the words up itself.
-- The database tells it only WHO (user_id), WHAT KIND of event (kind) and which consult (consult_id).
-- The fixed sentences stay in push_text(); the function reads them with the service role. So even a
-- leaked shared secret cannot make send-push say anything else.

grant execute on function public.push_text(text) to service_role;

create or replace function public.queue_push(p_user uuid, p_kind text, p_consult uuid, p_throttle interval default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  secret text;
  url    text;
begin
  if coalesce((select enabled from public.push_prefs where user_id = p_user), true) = false then return; end if;
  if not exists (select 1 from public.push_tokens where user_id = p_user) then return; end if;
  if p_throttle is not null and exists (
       select 1 from public.push_log
       where user_id = p_user and kind = p_kind and consult_id is not distinct from p_consult
         and sent_at > now() - p_throttle) then
    return;
  end if;
  if not exists (select 1 from public.push_text(p_kind)) then return; end if;   -- unknown kind: nothing to say

  select decrypted_secret into secret from vault.decrypted_secrets where name = 'push_secret';
  select decrypted_secret into url    from vault.decrypted_secrets where name = 'push_url';
  if secret is null or url is null then return; end if;   -- not configured yet

  perform net.http_post(
    url     := url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', secret),
    body    := jsonb_build_object('user_id', p_user, 'kind', p_kind, 'consult_id', p_consult)
  );
  insert into public.push_log (user_id, consult_id, kind) values (p_user, p_consult, p_kind);
exception when others then
  raise warning 'push not sent: %', sqlerrm;
end;
$$;

revoke all on function public.queue_push(uuid, text, uuid, interval) from public, anon, authenticated;
