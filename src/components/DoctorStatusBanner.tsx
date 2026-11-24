import { Link } from 'expo-router';
import { View, Pressable } from 'react-native';
import { Text } from '@/components/Text';

import type { DoctorSelf } from '@/lib/doctor';
import { Icon } from '@/components/Icon';

type Props = { doctor: DoctorSelf | null | undefined; showLink?: boolean };

// Tells a doctor where they stand: no clinic details yet, waiting for verification, or live.
export function DoctorStatusBanner({ doctor, showLink = true }: Props) {
  if (doctor === undefined) return null; // still loading

  if (doctor === null) {
    return (
      <View className="gap-1 rounded-card border-[1.5px] border-line bg-primary-light p-4">
        <View className="flex-row items-center gap-2">
          <Icon name="medkit-outline" size={20} tone="icon" />
          <Text className="font-semibold text-primary">Set up your clinic</Text>
        </View>
        <Text className="text-sm text-ink">
          Add your MMC number, specialty and clinic location so patients can find you once you are verified.
        </Text>
        {showLink && (
          <Link href="/clinic" asChild>
            <Pressable accessibilityRole="link" className="min-h-[44px] justify-center">
              <Text className="font-extrabold text-primary">Add clinic details</Text>
            </Pressable>
          </Link>
        )}
      </View>
    );
  }

  if (!doctor.verified) {
    return (
      <View className="gap-1 rounded-card border-[1.5px] border-line bg-gold-bg p-4">
        <View className="flex-row items-center gap-2">
          <Icon name="time-outline" size={20} tone="gold-fg" />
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
    <View className="flex-row items-center gap-2 rounded-card border-[1.5px] border-line bg-primary-light p-4">
      <Icon name="checkmark-circle" size={20} tone="icon" />
      <Text className="flex-1 font-semibold text-primary">
        Verified {doctor.is_online ? '· Online and visible to patients' : '· Offline'}
      </Text>
    </View>
  );
}
