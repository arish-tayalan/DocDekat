import { Ionicons } from '@expo/vector-icons';
import { Tabs } from 'expo-router';

import { useAuth, type Role } from '@/lib/auth';

type IconName = React.ComponentProps<typeof Ionicons>['name'];

const TABS: { name: string; title: string; icon: IconName; roles: Role[] }[] = [
  { name: 'home', title: 'Home', icon: 'home-outline', roles: ['patient', 'doctor', 'admin'] },
  { name: 'clinic', title: 'Clinic', icon: 'medkit-outline', roles: ['doctor'] },
  { name: 'visits', title: 'Visits', icon: 'calendar-outline', roles: ['patient'] },
  { name: 'records', title: 'Records', icon: 'document-text-outline', roles: ['patient'] },
  { name: 'my-profile', title: 'Profile', icon: 'person-outline', roles: ['patient', 'doctor', 'admin'] },
];

// Open on Home when the URL does not say otherwise. Without this, refreshing the browser on another tab
// (e.g. /clinic) builds the tab list in a different order and logs ROUTE_NAMES_CHANGED in dev.
export const unstable_settings = { initialRouteName: 'home' };

// Bottom tab bar. Each role only sees its own tabs.
// KEEP THIS ORDER IN STEP WITH EXPO ROUTER'S: it sorts tab routes by name length (ties alphabetical),
// so 'my-profile' (not 'profile') keeps Profile last. A different order logs ROUTE_NAMES_CHANGED in dev.
export default function AppLayout() {
  const { profile } = useAuth();
  const role = profile?.role ?? 'patient';

  return (
    <Tabs
      screenOptions={{
        headerShown: false,
        tabBarActiveTintColor: '#0F766E',
        tabBarInactiveTintColor: '#4B5B57',
        tabBarStyle: { backgroundColor: '#FFFFFF', borderTopColor: '#CBD5D2' },
      }}
    >
      {TABS.map((t) => {
        const hidden = !t.roles.includes(role);
        return (
          <Tabs.Screen
            key={t.name}
            name={t.name}
            options={{
              title: t.title,
              // Hide with styling, NOT href: null. href: null removes the route, so the list of
              // routes changes when the role loads and React Navigation warns ROUTE_NAMES_CHANGED.
              tabBarButton: hidden ? () => null : undefined,
              tabBarItemStyle: hidden ? { display: 'none' } : undefined,
              tabBarIcon: ({ color, size }) => <Ionicons name={t.icon} size={size} color={color as string} />,
            }}
          />
        );
      })}
    </Tabs>
  );
}
