import { Ionicons } from '@expo/vector-icons';
import { Tabs } from 'expo-router';

import { useAuth, type Role } from '@/lib/auth';

type IconName = React.ComponentProps<typeof Ionicons>['name'];

const TABS: { name: string; title: string; icon: IconName; roles: Role[] }[] = [
  { name: 'home', title: 'Home', icon: 'home-outline', roles: ['patient', 'doctor', 'admin'] },
  { name: 'clinic', title: 'Clinic', icon: 'medkit-outline', roles: ['doctor'] },
  { name: 'visits', title: 'Visits', icon: 'calendar-outline', roles: ['patient'] },
  { name: 'records', title: 'Records', icon: 'document-text-outline', roles: ['patient'] },
  { name: 'profile', title: 'Profile', icon: 'person-outline', roles: ['patient', 'doctor', 'admin'] },
];

// Bottom tab bar. Each role only sees its own tabs (href: null hides a tab).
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
      {TABS.map((t) => (
        <Tabs.Screen
          key={t.name}
          name={t.name}
          options={{
            title: t.title,
            href: t.roles.includes(role) ? undefined : null,
            tabBarIcon: ({ color, size }) => <Ionicons name={t.icon} size={size} color={color as string} />,
          }}
        />
      ))}
    </Tabs>
  );
}
