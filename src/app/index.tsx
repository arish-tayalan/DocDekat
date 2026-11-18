import { useState } from 'react';
import { Pressable, Text, View } from 'react-native';

export default function Home() {
  const [status, setStatus] = useState<string>('Not tested yet');

  // Temporary check for build step 1. Loaded on demand so the app still opens
  // even if .env is not filled in yet.
  async function testSupabase() {
    try {
      const { supabase } = await import('@/lib/supabase');
      const { error } = await supabase.auth.getSession();
      setStatus(error ? `Error: ${error.message}` : 'Connected to Supabase');
    } catch (e) {
      setStatus(e instanceof Error ? e.message : 'Unknown error');
    }
  }

  return (
    <View className="flex-1 items-center justify-center bg-bg px-6">
      <View className="w-full rounded-2xl border border-line bg-card p-6">
        <Text className="text-2xl font-bold text-ink">DocDekat</Text>
        <Text className="mt-1 text-muted">Prototype with sample data only.</Text>

        <Pressable
          onPress={testSupabase}
          className="mt-6 min-h-[44px] items-center justify-center rounded-xl bg-primary active:bg-primary-pressed"
        >
          <Text className="font-semibold text-white">Test Supabase connection</Text>
        </Pressable>
        <Text className="mt-3 text-muted">{status}</Text>

        <Text className="mt-6 text-sm text-muted">In an emergency, call 999.</Text>
      </View>
    </View>
  );
}
