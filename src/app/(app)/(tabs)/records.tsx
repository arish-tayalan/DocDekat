import { Text } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

export default function Records() {
  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg px-6 pt-6">
      <Text className="text-2xl font-bold text-ink">Records</Text>
      <Text className="mt-1 text-muted">Coming soon.</Text>
    </SafeAreaView>
  );
}
