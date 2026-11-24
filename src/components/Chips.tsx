import { Pressable, View } from 'react-native';
import { Text } from '@/components/Text';

type Props<T extends string> = {
  label: string;
  options: readonly { value: T; label: string }[];
  value: T | null;
  onChange: (next: T | null) => void;
};

// Single-choice picker shown as pills. Tapping the selected pill clears it.
export function Chips<T extends string>({ label, options, value, onChange }: Props<T>) {
  return (
    <View className="gap-1.5">
      <Text className="text-sm font-medium text-ink">{label}</Text>
      <View className="flex-row flex-wrap gap-2">
        {options.map((o) => {
          const selected = value === o.value;
          return (
            <Pressable
              key={o.value}
              onPress={() => onChange(selected ? null : o.value)}
              className={`min-h-[44px] min-w-[56px] items-center justify-center rounded-field border-[1.5px] px-4 ${
                selected ? 'border-primary bg-primary-light' : 'border-line bg-card'
              }`}
            >
              <Text className={selected ? 'font-semibold text-primary' : 'text-ink'}>{o.label}</Text>
            </Pressable>
          );
        })}
      </View>
    </View>
  );
}
