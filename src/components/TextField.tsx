import { View, type TextInputProps } from 'react-native';
import { Text, TextInput } from '@/components/Text';

type Props = TextInputProps & { label: string; className?: string };

export function TextField({ label, className, ...inputProps }: Props) {
  return (
    <View className="gap-1.5">
      <Text className="text-sm font-medium text-ink">{label}</Text>
      {/* className is merged, so extra classes (e.g. min-h) never remove the box styling */}
      <TextInput
        className={`min-h-[48px] rounded-field border-[1.5px] border-line bg-card px-4 text-ink ${className ?? ''}`}
        {...inputProps}
      />
    </View>
  );
}
