import { useFocusEffect, useRouter } from 'expo-router';
import { useCallback } from 'react';
import { Pressable, ScrollView, View } from 'react-native';
import { Text } from '@/components/Text';

import { BatikHeader } from '@/components/BatikHeader';
import { Avatar } from '@/components/DoctorCard';
import { DoctorFollowups } from '@/components/DoctorFollowups';
import { DoctorRequests } from '@/components/DoctorRequests';
import { DoctorStatusBanner } from '@/components/DoctorStatusBanner';
import { TierSummary } from '@/components/TierCard';
import { useAwaitingFeedback } from '@/lib/feedback';
import { EmergencyStrip } from '@/components/EmergencyStrip';
import { useAuth } from '@/lib/auth';
import { consultHref, isExpired, useMyOpenConsult } from '@/lib/consults';
import { greeting } from '@/lib/greeting';
import { useMyDoctor } from '@/lib/doctor';
import { useBannerStatusBar } from '@/theme/useStatusBarStyle';
import { Icon } from '@/components/Icon';

// Temporary Home. The full Home / Doctor dashboard (tier progress etc.) comes in a later step.
export default function Home() {
  const router = useRouter();
  const { profile, session } = useAuth();
  const userId = session?.user.id;
  const isDoctor = profile?.role === 'doctor';
  const isPatient = profile?.role === 'patient';
  const doctor = useMyDoctor(userId, isDoctor);
  const open = useMyOpenConsult(userId, isPatient);
  const awaiting = useAwaitingFeedback(userId, isPatient);

  // Tabs stay mounted, so re-check each time Home comes back into view (a doctor may have ended a consult).
  const { refetch: refetchAwaiting } = awaiting;
  const { refetch: refetchOpen } = open;
  useFocusEffect(
    useCallback(() => {
      if (!isPatient) return;
      refetchAwaiting();
      refetchOpen();
    }, [isPatient, refetchAwaiting, refetchOpen]),
  );

  const openConsult = open.data && !isExpired(open.data) ? open.data : null;

  const firstName = profile?.full_name?.trim().split(/s+/)[0];
  useBannerStatusBar();

  return (
    <View className="flex-1 bg-bg">
      <ScrollView contentContainerClassName="pb-8" showsVerticalScrollIndicator={false}>
        <BatikHeader>
          <View className="flex-row items-center gap-4">
            <Avatar name={profile?.full_name} size={56} />
            <View className="flex-1">
              <Text className="text-sm font-semibold text-header-muted">{greeting()}</Text>
              <Text className="text-2xl font-black text-header-ink" numberOfLines={1}>
                {firstName ?? 'welcome'}
              </Text>
              <Text className="mt-0.5 text-xs text-header-muted">Prototype with sample data only.</Text>
            </View>
          </View>
        </BatikHeader>

        <View className="gap-4 px-6 pt-5">
          {isDoctor && !doctor.isLoading && <DoctorStatusBanner doctor={doctor.data} />}
          {isDoctor && userId && <DoctorRequests userId={userId} verified={!!doctor.data?.verified} />}
          {isDoctor && userId && !!doctor.data?.verified && <DoctorFollowups userId={userId} />}
          {isDoctor && userId && !!doctor.data?.verified && <TierSummary userId={userId} />}

          {isPatient && !openConsult && (awaiting.data ?? []).length > 0 && (
            <Pressable
              onPress={() => router.push(consultHref(awaiting.data![0].consult_id))}
              className="min-h-[64px] gap-1 rounded-card border-[1.5px] border-primary bg-primary-light p-4"
            >
              <Text className="font-extrabold text-primary">How was your consult?</Text>
              <Text className="text-sm text-ink">
                Rate {awaiting.data![0].doctor_name ?? 'your doctor'}. It takes a few seconds and helps other patients.
              </Text>
            </Pressable>
          )}

          {isPatient && openConsult && (
            <Pressable
              onPress={() => router.push(consultHref(openConsult.id))}
              className="min-h-[64px] gap-1 rounded-card border-[1.5px] border-primary bg-primary-light p-4"
            >
              <Text className="font-extrabold text-primary">
                {openConsult.status === 'requested' ? 'Waiting for a doctor to accept' : 'Your consult is open'}
              </Text>
              <Text className="text-sm text-ink">Tap to open it with {openConsult.doctor_name ?? 'your doctor'}.</Text>
            </Pressable>
          )}

          {isPatient && !openConsult && (
            <Pressable
              onPress={() => router.push('/symptoms')}
              accessibilityRole="button"
              className="min-h-[64px] flex-row items-center gap-3 rounded-sheet bg-accent p-5 active:bg-accent-pressed"
            >
              <View className="flex-1 gap-0.5">
                <Text className="text-xl font-black text-accent-ink">Not feeling well?</Text>
                <Text className="font-semibold text-accent-ink">Talk to a doctor nearby</Text>
              </View>
              <Icon name="arrow-forward-circle" size={32} tone="accent-ink" />
            </Pressable>
          )}

          {isPatient && (
            <Pressable
              onPress={() => router.push('/history')}
              accessibilityRole="button"
              className="min-h-[56px] flex-row items-center gap-3 rounded-card border-[1.5px] border-line bg-card px-4 py-3 active:bg-primary-light"
            >
              <View className="h-10 w-10 items-center justify-center rounded-full bg-primary-light">
                <Icon name="time-outline" size={20} />
              </View>
              <Text className="flex-1 font-extrabold text-ink">Past consults</Text>
              <Icon name="chevron-forward" size={18} tone="muted" />
            </Pressable>
          )}

          <EmergencyStrip />
        </View>
      </ScrollView>
    </View>
  );
}
