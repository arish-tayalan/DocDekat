import { Text, View } from 'react-native';

import { Button } from '@/components/Button';
import { useAuth } from '@/lib/auth';

// Temporary landing screen for step 2. The real Home / Doctor dashboard come later.
export default function Home() {
  const { profile, session, signOut } = useAuth();

  return (
    <View className="flex-1 justify-center gap-4 bg-bg px-6">
      <View className="rounded-2xl border border-line bg-card p-6">
        <Text className="text-2xl font-bold text-ink">
          Hello{profile?.full_name ? `, ${profile.full_name}` : ''}
        </Text>
        <Text className="mt-1 text-muted">{session?.user.email}</Text>
        <Text className="mt-3 text-ink">
          Role: <Text className="font-semibold text-primary">{profile?.role ?? 'unknown'}</Text>
        </Text>
        {!profile && (
          <Text className="mt-2 text-xs text-red-700">
            Profile not found. Has the migration been pushed to Supabase?
          </Text>
        )}
      </View>

      <Button title="Log out" variant="secondary" onPress={signOut} />

      <Text className="text-center text-xs text-muted">In an emergency, call 999.</Text>
    </View>
  );
}
