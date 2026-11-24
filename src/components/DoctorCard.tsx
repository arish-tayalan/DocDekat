import { ActivityIndicator, Pressable, View } from 'react-native';
import { Text } from '@/components/Text';
import { Icon } from '@/components/Icon';
import { ratingText } from '@/lib/feedback';
import type { NearbyDoctor } from '@/lib/nearby';
import { useTheme } from '@/theme/ThemeProvider';

const TIER_STYLE = {
  Gold: { box: 'bg-gold-bg', text: 'text-gold-fg', tone: 'gold-fg' },
  Silver: { box: 'bg-silver-bg', text: 'text-silver-fg', tone: 'silver-fg' },
  Bronze: { box: 'bg-bronze-bg', text: 'text-bronze-fg', tone: 'bronze-fg' },
} as const;

// "New" replaces the tier until a doctor has enough consults and ratings (so nobody is ranked on one rating).
export function TierBadge({ tier, provisional }: { tier: NearbyDoctor['tier']; provisional?: boolean }) {
  if (provisional) {
    return (
      <View className="rounded-full bg-primary-light px-2.5 py-1">
        <Text className="text-xs font-extrabold text-primary">New</Text>
      </View>
    );
  }
  const s = TIER_STYLE[tier] ?? TIER_STYLE.Bronze;
  return (
    <View className={`flex-row items-center gap-1 rounded-full px-2.5 py-1 ${s.box}`}>
      <Icon name="medal" size={13} tone={s.tone} />
      <Text className={`text-xs font-extrabold ${s.text}`}>{tier}</Text>
    </View>
  );
}

// Initials in a circle with a gold ring (and a green dot when the person is online).
export function Avatar({ name, online, size = 48 }: { name?: string | null; online?: boolean; size?: number }) {
  const words = (name ?? '').replace(/^dr\.?\s+/i, '').split(/\s+/).filter(Boolean);
  const initials = (words[0]?.[0] ?? 'D') + (words.length > 1 ? words[words.length - 1][0] : '');
  return (
    <View style={{ width: size, height: size }}>
      <View
        style={{ width: size, height: size, borderRadius: size / 2 }}
        className="items-center justify-center border-2 border-ring bg-primary-light"
      >
        <Text className="font-extrabold text-primary">{initials.toUpperCase()}</Text>
      </View>
      {online && (
        <View className="absolute bottom-0 right-0 h-3.5 w-3.5 rounded-full border-2 border-card bg-online" />
      )}
    </View>
  );
}

// One doctor in the nearby list, with a "Start consult" button when the symptoms are known.
export function DoctorCard({
  doctor,
  onStart,
  starting,
}: {
  doctor: NearbyDoctor;
  onStart?: () => void;
  starting?: boolean;
}) {
  const { c } = useTheme();
  const reply =
    doctor.avg_reply_minutes != null ? `~${Math.round(doctor.avg_reply_minutes)} min reply` : 'Reply time n/a';
  return (
    <View className="gap-2 rounded-card border-[1.5px] border-line bg-card p-4">
      <View className="flex-row items-start gap-3">
        <Avatar name={doctor.full_name} online />
        <View className="flex-1">
          <Text className="text-base font-extrabold text-ink">{doctor.full_name ?? 'Doctor'}</Text>
          <Text className="text-sm text-muted">{doctor.specialty ?? 'General'}</Text>
        </View>
        <TierBadge tier={doctor.tier} provisional={doctor.tier_provisional} />
      </View>

      <Text className="text-sm text-ink">{doctor.clinic_name}</Text>

      <View className="flex-row flex-wrap items-center gap-x-4 gap-y-1">
        <View className="flex-row items-center gap-1">
          <Icon name="location-outline" size={16} tone="muted" />
          <Text className="text-sm text-muted">
            {doctor.distance_km != null ? `${doctor.distance_km} km` : 'Distance n/a'}
          </Text>
        </View>
        <View className="flex-row items-center gap-1">
          <Icon name="time-outline" size={16} tone="muted" />
          <Text className="text-sm text-muted">{reply}</Text>
        </View>
        <View className="flex-row items-center gap-1">
          <Icon name="star" size={16} tone="gold-fg" />
          <Text className="text-sm text-muted">{ratingText(doctor.rating, doctor.rating_count)}</Text>
        </View>
      </View>

      {doctor.is_sample && <Text className="text-xs text-muted">Sample doctor (not a real person)</Text>}

      {onStart && (
        <Pressable
          onPress={onStart}
          disabled={starting}
          className={`mt-1 min-h-[48px] items-center justify-center rounded-full bg-accent px-4 active:bg-accent-pressed ${
            starting ? 'opacity-60' : ''
          }`}
        >
          {starting ? (
            <ActivityIndicator color={c['accent-ink']} />
          ) : (
            <Text className="font-extrabold text-accent-ink">Start consult</Text>
          )}
        </Pressable>
      )}
    </View>
  );
}
