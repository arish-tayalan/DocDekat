import { useRouter } from 'expo-router';
import { useMemo, useState } from 'react';
import { FlatList, View } from 'react-native';
import { Text } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Chips } from '@/components/Chips';
import { EmptyState } from '@/components/EmptyState';
import { LabsSection } from '@/components/LabsSection';
import { RecordCard } from '@/components/RecordCard';
import { useAuth } from '@/lib/auth';
import { useMyRecords, type RecordType } from '@/lib/records';
import { SkeletonCard } from '@/components/Skeleton';

type Filter = 'mc' | 'prescription' | 'note';
const FILTERS = [
  { value: 'mc', label: 'MCs' },
  { value: 'prescription', label: 'Prescriptions' },
  { value: 'note', label: 'Summaries' },
] as const;

// The patient's records: MCs, prescriptions and consult summaries (newest first).
// Replaced versions stay in the list, marked "Replaced by version N".
export default function Records() {
  const router = useRouter();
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
        <Text className="text-2xl font-black text-ink">Records</Text>
        <Text className="mt-1 text-muted">Issued by your doctors. Sample data only.</Text>
      </View>
      <Chips label="Show" options={FILTERS} value={filter} onChange={setFilter} />
      {records.isLoading && <SkeletonCard />}
      {records.isError && <Text className="text-danger">Could not load your records.</Text>}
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
          records.isLoading ? undefined : (
            <EmptyState
              icon="document-text-outline"
              title={filter ? 'Nothing of this kind yet' : 'No records yet'}
              text={
                filter
                  ? 'Try another filter, or show everything.'
                  : 'After a consult, your doctor can issue a summary, MC or prescription here.'
              }
              actionLabel={filter ? 'Show all records' : 'Talk to a doctor'}
              onAction={filter ? () => setFilter(null) : () => router.push('/symptoms')}
            />
          )
        }
        ListFooterComponent={
          <View className="mt-6">
            <LabsSection patientId={session?.user.id} />
          </View>
        }
      />
    </SafeAreaView>
  );
}
