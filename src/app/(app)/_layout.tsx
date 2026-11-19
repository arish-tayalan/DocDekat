import { Ionicons } from '@expo/vector-icons';
import { Tabs } from 'expo-router';

type IconName = React.ComponentProps<typeof Ionicons>['name'];

const TABS: { name: string; title: string; icon: IconName }[] = [
  { name: 'home', title: 'Home', icon: 'home-outline' },
  { name: 'visits', title: 'Visits', icon: 'calendar-outline' },
  { name: 'records', title: 'Records', icon: 'document-text-outline' },
  { name: 'profile', title: 'Profile', icon: 'person-outline' },
];

// Bottom tab bar for logged-in users.
export default function AppLayout() {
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
            tabBarIcon: ({ color, size }) => <Ionicons name={t.icon} size={size} color={color as string} />,
          }}
        />
      ))}
    </Tabs>
  );
}
