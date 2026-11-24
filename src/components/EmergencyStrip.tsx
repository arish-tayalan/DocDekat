import { View } from 'react-native';

import { Icon } from '@/components/Icon';
import { Text } from '@/components/Text';

// The emergency note (CLAUDE.md: keep it on Home and the symptoms screen). Cream in light mode, dark red in dark mode.
export function EmergencyStrip({ text = 'In an emergency, call 999.' }: { text?: string }) {
  return (
    <View
      accessibilityRole="alert"
      className="flex-row items-center gap-3 rounded-card border-[1.5px] border-line bg-alert-bg p-4"
    >
      <Icon name="warning-outline" size={22} tone="alert-ink" />
      <Text className="flex-1 text-sm font-semibold text-alert-ink">{text}</Text>
    </View>
  );
}
