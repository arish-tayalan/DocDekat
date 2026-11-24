import { View } from 'react-native';
import { Text } from '@/components/Text';

import { VisitCard } from '@/components/VisitCard';
import { isUpcoming, OPEN_VISIT, useMyVisits } from '@/lib/visits';
import { SkeletonCard } from '@/components/Skeleton';

// Doctor's Home: follow-ups that need attention or are coming up (updates live).
export function DoctorFollowups({ userId }: { userId: string }) {
  const visits = useMyVisits(userId, 'doctor');
  const open = (visits.data ?? []).filter((v) => OPEN_VISIT.includes(v.status) && (isUpcoming(v) || v.status === 'confirmed'));

  // Patient change requests first, then by time.
  const sorted = [...open].sort((a, b) => {
    const rank = (s: string) => (s === 'change_requested' ? 0 : 1);
    return rank(a.status) - rank(b.status) || a.scheduled_at.localeCompare(b.scheduled_at);
  });
  const needAction = open.filter((v) => v.status === 'change_requested').length;

  return (
    <View className="gap-3">
      <Text className="text-lg font-extrabold text-ink">
        Follow-ups{needAction > 0 ? ` · ${needAction} need${needAction === 1 ? 's' : ''} a new time` : ''}
      </Text>
      {visits.isLoading && <SkeletonCard />}
      {visits.isError && <Text className="text-danger">Could not load follow-ups.</Text>}
      {!visits.isLoading && sorted.length === 0 && (
        <View className="rounded-card border-[1.5px] border-line bg-card p-4">
          <Text className="text-sm text-muted">
            No follow-ups yet. Suggest one from a consult, during it or up to 24 hours after it ends.
          </Text>
        </View>
      )}
      {sorted.map((v) => (
        <VisitCard key={v.id} visit={v} role="doctor" />
      ))}
    </View>
  );
}
