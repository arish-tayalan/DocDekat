import '../global.css'; // loads Tailwind styles for NativeWind
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { Stack } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { ActivityIndicator, View } from 'react-native';

import { AuthProvider, useAuth } from '@/lib/auth';

// Decides which screens are reachable: logged-out users only see (auth),
// logged-in users only see (app). Expo Router redirects automatically.
//
// IMPORTANT: the <Stack> must stay mounted at all times. If we swapped it for a spinner
// while loading, Expo Router would lose its navigation state and tabs could break
// ("REMOVE_ROUTES ... not handled by any navigator"). So the spinner is drawn on top instead.
function RootStack() {
  const { session, loading } = useAuth();

  return (
    <View className="flex-1 bg-bg">
      <Stack screenOptions={{ headerShown: false }}>
        <Stack.Protected guard={!!session}>
          <Stack.Screen name="(app)" />
        </Stack.Protected>
        <Stack.Protected guard={!session}>
          <Stack.Screen name="(auth)" />
        </Stack.Protected>
      </Stack>

      {loading && (
        <View className="absolute inset-0 items-center justify-center bg-bg">
          <ActivityIndicator color="#0F766E" />
        </View>
      )}
    </View>
  );
}

const queryClient = new QueryClient();

export default function RootLayout() {
  return (
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <StatusBar style="dark" />
        <RootStack />
      </AuthProvider>
    </QueryClientProvider>
  );
}
