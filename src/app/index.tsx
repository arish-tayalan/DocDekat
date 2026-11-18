import { Redirect } from 'expo-router';

import { useAuth } from '@/lib/auth';

// "/" is the entry point. Send people to the right place for their login state.
export default function Index() {
  const { session } = useAuth();
  return <Redirect href={session ? '/home' : '/login'} />;
}
