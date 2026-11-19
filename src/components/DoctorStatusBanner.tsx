import { Ionicons } from '@expo/vector-icons';
import { Link } from 'expo-router';
import { Text, View } from 'react-native';

import type { DoctorSelf } from '@/lib/doctor';

type Props = { doctor: DoctorSelf | null | undefined; showLink?: boolean };

// Tells a doctor where they stand: no clinic details yet, waiting for verification, or live.
export function DoctorStatusBanner({ doctor, showLink = true }: Props) {
  if (doctor === undefined) return null; // still loading

  if (doctor === null) {
    return (
      <View className="gap-1 rounded-2xl border border-line bg-primary-light p-4">
        <View className="flex-row items-center gap-2">
          <Ionicons name="medkit-outline" size={20} color="#0F766E" />
          <Text className="font-semibold text-primary">Set up your clinic</Text>
        </View>
        <Text className="text-sm text-ink">
          Add your MMC number, specialty and clinic location so patients can find you once you are verified.
        </Text>
        {showLink && (
          <Link href="/clinic" className="mt-1 font-semibold text-primary">
            Add clinic details
          </Link>
        )}
      </View>
    );
  }

  if (!doctor.verified) {
    return (
      <View className="gap-1 rounded-2xl border border-line bg-gold-bg p-4">
        <View className="flex-row items-center gap-2">
          <Ionicons name="time-outline" size={20} color="#8A4A0B" />
          <Text className="font-semibold text-gold-fg">Pending verification</Text>
        </View>
        <Text className="text-sm text-ink">
          We are checking your MMC number. Patients cannot see you or send requests until you are verified, and
          you cannot go online yet.
        </Text>
      </View>
    );
  }

  return (
    <View className="flex-row items-center gap-2 rounded-2xl border border-line bg-primary-light p-4">
      <Ionicons name="checkmark-circle" size={20} color="#0F766E" />
      <Text className="flex-1 font-semibold text-primary">
        Verified {doctor.is_online ? '· Online and visible to patients' : '· Offline'}
      </Text>
    </View>
  );
}
