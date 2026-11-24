import { useRouter } from 'expo-router';
import { useMemo, useState } from 'react';
import { FlatList, View } from 'react-native';
import { Text } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { Chips } from '@/components/Chips';
import { EmptyState } from '@/components/EmptyState';
import { EmergencyStrip } from '@/components/EmergencyStrip';
import { VisitCard } from '@/components/VisitCard';
import { useAuth } from '@/lib/auth';
import { isUpcoming, useMyVisits } from '@/lib/visits';
import { SkeletonCard } from '@/components/Skeleton';

type Tab = 'upcoming' | 'past';
const TABS = [
  { value: 'upcoming', label: 'Upcoming' },
  { value: 'past', label: 'Past' },
] as const;

// The patient's follow-ups. The doctor suggests a time; you confirm it or ask for another.
export default function Visits() {
  const router = useRouter();
  const { session } = useAuth();
  const visits = useMyVisits(session?.user.id, 'patient');
  const [tab, setTab] = useState<Tab>('upcoming');

  const shown = useMemo(() => {
    const all = visits.data ?? [];
    return tab === 'upcoming'
      ? all.filter(isUpcoming) // soonest first
      : all.filter((v) => !isUpcoming(v)).sort((a, b) => b.scheduled_at.localeCompare(a.scheduled_at)); // newest first
  }, [visits.data, tab]);

  const header = (
    <View className="gap-4 pb-2">
      <View>
        <Text className="text-2xl font-black text-ink">Visits</Text>
        <Text className="mt-1 text-muted">Follow-ups your doctor suggests. Times are Malaysia time.</Text>
      </View>
      <Button title="Past consults" variant="secondary" onPress={() => router.push('/history')} />
      <Chips label="Show" options={TABS} value={tab} onChange={(v) => setTab(v ?? 'upcoming')} />
      {visits.isLoading && <SkeletonCard />}
      {visits.isError && <Text className="text-danger">Could not load your visits.</Text>}
    </View>
  );

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <FlatList
        data={shown}
        keyExtractor={(v) => v.id}
        ListHeaderComponent={header}
        contentContainerClassName="gap-3 px-6 pb-10 pt-6"
        renderItem={({ item }) => <VisitCard visit={item} role="patient" />}
        ListEmptyComponent={
          visits.isLoading ? undefined : tab === 'upcoming' ? (
            <EmptyState
              icon="calendar-outline"
              title="No visits coming up"
              text="After a consult, your doctor can suggest a follow-up and it will show here."
              actionLabel="Talk to a doctor"
              onAction={() => router.push('/symptoms')}
            />
          ) : (
            <EmptyState
              icon="calendar-outline"
              title="No past visits yet"
              text="Visits you have finished will be kept here."
              actionLabel="See upcoming visits"
              onAction={() => setTab('upcoming')}
            />
          )
        }
        ListFooterComponent={
          <View className="mt-3">
            <EmergencyStrip text="In an emergency, call 999. Sample data only." />
          </View>
        }
      />
    </SafeAreaView>
  );
}
