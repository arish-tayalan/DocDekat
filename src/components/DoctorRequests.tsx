import { useRouter } from 'expo-router';
import { useEffect, useState } from 'react';
import { Pressable, View } from 'react-native';
import { Text } from '@/components/Text';

import { Button } from '@/components/Button';
import {
  consultHref,
  isExpired,
  useAcceptConsult,
  useDeclineConsult,
  useDoctorInbox,
  type Consult,
} from '@/lib/consults';
import { SkeletonCard } from '@/components/Skeleton';

function countdown(toIso: string, now: number) {
  const s = Math.max(0, Math.floor((new Date(toIso).getTime() - now) / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

// Doctor dashboard: new requests appear live (Realtime). Accept / Pass, or open a consult in progress.
export function DoctorRequests({ userId, verified }: { userId: string; verified: boolean }) {
  const router = useRouter();
  const inbox = useDoctorInbox(userId, verified);
  const accept = useAcceptConsult();
  const decline = useDeclineConsult();
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Tick every second so countdowns move and expired requests drop off the list.
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, []);

  if (!verified) return null;

  const all = inbox.data ?? [];
  const requests = all.filter((c) => c.status === 'requested' && !isExpired(c));
  const inProgress = all.filter((c) => c.status === 'accepted' || c.status === 'active');

  async function act(c: Consult, kind: 'accept' | 'decline') {
    setError(null);
    setBusyId(c.id);
    try {
      if (kind === 'accept') {
        await accept.mutateAsync(c.id);
        router.push(consultHref(c.id));
      } else {
        await decline.mutateAsync(c.id);
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Something went wrong.');
    } finally {
      setBusyId(null);
    }
  }

  return (
    <View className="gap-3">
      <Text className="text-lg font-extrabold text-ink">Incoming requests</Text>
      {inbox.isLoading && <SkeletonCard />}
      {inbox.isError && <Text className="text-danger">Could not load requests.</Text>}
      {error && <Text className="text-danger">{error}</Text>}

      {!inbox.isLoading && requests.length === 0 && (
        <View className="rounded-card border-[1.5px] border-line bg-card p-4">
          <Text className="text-sm text-muted">
            No requests right now. Stay online and new requests will appear here by themselves.
          </Text>
        </View>
      )}

      {requests.map((c) => (
        <View key={c.id} className="gap-2 rounded-card border-[1.5px] border-line bg-card p-4">
          <View className="flex-row items-center justify-between">
            <Text className="font-semibold text-ink">{c.patient_name ?? 'Patient'}</Text>
            <Text className="text-xs text-muted">Expires in {countdown(c.expires_at, now)}</Text>
          </View>
          <Text className="text-sm text-muted">
            {c.mode === 'clinic' ? 'Clinic visit' : c.mode === 'video' ? 'Video' : 'Chat'} · unwell {c.duration}
          </Text>
          <Text className="text-ink">{c.symptoms}</Text>
          <View className="mt-1 flex-row gap-3">
            <View className="flex-1">
              <Button
                title="Accept"
                loading={busyId === c.id && accept.isPending}
                onPress={() => act(c, 'accept')}
              />
            </View>
            <View className="flex-1">
              <Button
                title="Pass"
                variant="secondary"
                loading={busyId === c.id && decline.isPending}
                onPress={() => act(c, 'decline')}
              />
            </View>
          </View>
        </View>
      ))}

      {inProgress.length > 0 && (
        <>
          <Text className="mt-2 text-lg font-extrabold text-ink">In progress</Text>
          {inProgress.map((c) => (
            <Pressable
              key={c.id}
              onPress={() => router.push(consultHref(c.id))}
              className="min-h-[64px] gap-0.5 rounded-card border-[1.5px] border-primary bg-primary-light p-4"
            >
              <Text className="font-semibold text-primary">{c.patient_name ?? 'Patient'}</Text>
              <Text className="text-sm text-ink" numberOfLines={1}>
                {c.symptoms}
              </Text>
            </Pressable>
          ))}
        </>
      )}
    </View>
  );
}
