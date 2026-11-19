import { Ionicons } from '@expo/vector-icons';
import { Text, View } from 'react-native';

import type { NearbyDoctor } from '@/lib/nearby';

const TIER_STYLE = {
  Gold: { box: 'bg-gold-bg', text: 'text-gold-fg' },
  Silver: { box: 'bg-silver-bg', text: 'text-silver-fg' },
  Bronze: { box: 'bg-bronze-bg', text: 'text-bronze-fg' },
} as const;

export function TierBadge({ tier }: { tier: NearbyDoctor['tier'] }) {
  const s = TIER_STYLE[tier] ?? TIER_STYLE.Bronze;
  return (
    <View className={`rounded-full px-2.5 py-1 ${s.box}`}>
      <Text className={`text-xs font-semibold ${s.text}`}>{tier}</Text>
    </View>
  );
}

// One doctor in the nearby list. "Start consult" arrives in step 6.
export function DoctorCard({ doctor, onStart }: { doctor: NearbyDoctor; onStart?: () => void }) {
  const reply =
    doctor.avg_reply_minutes != null ? `~${Math.round(doctor.avg_reply_minutes)} min reply` : 'Reply time n/a';
  return (
    <View className="gap-2 rounded-2xl border border-line bg-card p-4">
      <View className="flex-row items-start justify-between gap-2">
        <View className="flex-1">
          <Text className="text-base font-semibold text-ink">{doctor.full_name ?? 'Doctor'}</Text>
          <Text className="text-sm text-muted">{doctor.specialty ?? 'General'}</Text>
        </View>
        <TierBadge tier={doctor.tier} />
      </View>

      <Text className="text-sm text-ink">{doctor.clinic_name}</Text>

      <View className="flex-row flex-wrap items-center gap-x-4 gap-y-1">
        <View className="flex-row items-center gap-1">
          <Ionicons name="location-outline" size={16} color="#4B5B57" />
          <Text className="text-sm text-muted">
            {doctor.distance_km != null ? `${doctor.distance_km} km` : 'Distance n/a'}
          </Text>
        </View>
        <View className="flex-row items-center gap-1">
          <Ionicons name="time-outline" size={16} color="#4B5B57" />
          <Text className="text-sm text-muted">{reply}</Text>
        </View>
        <View className="flex-row items-center gap-1">
          <Ionicons name="star" size={16} color="#8A4A0B" />
          <Text className="text-sm text-muted">{doctor.rating != null ? doctor.rating.toFixed(1) : 'New'}</Text>
        </View>
      </View>

      {doctor.is_sample && <Text className="text-xs text-muted">Sample doctor (not a real person)</Text>}

      {onStart && (
        <Text onPress={onStart} className="mt-1 py-2 font-semibold text-primary">
          Start consult
        </Text>
      )}
    </View>
  );
}
