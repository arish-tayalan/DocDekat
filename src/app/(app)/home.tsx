import { Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { useAuth } from '@/lib/auth';

// Temporary Home. The real Home / Doctor dashboard come in later steps.
export default function Home() {
  const { profile } = useAuth();

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg px-6 pt-6">
      <Text className="text-2xl font-bold text-ink">
        Hello{profile?.full_name ? `, ${profile.full_name}` : ''}
      </Text>
      <Text className="mt-1 text-muted">Prototype with sample data only.</Text>

      <View className="mt-auto mb-4 rounded-2xl border border-line bg-card p-4">
        <Text className="text-sm text-muted">In an emergency, call 999.</Text>
      </View>
    </SafeAreaView>
  );
}
