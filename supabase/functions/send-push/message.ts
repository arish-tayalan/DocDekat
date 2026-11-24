// Pure helpers for send-push (no Deno or network code, so they can be unit-tested with plain Node).
//
// RULE: a caller can only say WHO to notify (user_id), WHAT KIND of event it is (kind), and which consult
// (consult_id). Every word of the notification comes from the database's fixed push_text() sentences.
// Any other field in the request (title, body, channel, data, ...) is never read, so even someone holding
// the shared secret cannot make this function send custom text.

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const KIND = /^[a-z_]{1,40}$/;
export const CHANNELS = ['requests', 'default'];

export type PushRequest = { userId: string; kind: string; consultId: string | null };
export type PushText = { title: string; body: string; channel: string };

// Reads ONLY user_id, kind and consult_id. Everything else in the request is ignored.
export function parseRequest(raw: unknown): PushRequest | null {
  if (typeof raw !== 'object' || raw === null) return null;
  const r = raw as Record<string, unknown>;
  const userId = r.user_id;
  const kind = r.kind;
  const consult = r.consult_id ?? null;
  if (typeof userId !== 'string' || !UUID.test(userId)) return null;
  if (typeof kind !== 'string' || !KIND.test(kind)) return null;
  if (consult !== null && (typeof consult !== 'string' || !UUID.test(consult))) return null;
  return { userId, kind, consultId: consult };
}

// The text row the database returned for this kind (push_text). Anything unexpected is refused.
export function parseText(rows: unknown): PushText | null {
  const row = Array.isArray(rows) ? rows[0] : null;
  if (typeof row !== 'object' || row === null) return null;
  const { title, body, channel } = row as Record<string, unknown>;
  if (typeof title !== 'string' || title.length === 0 || title.length > 100) return null;
  if (typeof body !== 'string' || body.length === 0 || body.length > 200) return null;
  if (typeof channel !== 'string' || !CHANNELS.includes(channel)) return null;
  return { title, body, channel };
}

export function buildMessages(tokens: string[], text: PushText, req: PushRequest) {
  return tokens.map((to) => ({
    to,
    title: text.title,
    body: text.body,
    data: { kind: req.kind, consult_id: req.consultId },
    channelId: text.channel,
    sound: 'default',
    priority: 'high',
  }));
}
