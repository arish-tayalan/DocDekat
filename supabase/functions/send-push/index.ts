// Edge Function: send-push
//
// Sends one push notification to every phone registered for a user, through Expo's push service.
//
// SECURITY
//   * Only the database may call this. The caller must send the shared secret in the header
//     "x-push-secret" (set with `supabase secrets set`, and stored in Supabase Vault for the database).
//     JWT verification is off in config.toml, so this secret is the single gate.
//   * EVEN WITH THE SECRET, nobody can choose the words. The request is read for exactly three fields:
//     user_id, kind and consult_id (see message.ts). The title, text and Android channel are looked up
//     in the database's fixed push_text() sentences. Any title/body/channel/data in the request is never read.
//   * Tokens are read with the service-role key that Supabase injects into the function. They are
//     never exposed to the app. A token Expo reports as dead (DeviceNotRegistered) is deleted.

import { createClient } from 'npm:@supabase/supabase-js@2';

import { buildMessages, parseRequest, parseText } from './message.ts';

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

// Compare without stopping at the first different character.
function sameSecret(a: string, b: string) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);

  const secret = Deno.env.get('PUSH_SECRET') ?? '';
  const given = req.headers.get('x-push-secret') ?? '';
  if (!secret || !sameSecret(given, secret)) return json({ error: 'Forbidden' }, 403);

  let raw: unknown;
  try {
    raw = await req.json();
  } catch {
    return json({ error: 'Bad request' }, 400);
  }
  const request = parseRequest(raw);
  if (!request) return json({ error: 'Bad request' }, 400);

  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);

  // The words come from the database, never from the caller.
  const { data: textRows, error: textError } = await admin.rpc('push_text', { p_kind: request.kind });
  if (textError) return json({ error: 'Could not read the notification text' }, 500);
  const text = parseText(textRows);
  if (!text) return json({ error: 'Unknown kind' }, 400);

  const { data: rows, error } = await admin.from('push_tokens').select('token').eq('user_id', request.userId);
  if (error) return json({ error: 'Could not read tokens' }, 500);
  const tokens = (rows ?? []).map((r) => r.token as string);
  if (tokens.length === 0) return json({ sent: 0 });

  const headers: Record<string, string> = { Accept: 'application/json', 'Content-Type': 'application/json' };
  const expoToken = Deno.env.get('EXPO_ACCESS_TOKEN'); // optional: only if you turn on enhanced push security
  if (expoToken) headers.Authorization = `Bearer ${expoToken}`;

  const res = await fetch('https://exp.host/--/api/v2/push/send', {
    method: 'POST',
    headers,
    body: JSON.stringify(buildMessages(tokens, text, request)),
  });
  if (!res.ok) return json({ error: 'Expo refused the request', status: res.status }, 502);

  const result = (await res.json()) as { data?: { status: string; details?: { error?: string } }[] };
  const dead: string[] = [];
  (result.data ?? []).forEach((ticket, i) => {
    if (ticket.status === 'error' && ticket.details?.error === 'DeviceNotRegistered') dead.push(tokens[i]);
  });
  if (dead.length > 0) await admin.from('push_tokens').delete().in('token', dead);

  return json({ sent: tokens.length - dead.length, removed: dead.length });
});
