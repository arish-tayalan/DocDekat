import { Pressable, View } from 'react-native';
import { Text } from '@/components/Text';
import { Icon } from '@/components/Icon';

type Props = {
  label: string;
  checked: boolean;
  onChange: (next: boolean) => void;
};

// Whole row is tappable (44px+). Checked = teal box with a white tick.
export function Checkbox({ label, checked, onChange }: Props) {
  return (
    <Pressable
      onPress={() => onChange(!checked)}
      accessibilityRole="checkbox"
      accessibilityState={{ checked }}
      className={`min-h-[52px] flex-row items-center gap-3 rounded-card border-[1.5px] px-4 ${
        checked ? 'border-primary bg-primary-light' : 'border-line bg-card'
      }`}
    >
      <View
        className={`h-6 w-6 items-center justify-center rounded-md border-2 ${
          checked ? 'border-primary bg-primary' : 'border-muted bg-card'
        }`}
      >
        {checked && <Icon name="checkmark" size={18} tone="bg" />}
      </View>
      <Text className="flex-1 font-semibold text-ink">{label}</Text>
    </Pressable>
  );
}
