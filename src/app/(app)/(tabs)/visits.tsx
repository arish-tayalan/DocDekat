import { Text } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

export default function Visits() {
  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg px-6 pt-6">
      <Text className="text-2xl font-bold text-ink">My visits</Text>
      <Text className="mt-1 text-muted">Coming soon.</Text>
    </SafeAreaView>
  );
}
