import { useRouter } from 'expo-router';
import { View } from 'react-native';
import { Text } from '@/components/Text';

import { Button } from '@/components/Button';
import { RecordCard } from '@/components/RecordCard';
import type { Consult } from '@/lib/consults';
import { canIssueRecords, useConsultRecords } from '@/lib/records';
import { SkeletonCard } from '@/components/Skeleton';

// "Doctor's plan" inside the consult: the summary, MC and prescription issued so far.
// Doctors also get the buttons to issue or correct them.
export function PlanCard({ consult, isDoctor, myId }: { consult: Consult; isDoctor: boolean; myId?: string }) {
  const router = useRouter();
  const records = useConsultRecords(consult.id);
  const canIssue = isDoctor && canIssueRecords(consult);
  const list = records.data ?? [];

  const issue = (type: 'note' | 'mc' | 'prescription', supersedes?: string) =>
    router.push({ pathname: '/issue-record', params: { consultId: consult.id, type, ...(supersedes ? { supersedes } : {}) } });

  // Nothing to show to a patient until the doctor issues something.
  if (!isDoctor && list.length === 0 && !records.isLoading) return null;

  return (
    <View className="gap-3 rounded-card border-[1.5px] border-primary bg-primary-light p-4">
      <Text className="text-base font-extrabold text-primary">Doctor's plan</Text>
      {records.isLoading && <SkeletonCard />}
      {records.isError && <Text className="text-sm text-danger">Could not load the plan.</Text>}

      {list.length === 0 && isDoctor && !records.isLoading && (
        <Text className="text-sm text-ink">
          Write the summary, then issue an MC or prescription if needed. The patient sees them here and in Records.
        </Text>
      )}

      {list.map((r) => (
        <RecordCard
          key={r.id}
          record={r}
          isIssuingDoctor={isDoctor && r.doctor_id === myId}
          canCorrect={canIssue && r.doctor_id === myId && r.type !== 'lab'}
          onCorrect={() => issue(r.type as 'note' | 'mc' | 'prescription', r.id)}
        />
      ))}

      {canIssue && (
        <View className="gap-2">
          <Button title="Add consultation summary" variant="secondary" onPress={() => issue('note')} />
          <Button title="Issue MC" variant="secondary" onPress={() => issue('mc')} />
          <Button title="Issue prescription" variant="secondary" onPress={() => issue('prescription')} />
          <Text className="text-xs text-muted">
            MCs and prescriptions are marked SAMPLE – NOT VALID. Records cannot be edited: issue a corrected version
            instead. You can issue records up to 24 hours after the consult ends.
          </Text>
        </View>
      )}
      {isDoctor && !canIssue && (
        <Text className="text-xs text-muted">Records can no longer be issued for this consult (24 hours after it ended).</Text>
      )}
    </View>
  );
}
