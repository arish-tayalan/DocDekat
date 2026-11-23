import { useRouter } from 'expo-router';
import { Pressable, ScrollView, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { DoctorFollowups } from '@/components/DoctorFollowups';
import { DoctorRequests } from '@/components/DoctorRequests';
import { DoctorStatusBanner } from '@/components/DoctorStatusBanner';
import { useAuth } from '@/lib/auth';
import { consultHref, isExpired, useMyOpenConsult } from '@/lib/consults';
import { useMyDoctor } from '@/lib/doctor';

// Temporary Home. The full Home / Doctor dashboard (tier progress etc.) comes in a later step.
export default function Home() {
  const router = useRouter();
  const { profile, session } = useAuth();
  const userId = session?.user.id;
  const isDoctor = profile?.role === 'doctor';
  const isPatient = profile?.role === 'patient';
  const doctor = useMyDoctor(userId, isDoctor);
  const open = useMyOpenConsult(userId, isPatient);

  const openConsult = open.data && !isExpired(open.data) ? open.data : null;

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <ScrollView contentContainerClassName="gap-4 px-6 pb-6 pt-6">
        <View>
          <Text className="text-2xl font-bold text-ink">
            Hello{profile?.full_name ? `, ${profile.full_name}` : ''}
          </Text>
          <Text className="mt-1 text-muted">Prototype with sample data only.</Text>
        </View>

        {isDoctor && !doctor.isLoading && <DoctorStatusBanner doctor={doctor.data} />}
        {isDoctor && userId && <DoctorRequests userId={userId} verified={!!doctor.data?.verified} />}
        {isDoctor && userId && !!doctor.data?.verified && <DoctorFollowups userId={userId} />}

        {isPatient && openConsult && (
          <Pressable
            onPress={() => router.push(consultHref(openConsult.id))}
            className="min-h-[64px] gap-1 rounded-2xl border border-primary bg-primary-light p-4"
          >
            <Text className="font-semibold text-primary">
              {openConsult.status === 'requested' ? 'Waiting for a doctor to accept' : 'Your consult is open'}
            </Text>
            <Text className="text-sm text-ink">Tap to open it with {openConsult.doctor_name ?? 'your doctor'}.</Text>
          </Pressable>
        )}

        {isPatient && !openConsult && (
          <Pressable
            onPress={() => router.push('/symptoms')}
            className="min-h-[64px] gap-1 rounded-2xl bg-primary p-4 active:bg-primary-pressed"
          >
            <Text className="text-lg font-semibold text-white">Not feeling well?</Text>
            <Text className="text-white">Talk to a doctor nearby</Text>
          </Pressable>
        )}

        <View className="rounded-2xl border border-line bg-card p-4">
          <Text className="text-sm text-muted">In an emergency, call 999.</Text>
        </View>
      </ScrollView>
    </SafeAreaView>
  );
}
