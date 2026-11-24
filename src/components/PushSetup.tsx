import * as Notifications from 'expo-notifications';
import { useRouter } from 'expo-router';
import { useEffect } from 'react';
import { Platform } from 'react-native';

import { useAuth } from '@/lib/auth';
import { consultHref } from '@/lib/consults';
import { pushSupported, registerForPush, usePushEnabled } from '@/lib/push';

type PushData = { kind?: string | null; consult_id?: string | null };

// Renders nothing. While someone is logged in it (1) registers this phone for notifications, unless they
// switched them off, and (2) opens the right screen when a notification is tapped.
export function PushSetup() {
  const router = useRouter();
  const { session } = useAuth();
  const userId = session?.user.id;
  const enabled = usePushEnabled(userId);

  useEffect(() => {
    if (!pushSupported || !userId || enabled.data !== true) return;
    registerForPush(); // asks for permission the first time; a refusal is handled in Profile
  }, [userId, enabled.data]);

  useEffect(() => {
    if (Platform.OS === 'web') return;

    function open(data: PushData | undefined) {
      if (!data) return;
      if (data.kind === 'followup') router.push('/visits');
      else if (data.kind === 'document') router.push('/records');
      else if (data.consult_id) router.push(consultHref(data.consult_id));
    }

    // Tapped while the app was closed (cold start)
    Notifications.getLastNotificationResponseAsync().then((r) => {
      if (r) open(r.notification.request.content.data as PushData);
    });
    // Tapped while the app was open or in the background
    const sub = Notifications.addNotificationResponseReceivedListener((r) =>
      open(r.notification.request.content.data as PushData),
    );
    return () => sub.remove();
  }, [router]);

  return null;
}
