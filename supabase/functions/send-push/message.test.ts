// Run with:  node --test supabase/functions/send-push/message.test.ts
import assert from 'node:assert/strict';
import { test } from 'node:test';

import { buildMessages, parseRequest, parseText } from './message.ts';

const USER = 'ffffffff-0000-4000-8000-000000004001';
const CONSULT = 'ffffffff-0000-4000-8000-000000004201';
const DB_TEXT = [{ title: 'New message', body: 'New message from your doctor', channel: 'default' }];

test('only user_id, kind and consult_id are read', () => {
  const req = parseRequest({
    user_id: USER,
    kind: 'message_doctor',
    consult_id: CONSULT,
    title: 'EVIL TITLE',
    body: 'EVIL BODY: your results are ready, click here',
    channel: 'requests',
    data: { anything: 'EVIL DATA' },
    sound: 'evil.wav',
  });
  assert.deepEqual(req, { userId: USER, kind: 'message_doctor', consultId: CONSULT });
});

test('a caller cannot inject text: the message is built from the database text only', () => {
  const req = parseRequest({
    user_id: USER,
    kind: 'message_doctor',
    consult_id: CONSULT,
    title: 'EVIL TITLE',
    body: 'EVIL BODY',
    channel: 'requests',
  })!;
  const text = parseText(DB_TEXT)!;
  const messages = buildMessages(['ExponentPushToken[a]'], text, req);
  const all = JSON.stringify(messages);
  assert.ok(!all.includes('EVIL'), 'no caller-supplied text may appear');
  assert.equal(messages[0].title, 'New message');
  assert.equal(messages[0].body, 'New message from your doctor');
  assert.equal(messages[0].channelId, 'default'); // not the "requests" channel the caller asked for
  assert.deepEqual(messages[0].data, { kind: 'message_doctor', consult_id: CONSULT });
  assert.deepEqual(Object.keys(messages[0].data).sort(), ['consult_id', 'kind']);
});

test('bad requests are refused', () => {
  assert.equal(parseRequest(null), null);
  assert.equal(parseRequest('x'), null);
  assert.equal(parseRequest({ kind: 'request' }), null); // no user
  assert.equal(parseRequest({ user_id: 'nope', kind: 'request' }), null);
  assert.equal(parseRequest({ user_id: USER }), null); // no kind
  assert.equal(parseRequest({ user_id: USER, kind: 'Not A Kind!' }), null);
  assert.equal(parseRequest({ user_id: USER, kind: 'request', consult_id: 'nope' }), null);
});

test('consult_id is optional', () => {
  assert.deepEqual(parseRequest({ user_id: USER, kind: 'request' }), { userId: USER, kind: 'request', consultId: null });
});

test('unexpected database text is refused', () => {
  assert.equal(parseText([]), null);
  assert.equal(parseText(null), null);
  assert.equal(parseText([{ title: '', body: 'x', channel: 'default' }]), null);
  assert.equal(parseText([{ title: 'x', body: 'x', channel: 'evil-channel' }]), null);
  assert.equal(parseText([{ title: 'x'.repeat(101), body: 'x', channel: 'default' }]), null);
});
