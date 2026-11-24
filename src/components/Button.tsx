import { ActivityIndicator, Pressable } from 'react-native';

import { Text } from '@/components/Text';
import { useTheme } from '@/theme/ThemeProvider';

type Props = {
  title: string;
  onPress: () => void;
  loading?: boolean;
  variant?: 'primary' | 'secondary';
};

// Pill-shaped. Primary = amber (the main action on a screen). Secondary = outlined.
export function Button({ title, onPress, loading, variant = 'primary' }: Props) {
  const { c } = useTheme();
  const primary = variant === 'primary';
  return (
    <Pressable
      onPress={onPress}
      disabled={loading}
      accessibilityRole="button"
      accessibilityLabel={title}
      className={`min-h-[48px] items-center justify-center rounded-full px-5 ${
        primary ? 'bg-accent active:bg-accent-pressed' : 'border-[1.5px] border-line bg-card active:bg-primary-light'
      } ${loading ? 'opacity-60' : ''}`}
    >
      {loading ? (
        <ActivityIndicator color={primary ? c['accent-ink'] : c.primary} />
      ) : (
        <Text className={`font-extrabold ${primary ? 'text-accent-ink' : 'text-primary'}`}>{title}</Text>
      )}
    </Pressable>
  );
}
