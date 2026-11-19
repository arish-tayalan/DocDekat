import { Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { DoctorStatusBanner } from '@/components/DoctorStatusBanner';
import { useAuth } from '@/lib/auth';
import { useMyDoctor } from '@/lib/doctor';

// Temporary Home. The real Home / Doctor dashboard come in later steps.
export default function Home() {
  const { profile, session } = useAuth();
  const isDoctor = profile?.role === 'doctor';
  const doctor = useMyDoctor(session?.user.id, isDoctor);

  return (
    <SafeAreaView edges={['top']} className="flex-1 gap-4 bg-bg px-6 pt-6">
      <View>
        <Text className="text-2xl font-bold text-ink">
          Hello{profile?.full_name ? `, ${profile.full_name}` : ''}
        </Text>
        <Text className="mt-1 text-muted">Prototype with sample data only.</Text>
      </View>

      {isDoctor && !doctor.isLoading && <DoctorStatusBanner doctor={doctor.data} />}

      <View className="mt-auto mb-4 rounded-2xl border border-line bg-card p-4">
        <Text className="text-sm text-muted">In an emergency, call 999.</Text>
      </View>
    </SafeAreaView>
  );
}
