import { Pressable, View } from 'react-native';

import { Icon } from '@/components/Icon';
import { Text } from '@/components/Text';
import { useTheme, type ThemePref } from '@/theme/ThemeProvider';

const OPTIONS: { value: ThemePref; label: string; icon: React.ComponentProps<typeof Icon>['name'] }[] = [
  { value: 'system', label: 'System', icon: 'phone-portrait-outline' },
  { value: 'light', label: 'Light', icon: 'sunny-outline' },
  { value: 'dark', label: 'Dark', icon: 'moon-outline' },
];

// Profile > Appearance. "System" follows the phone's own light/dark setting. The choice is remembered on this device.
export function AppearanceSection() {
  const { pref, setPref } = useTheme();
  return (
    <View className="gap-3 rounded-card border-[1.5px] border-line bg-card p-4">
      <View>
        <Text className="font-extrabold text-ink">Appearance</Text>
        <Text className="mt-0.5 text-xs text-muted">System follows your phone's light or dark setting.</Text>
      </View>
      <View accessibilityRole="radiogroup" className="flex-row gap-2">
        {OPTIONS.map((o) => {
          const selected = pref === o.value;
          return (
            <Pressable
              key={o.value}
              onPress={() => setPref(o.value)}
              accessibilityRole="radio"
              accessibilityState={{ selected }}
              accessibilityLabel={o.label}
              className={`min-h-[48px] flex-1 flex-row items-center justify-center gap-1.5 rounded-full border-[1.5px] px-2 ${
                selected ? 'border-primary bg-primary-light' : 'border-line bg-card'
              }`}
            >
              <Icon name={o.icon} size={18} tone={selected ? 'primary' : 'muted'} />
              <Text className={selected ? 'font-extrabold text-primary' : 'font-semibold text-ink'}>{o.label}</Text>
            </Pressable>
          );
        })}
      </View>
    </View>
  );
}
