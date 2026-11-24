import { useRouter } from 'expo-router';
import { useMemo, useState } from 'react';
import { ActivityIndicator, FlatList, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { Chips } from '@/components/Chips';
import { VisitCard } from '@/components/VisitCard';
import { useAuth } from '@/lib/auth';
import { isUpcoming, useMyVisits } from '@/lib/visits';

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
        <Text className="text-2xl font-bold text-ink">Visits</Text>
        <Text className="mt-1 text-muted">Follow-ups your doctor suggests. Times are Malaysia time.</Text>
      </View>
      <Button title="Past consults" variant="secondary" onPress={() => router.push('/history')} />
      <Chips label="Show" options={TABS} value={tab} onChange={(v) => setTab(v ?? 'upcoming')} />
      {visits.isLoading && <ActivityIndicator color="#0F766E" />}
      {visits.isError && <Text className="text-red-700">Could not load your visits.</Text>}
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
          <View className="rounded-2xl border border-line bg-card p-4">
            <Text className="text-sm text-muted">
              {visits.isLoading
                ? 'Loading…'
                : tab === 'upcoming'
                  ? 'No follow-ups coming up. After a consult, your doctor can suggest one here.'
                  : 'No past visits yet.'}
            </Text>
          </View>
        }
        ListFooterComponent={
          <View className="mt-3 rounded-2xl border border-line bg-card p-4">
            <Text className="text-sm text-muted">In an emergency, call 999. Sample data only.</Text>
          </View>
        }
      />
    </SafeAreaView>
  );
}
