import { Stack } from 'expo-router';

import { PushSetup } from '@/components/PushSetup';

// Everything a logged-in user sees: the tab bar lives in (tabs); full screens that open
// on top of the tabs (symptoms, doctors, consult chat, issue-record, suggest-visit) sit beside it.
//
// IMPORTANT: do not list the screens here with <Stack.Screen name="..."> unless a screen needs its
// own options. Expo Router registers every file in this folder by itself, in its own sorted order.
// A hand-written list in a different order made the navigator's screen names disagree with the ones
// Expo Router builds when navigating, which logged "ROUTE_NAMES_CHANGED ... was not handled by any
// navigator" in development.
export default function AppLayout() {
  return (
    <>
      <PushSetup />
      <Stack screenOptions={{ headerShown: false }} />
    </>
  );
}
