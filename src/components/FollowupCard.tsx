import { useRouter } from 'expo-router';
import { View } from 'react-native';
import { Text } from '@/components/Text';

import { Button } from '@/components/Button';
import { VisitCard } from '@/components/VisitCard';
import type { Consult } from '@/lib/consults';
import { canIssueRecords } from '@/lib/records';
import { OPEN_VISIT, useConsultVisits } from '@/lib/visits';
import { SkeletonCard } from '@/components/Skeleton';

// "Follow-up" inside the consult: the doctor suggests a time, the patient confirms or asks to change.
export function FollowupCard({ consult, isDoctor, myId }: { consult: Consult; isDoctor: boolean; myId?: string }) {
  const router = useRouter();
  const visits = useConsultVisits(consult.id, myId, isDoctor ? 'doctor' : 'patient');
  const list = visits.data ?? [];
  const hasOpen = list.some((v) => OPEN_VISIT.includes(v.status));
  // Same window as records: during the consult, or up to 24 hours after it ends.
  const canSuggest = isDoctor && !hasOpen && canIssueRecords(consult);

  if (!isDoctor && list.length === 0 && !visits.isLoading) return null;
  if (isDoctor && list.length === 0 && !canSuggest && !visits.isLoading) return null;

  return (
    <View className="gap-3 rounded-card border-[1.5px] border-line bg-card p-4">
      <Text className="text-base font-extrabold text-ink">Follow-up</Text>
      {visits.isLoading && <SkeletonCard />}
      {list.map((v) => (
        <VisitCard key={v.id} visit={v} role={isDoctor ? 'doctor' : 'patient'} />
      ))}
      {canSuggest && (
        <Button
          title="Suggest a follow-up"
          variant="secondary"
          onPress={() => router.push({ pathname: '/suggest-visit', params: { consultId: consult.id } })}
        />
      )}
    </View>
  );
}
