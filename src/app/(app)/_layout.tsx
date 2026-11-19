import { Stack } from 'expo-router';

// Everything a logged-in user sees: the tab bar lives in (tabs); full screens that open
// on top of the tabs (like the nearby doctors list) sit beside it in this Stack.
export default function AppLayout() {
  return (
    <Stack screenOptions={{ headerShown: false }}>
      <Stack.Screen name="(tabs)" />
      <Stack.Screen name="symptoms" />
      <Stack.Screen name="doctors" />
      <Stack.Screen name="consult/[id]" />
      <Stack.Screen name="issue-record" />
    </Stack>
  );
}
