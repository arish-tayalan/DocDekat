import '../global.css'; // loads Tailwind styles for NativeWind
import {
  Nunito_400Regular,
  Nunito_600SemiBold,
  Nunito_700Bold,
  Nunito_800ExtraBold,
  Nunito_900Black,
} from '@expo-google-fonts/nunito';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { useFonts } from 'expo-font';
import { Stack } from 'expo-router';
import * as SplashScreen from 'expo-splash-screen';
import { StatusBar } from 'expo-status-bar';
import { useEffect } from 'react';
import { View } from 'react-native';

import { Logo } from '@/components/Logo';
import { SkeletonBar } from '@/components/Skeleton';
import { AuthProvider, useAuth } from '@/lib/auth';
import { ThemeProvider, useTheme } from '@/theme/ThemeProvider';

// Keep the splash screen up until the fonts are ready, so text never flashes in the wrong font.
SplashScreen.preventAutoHideAsync().catch(() => {});

// Decides which screens are reachable: logged-out users only see (auth),
// logged-in users only see (app). Expo Router redirects automatically.
//
// IMPORTANT: the <Stack> must stay mounted at all times. If we swapped it for a loading screen
// while loading, Expo Router would lose its navigation state and tabs could break
// ("REMOVE_ROUTES ... not handled by any navigator"). So the loading screen is drawn on top instead.
function RootStack() {
  const { session, loading } = useAuth();
  const { c, scheme } = useTheme();

  return (
    <View className="flex-1 bg-bg">
      {/* Dark icons on light pages, light icons on dark pages (Home and Login override this for their banner) */}
      <StatusBar style={scheme === 'dark' ? 'light' : 'dark'} />
      <Stack screenOptions={{ headerShown: false, contentStyle: { backgroundColor: c.bg } }}>
        <Stack.Protected guard={!!session}>
          <Stack.Screen name="(app)" />
        </Stack.Protected>
        <Stack.Protected guard={!session}>
          <Stack.Screen name="(auth)" />
        </Stack.Protected>
      </Stack>

      {loading && (
        <View className="absolute inset-0 items-center justify-center gap-4 bg-bg">
          <Logo size={72} />
          <SkeletonBar width={140} height={12} />
        </View>
      )}
    </View>
  );
}

const queryClient = new QueryClient();

export default function RootLayout() {
  const [fontsLoaded, fontError] = useFonts({
    Nunito_400Regular,
    Nunito_600SemiBold,
    Nunito_700Bold,
    Nunito_800ExtraBold,
    Nunito_900Black,
  });
  const ready = fontsLoaded || !!fontError; // if a font fails, carry on with the system font

  useEffect(() => {
    if (ready) SplashScreen.hideAsync().catch(() => {});
  }, [ready]);

  if (!ready) return null;

  return (
    <ThemeProvider>
      <QueryClientProvider client={queryClient}>
        <AuthProvider>
          <RootStack />
        </AuthProvider>
      </QueryClientProvider>
    </ThemeProvider>
  );
}
