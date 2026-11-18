import { ActivityIndicator, Pressable, Text } from 'react-native';

type Props = {
  title: string;
  onPress: () => void;
  loading?: boolean;
  variant?: 'primary' | 'secondary';
};

export function Button({ title, onPress, loading, variant = 'primary' }: Props) {
  const primary = variant === 'primary';
  return (
    <Pressable
      onPress={onPress}
      disabled={loading}
      className={`min-h-[48px] items-center justify-center rounded-xl px-4 ${
        primary ? 'bg-primary active:bg-primary-pressed' : 'border border-line bg-card'
      } ${loading ? 'opacity-60' : ''}`}
    >
      {loading ? (
        <ActivityIndicator color={primary ? '#fff' : '#0F766E'} />
      ) : (
        <Text className={`font-semibold ${primary ? 'text-white' : 'text-primary'}`}>{title}</Text>
      )}
    </Pressable>
  );
}
