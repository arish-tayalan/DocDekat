import { useLocalSearchParams, useRouter } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { FlatList, KeyboardAvoidingView, Platform, Pressable, View } from 'react-native';
import { Text, TextInput } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { FeedbackCard } from '@/components/FeedbackCard';
import { FollowupCard } from '@/components/FollowupCard';
import { PatientLabsCard } from '@/components/PatientLabsCard';
import { PlanCard } from '@/components/PlanCard';
import { useAuth } from '@/lib/auth';
import { setActiveConsult } from '@/lib/push';
import {
  isExpired,
  useAcceptConsult,
  useCancelConsult,
  useCompleteConsult,
  useConsult,
  useConsultRealtime,
  useDeclineConsult,
  useEndConsult,
  useMessages,
  usePatientHealthForDoctor,
  useSendMessage,
  type Consult,
} from '@/lib/consults';
import { Icon } from '@/components/Icon';
import { SkeletonCard } from '@/components/Skeleton';

function useNow(everyMs = 1000) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), everyMs);
    return () => clearInterval(t);
  }, [everyMs]);
  return now;
}

function countdown(toIso: string, now: number) {
  const s = Math.max(0, Math.floor((new Date(toIso).getTime() - now) / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

// Doctor only: the patient's health summary, readable only during an accepted/active consult
// and only if the patient left "share with my doctor" on (the database enforces both).
function PatientHealthCard({ consult }: { consult: Consult }) {
  const [open, setOpen] = useState(false);
  const live = consult.status === 'accepted' || consult.status === 'active';
  const health = usePatientHealthForDoctor(consult.id, live);
  if (!live) return null;
  const h = health.data;

  return (
    <View className="rounded-card border-[1.5px] border-line bg-card">
      <Pressable onPress={() => setOpen((o) => !o)} className="min-h-[48px] flex-row items-center gap-2 px-4">
        <Icon name="heart-outline" size={20} tone="icon" />
        <Text className="flex-1 font-semibold text-ink">Patient health summary</Text>
        <Icon name={open ? 'chevron-up' : 'chevron-down'} size={18} tone="muted" />
      </Pressable>
      {open && (
        <View className="gap-1 px-4 pb-4">
          {health.isLoading && <SkeletonCard />}
          {!health.isLoading && !h && (
            <Text className="text-sm text-muted">This patient is not sharing health details.</Text>
          )}
          {h && (
            <>
              <Text className="text-sm text-ink">
                {h.age !== null ? `${h.age} years` : 'Age n/a'} · {h.sex ?? 'sex n/a'}
                {h.blood_type ? ` · Blood type ${h.blood_type}` : ''}
              </Text>
              <Text className="text-sm text-ink">
                Allergies: {h.allergies.length > 0 ? h.allergies.join(', ') : 'none known'}
              </Text>
              <Text className="text-sm text-ink">
                Conditions & medicines: {h.conditions ? h.conditions : 'none listed'}
              </Text>
              <Text className="text-xs text-muted">Contact details are not shared with doctors.</Text>
            </>
          )}
        </View>
      )}
    </View>
  );
}

export default function ConsultScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const router = useRouter();
  const { session, profile } = useAuth();
  const me = session?.user.id;
  const isDoctor = profile?.role === 'doctor';

  useEffect(() => {
    setActiveConsult(id ?? null); // no banner for a ping about the consult you are looking at
    return () => setActiveConsult(null);
  }, [id]);

  const consultQuery = useConsult(id);
  useConsultRealtime(id);
  const messagesQuery = useMessages(id);
  const send = useSendMessage(id);
  const cancel = useCancelConsult();
  const endConsult = useEndConsult();
  const [confirmLeave, setConfirmLeave] = useState(false);
  const accept = useAcceptConsult();
  const decline = useDeclineConsult();
  const complete = useCompleteConsult();

  const now = useNow();
  const [text, setText] = useState('');
  const [error, setError] = useState<string | null>(null);
  const listRef = useRef<FlatList>(null);

  const consult = consultQuery.data;
  const messages = messagesQuery.data ?? [];

  useEffect(() => {
    if (messages.length > 0) setTimeout(() => listRef.current?.scrollToEnd({ animated: true }), 50);
  }, [messages.length]);

  function leave() {
    if (router.canGoBack()) router.back();
    else router.replace('/home');
  }

  async function run(action: () => Promise<unknown>) {
    setError(null);
    try {
      await action();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Something went wrong.');
    }
  }

  async function onSend() {
    const body = text.trim();
    if (!body) return;
    setText('');
    setError(null);
    try {
      await send.mutateAsync(body);
    } catch (e) {
      setText(body); // keep what they typed
      setError(e instanceof Error ? e.message : 'Message not sent.');
    }
  }

  if (consultQuery.isLoading) {
    return (
      <SafeAreaView edges={['top']} className="flex-1 items-center justify-center bg-bg">
        <SkeletonCard />
      </SafeAreaView>
    );
  }

  if (!consult) {
    return (
      <SafeAreaView edges={['top']} className="flex-1 gap-4 bg-bg px-6 pt-6">
        <Text className="text-ink">We could not find this consult.</Text>
        <Button title="Back" variant="secondary" onPress={leave} />
      </SafeAreaView>
    );
  }

  const otherName = isDoctor ? consult.patient_name : consult.doctor_name;
  const expired = isExpired(consult);
  const waiting = consult.status === 'requested' && !expired;
  const chatOpen = consult.status === 'accepted' || consult.status === 'active';

  let statusLine = '';
  if (waiting) statusLine = isDoctor ? 'New request' : `Waiting for ${consult.doctor_name ?? 'the doctor'} to accept`;
  else if (expired) statusLine = 'No reply in time. This request expired.';
  else if (consult.status === 'declined') statusLine = 'The doctor could not take this consult.';
  else if (consult.closed_reason === 'auto_closed') statusLine = 'This consult closed after 2 hours without messages.';
  else if (consult.closed_reason === 'patient_left') statusLine = isDoctor ? 'The patient left this consult.' : 'You left this consult.';
  else if (consult.status === 'cancelled') statusLine = 'This consult was cancelled.';
  else if (consult.status === 'completed') statusLine = 'This consult has ended.';

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <KeyboardAvoidingView className="flex-1" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
        {/* Header */}
        <View className="flex-row items-center gap-2 border-b border-line bg-card px-4 py-3">
          <Pressable onPress={leave} className="h-11 w-11 items-center justify-center" accessibilityLabel="Back">
            <Icon name="chevron-back" size={24} tone="ink" />
          </Pressable>
          <View className="flex-1">
            <Text className="text-base font-extrabold text-ink">{otherName ?? 'Consult'}</Text>
            <Text className="text-xs text-muted">
              {isDoctor ? 'Patient' : consult.doctor_clinic ?? consult.doctor_specialty ?? 'Doctor'} ·{' '}
              {consult.mode === 'clinic' ? 'Clinic visit' : consult.mode === 'video' ? 'Video' : 'Chat'}
            </Text>
          </View>
        </View>

        <FlatList
          ref={listRef}
          data={messages}
          keyExtractor={(m) => m.id}
          contentContainerClassName="gap-2 px-4 py-4"
          ListHeaderComponent={
            <View className="mb-2 gap-3">
              <View className="gap-1 rounded-card border-[1.5px] border-line bg-card p-4">
                <Text className="text-xs font-semibold uppercase text-muted">Symptoms · {consult.duration}</Text>
                <Text className="text-ink">{consult.symptoms}</Text>
              </View>

              {statusLine !== '' && (
                <View className="gap-2 rounded-card border-[1.5px] border-line bg-primary-light p-4">
                  <Text className="font-semibold text-primary">{statusLine}</Text>
                  {waiting && (
                    <Text className="text-sm text-ink">
                      {isDoctor ? 'Expires in ' : 'This request expires in '}
                      {countdown(consult.expires_at, now)}
                    </Text>
                  )}
                </View>
              )}

              {isDoctor && waiting && (
                <View className="gap-2">
                  <Button
                    title="Accept"
                    loading={accept.isPending}
                    onPress={() => run(() => accept.mutateAsync(consult.id))}
                  />
                  <Button
                    title="Pass"
                    variant="secondary"
                    loading={decline.isPending}
                    onPress={() => run(async () => { await decline.mutateAsync(consult.id); leave(); })}
                  />
                </View>
              )}

              {!isDoctor && waiting && (
                <Button
                  title="Cancel request"
                  variant="secondary"
                  loading={cancel.isPending}
                  onPress={() => run(() => cancel.mutateAsync(consult.id))}
                />
              )}

              {/* Patients can always leave an accepted or active consult (two taps, so it is not accidental). */}
              {!isDoctor && chatOpen && !confirmLeave && (
                <Button title="Leave consult" variant="secondary" onPress={() => setConfirmLeave(true)} />
              )}
              {!isDoctor && chatOpen && confirmLeave && (
                <View className="gap-2 rounded-card border-[1.5px] border-line bg-card p-4">
                  <Text className="text-ink">Leave this consult? The chat will close for both of you.</Text>
                  <View className="flex-row gap-3">
                    <View className="flex-1">
                      <Button
                        title="Yes, leave"
                        loading={endConsult.isPending}
                        onPress={() => run(async () => { await endConsult.mutateAsync(consult.id); setConfirmLeave(false); })}
                      />
                    </View>
                    <View className="flex-1">
                      <Button title="Stay" variant="secondary" onPress={() => setConfirmLeave(false)} />
                    </View>
                  </View>
                </View>
              )}

              {!isDoctor && (expired || consult.status === 'declined') && (
                <Button title="Find another doctor" onPress={() => router.replace('/symptoms')} />
              )}

              {isDoctor && <PatientHealthCard consult={consult} />}

              {!isDoctor && <FeedbackCard consult={consult} userId={me} />}

              {isDoctor && <PatientLabsCard consult={consult} />}

              {(chatOpen || consult.status === 'completed') && (
                <PlanCard consult={consult} isDoctor={isDoctor} myId={me} />
              )}

              {(chatOpen || consult.status === 'completed') && (
                <FollowupCard consult={consult} isDoctor={isDoctor} myId={me} />
              )}

              {chatOpen && consult.mode !== 'chat' && (
                <Text className="text-xs text-muted">
                  {consult.mode === 'video' ? 'Video calls arrive in a later step.' : 'Agree a time for the clinic visit here.'}{' '}
                  You can chat in the meantime.
                </Text>
              )}

              {chatOpen && messages.length === 0 && (
                <Text className="text-center text-sm text-muted">
                  {isDoctor ? 'Say hello to start the consult.' : 'The doctor accepted. Say hello.'}
                </Text>
              )}
            </View>
          }
          renderItem={({ item }) => {
            const mine = item.sender_id === me;
            return (
              <View className={`max-w-[80%] rounded-card px-4 py-2.5 ${mine ? 'self-end bg-header' : 'self-start border-[1.5px] border-line bg-card'}`}>
                <Text className={mine ? 'text-header-ink' : 'text-ink'}>{item.body}</Text>
                <Text className={`mt-1 text-[10px] ${mine ? 'text-header-muted' : 'text-muted'}`}>
                  {new Date(item.created_at).toLocaleTimeString('en-MY', { hour: '2-digit', minute: '2-digit' })}
                </Text>
              </View>
            );
          }}
        />

        {error && <Text className="px-4 pb-2 text-danger">{error}</Text>}

        {/* Composer: only while the consult is accepted or active */}
        {chatOpen ? (
          <View className="gap-2 border-t border-line bg-card px-4 py-3">
            <View className="flex-row items-end gap-2">
              <TextInput
                value={text}
                onChangeText={setText}
                placeholder="Type a message"
                multiline
                maxLength={2000}
                className="max-h-28 min-h-[44px] flex-1 rounded-field border-[1.5px] border-line bg-bg px-3 py-2.5 text-ink"
              />
              <Pressable
                onPress={onSend}
                disabled={!text.trim() || send.isPending}
                accessibilityLabel="Send"
                className={`h-11 w-11 items-center justify-center rounded-full bg-accent ${
                  !text.trim() || send.isPending ? 'opacity-50' : ''
                }`}
              >
                <Icon name="send" size={18} tone="accent-ink" />
              </Pressable>
            </View>
            {isDoctor && (
              <Button
                title="End consult"
                variant="secondary"
                loading={complete.isPending}
                onPress={() => run(() => complete.mutateAsync(consult.id))}
              />
            )}
            <Text className="text-center text-xs text-muted">In an emergency, call 999.</Text>
          </View>
        ) : (
          <View className="border-t border-line bg-card px-4 py-3">
            <Text className="text-center text-xs text-muted">Chat is closed. In an emergency, call 999.</Text>
          </View>
        )}
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}
