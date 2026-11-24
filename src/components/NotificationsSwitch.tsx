import { useState } from 'react';
import { View } from 'react-native';
import { AppSwitch } from '@/components/AppSwitch';
import { Text } from '@/components/Text';

import { pushSupported, pushUnavailableReason, usePushEnabled, useSetPushEnabled } from '@/lib/push';

// Profile: turn push notifications on or off. Notifications never contain medical details.
export function NotificationsSwitch({ userId }: { userId: string }) {
  const enabled = usePushEnabled(userId);
  const set = useSetPushEnabled();
  const [message, setMessage] = useState<string | null>(null);

  const on = enabled.data ?? true;
  const unavailable = !pushSupported ? pushUnavailableReason() : null;

  async function change(next: boolean) {
    setMessage(null);
    try {
      const r = await set.mutateAsync(next);
      if (!r.ok) setMessage(r.message);
    } catch (e) {
      setMessage(e instanceof Error ? e.message : 'Could not change this setting.');
    }
  }

  return (
    <View className="gap-2 rounded-card border-[1.5px] border-line bg-card p-4">
      <View className="flex-row items-center gap-3">
        <View className="flex-1">
          <Text className="font-semibold text-ink">Notifications</Text>
          <Text className="mt-0.5 text-xs text-muted">
            New requests, replies, documents and follow-ups. They never show symptoms, messages or diagnoses.
          </Text>
        </View>
        <AppSwitch
          value={on}
          disabled={!!unavailable || set.isPending || enabled.isLoading}
          onValueChange={change}
        />
      </View>
      {unavailable && <Text className="text-xs text-muted">{unavailable}</Text>}
      {message && <Text className="text-sm text-danger">{message}</Text>}
    </View>
  );
}
