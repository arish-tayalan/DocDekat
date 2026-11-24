import { Ionicons } from '@expo/vector-icons';
import { View } from 'react-native';

import { Button } from '@/components/Button';
import { Icon } from '@/components/Icon';
import { Text } from '@/components/Text';

type Props = {
  icon: React.ComponentProps<typeof Ionicons>['name'];
  title: string;
  text: string;
  actionLabel?: string;
  onAction?: () => void;
};

// Friendly "nothing here yet" card: a small icon, one sentence, and a button for what to do next.
export function EmptyState({ icon, title, text, actionLabel, onAction }: Props) {
  return (
    <View className="items-center gap-3 rounded-card border-[1.5px] border-line bg-card px-6 py-8">
      <View className="h-14 w-14 items-center justify-center rounded-full bg-primary-light">
        <Icon name={icon} size={26} />
      </View>
      <Text className="text-center text-lg font-extrabold text-ink">{title}</Text>
      <Text className="text-center text-muted">{text}</Text>
      {actionLabel && onAction && (
        <View className="mt-1 self-stretch">
          <Button title={actionLabel} onPress={onAction} />
        </View>
      )}
    </View>
  );
}
