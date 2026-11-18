import { Text, TextInput, View, type TextInputProps } from 'react-native';

type Props = TextInputProps & { label: string };

export function TextField({ label, ...inputProps }: Props) {
  return (
    <View className="gap-1.5">
      <Text className="text-sm font-medium text-ink">{label}</Text>
      <TextInput
        placeholderTextColor="#4B5B57"
        className="min-h-[48px] rounded-xl border border-line bg-card px-4 text-ink"
        {...inputProps}
      />
    </View>
  );
}
