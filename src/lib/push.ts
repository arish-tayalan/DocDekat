import AsyncStorage from '@react-native-async-storage/async-storage';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import Constants, { ExecutionEnvironment } from 'expo-constants';
import * as Device from 'expo-device';
import * as Notifications from 'expo-notifications';
import { Platform } from 'react-native';

import { supabase } from '@/lib/supabase';

// Push needs a real phone running the installed DocDekat app. It does not work on the web version, on an
// emulator without Google Play, or inside Expo Go (Expo removed push from Expo Go).
export const pushSupported =
  Platform.OS !== 'web' && Device.isDevice && Constants.executionEnvironment !== ExecutionEnvironment.StoreClient;

export function pushUnavailableReason(): string | null {
  if (Platform.OS === 'web') return 'Notifications are not available in the web version.';
  if (Constants.executionEnvironment === ExecutionEnvironment.StoreClient) {
    return 'Notifications need the installed DocDekat app. They do not work inside Expo Go.';
  }
  if (!Device.isDevice) return 'Notifications need a real phone, not an emulator.';
  return null;
}

// ---- Foreground behaviour ----------------------------------------------------------------------
// While you are looking at a consult, a ping about that same consult would only be noise.
let activeConsultId: string | null = null;
export function setActiveConsult(id: string | null) {
  activeConsultId = id;
}

if (Platform.OS !== 'web') {
  Notifications.setNotificationHandler({
    handleNotification: async (n) => {
      const consultId = (n.request.content.data as { consult_id?: string | null } | undefined)?.consult_id;
      const quiet = !!consultId && consultId === activeConsultId;
      return { shouldShowBanner: !quiet, shouldShowList: !quiet, shouldPlaySound: !quiet, shouldSetBadge: false };
    },
  });
}

// Android sorts notifications into channels. New consult requests get the loudest one (sound + pop-up)
// because they expire in 5 minutes. The text of every notification is generic; see push_text() in the database.
async function setupChannels() {
  if (Platform.OS !== 'android') return;
  await Notifications.setNotificationChannelAsync('requests', {
    name: 'Consult requests',
    description: 'A patient is waiting for you. Requests expire in 5 minutes.',
    importance: Notifications.AndroidImportance.MAX,
    sound: 'default',
    vibrationPattern: [0, 300, 200, 300],
    lightColor: '#0F766E',
  });
  await Notifications.setNotificationChannelAsync('default', {
    name: 'Messages and updates',
    importance: Notifications.AndroidImportance.DEFAULT,
    sound: 'default',
  });
}

// ---- Registering this phone --------------------------------------------------------------------
const TOKEN_KEY = 'docdekat.pushToken';

export type PushResult = { ok: true } | { ok: false; reason: 'unsupported' | 'denied' | 'error'; message: string };

export async function registerForPush(): Promise<PushResult> {
  const why = pushUnavailableReason();
  if (!pushSupported || why) return { ok: false, reason: 'unsupported', message: why ?? 'Notifications are not available here.' };
  try {
    await setupChannels();
    let { status } = await Notifications.getPermissionsAsync();
    if (status !== 'granted') status = (await Notifications.requestPermissionsAsync()).status;
    if (status !== 'granted') {
      return {
        ok: false,
        reason: 'denied',
        message: "Notifications are blocked. Turn them on in your phone's Settings > Apps > DocDekat > Notifications.",
      };
    }
    const projectId = Constants.expoConfig?.extra?.eas?.projectId ?? Constants.easConfig?.projectId;
    const { data: token } = await Notifications.getExpoPushTokenAsync(projectId ? { projectId } : undefined);
    const { error } = await supabase.rpc('register_push_token', {
      p_token: token,
      p_platform: Platform.OS === 'ios' ? 'ios' : 'android',
    });
    if (error) throw new Error(error.message);
    await AsyncStorage.setItem(TOKEN_KEY, token);
    return { ok: true };
  } catch (e) {
    return { ok: false, reason: 'error', message: e instanceof Error ? e.message : 'Could not turn on notifications.' };
  }
}

// On log out, so the next person on this phone never gets your pings.
export async function unregisterPush(): Promise<void> {
  try {
    const token = await AsyncStorage.getItem(TOKEN_KEY);
    if (token) await supabase.rpc('unregister_push_token', { p_token: token });
    await AsyncStorage.removeItem(TOKEN_KEY);
  } catch {
    // best effort: the database also replaces a token when the phone logs in as someone else
  }
}

// ---- The on/off switch -------------------------------------------------------------------------
export function usePushEnabled(userId?: string) {
  return useQuery({
    queryKey: ['push_prefs', userId],
    enabled: !!userId,
    queryFn: async () => {
      const { data, error } = await supabase.from('push_prefs').select('enabled').maybeSingle();
      if (error) throw new Error(error.message);
      return data?.enabled ?? true; // on until the user says otherwise
    },
  });
}

export function useSetPushEnabled() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (enabled: boolean): Promise<PushResult> => {
      if (enabled) {
        const r = await registerForPush();
        // Not available / blocked: leave the preference as it was, so the switch does not lie.
        if (!r.ok && r.reason !== 'error') return r;
        const { error } = await supabase.rpc('set_push_enabled', { p_enabled: true });
        if (error) throw new Error(error.message);
        return r;
      }
      const { error } = await supabase.rpc('set_push_enabled', { p_enabled: false });
      if (error) throw new Error(error.message);
      await AsyncStorage.removeItem(TOKEN_KEY); // the database already forgot this phone's token
      return { ok: true };
    },
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['push_prefs'] }),
  });
}
