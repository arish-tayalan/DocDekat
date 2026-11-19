import { useMemo, useState } from 'react';
import { ActivityIndicator, FlatList, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Chips } from '@/components/Chips';
import { RecordCard } from '@/components/RecordCard';
import { useAuth } from '@/lib/auth';
import { useMyRecords, type RecordType } from '@/lib/records';

type Filter = 'mc' | 'prescription' | 'note';
const FILTERS = [
  { value: 'mc', label: 'MCs' },
  { value: 'prescription', label: 'Prescriptions' },
  { value: 'note', label: 'Summaries' },
] as const;

// The patient's records: MCs, prescriptions and consult summaries (newest first).
// Replaced versions stay in the list, marked "Replaced by version N".
export default function Records() {
  const { session } = useAuth();
  const records = useMyRecords(session?.user.id);
  const [filter, setFilter] = useState<Filter | null>(null);

  const shown = useMemo(
    () => (records.data ?? []).filter((r) => (filter ? (r.type as RecordType) === filter : true)),
    [records.data, filter],
  );

  const header = (
    <View className="gap-4 pb-2">
      <View>
        <Text className="text-2xl font-bold text-ink">Records</Text>
        <Text className="mt-1 text-muted">Issued by your doctors. Sample data only.</Text>
      </View>
      <Chips label="Show" options={FILTERS} value={filter} onChange={setFilter} />
      {records.isLoading && <ActivityIndicator color="#0F766E" />}
      {records.isError && <Text className="text-red-700">Could not load your records.</Text>}
    </View>
  );

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <FlatList
        data={shown}
        keyExtractor={(r) => r.id}
        ListHeaderComponent={header}
        contentContainerClassName="gap-3 px-6 pb-10 pt-6"
        renderItem={({ item }) => <RecordCard record={item} />}
        ListEmptyComponent={
          <View className="rounded-2xl border border-line bg-card p-4">
            <Text className="text-sm text-muted">
              {records.isLoading
                ? 'Loading…'
                : filter
                  ? 'Nothing of this kind yet.'
                  : 'No records yet. After a consult, your doctor can issue a summary, MC or prescription here.'}
            </Text>
          </View>
        }
        ListFooterComponent={
          <View className="mt-3 rounded-2xl border border-line bg-card p-4">
            <Text className="text-sm text-muted">Lab uploads: coming later.</Text>
          </View>
        }
      />
    </SafeAreaView>
  );
}
