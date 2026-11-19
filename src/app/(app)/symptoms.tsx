import { Ionicons } from '@expo/vector-icons';
import { useRouter } from 'expo-router';
import { useState } from 'react';
import { ActivityIndicator, KeyboardAvoidingView, Platform, ScrollView, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { Chips } from '@/components/Chips';
import { TextField } from '@/components/TextField';
import { useAuth } from '@/lib/auth';
import {
  consultHref,
  DURATION_OPTIONS,
  MODE_OPTIONS,
  useMyOpenConsult,
  type ConsultDuration,
  type ConsultMode,
} from '@/lib/consults';
import { isHealthReady, useHealth } from '@/lib/health';

export default function Symptoms() {
  const router = useRouter();
  const { session } = useAuth();
  const userId = session?.user.id;

  const health = useHealth(userId);
  const open = useMyOpenConsult(userId);

  const [symptoms, setSymptoms] = useState('');
  const [duration, setDuration] = useState<ConsultDuration | null>(null);
  const [mode, setMode] = useState<ConsultMode | null>('chat');
  const [error, setError] = useState<string | null>(null);

  const ready = isHealthReady(health.data);
  const loading = health.isLoading || open.isLoading;

  function onFind() {
    setError(null);
    if (symptoms.trim().length < 3) return setError('Please describe how you are feeling.');
    if (!duration) return setError('Please choose how long you have felt unwell.');
    if (!mode) return setError('Please choose how you want to consult.');
    router.push({ pathname: '/doctors', params: { symptoms: symptoms.trim(), duration, mode } });
  }

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <KeyboardAvoidingView className="flex-1" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
        <ScrollView contentContainerClassName="gap-4 px-6 pb-10 pt-6" keyboardShouldPersistTaps="handled">
          <View>
            <Text className="text-2xl font-bold text-ink">How are you feeling?</Text>
            <Text className="mt-1 text-muted">Tell us a little, then we find doctors near you.</Text>
          </View>

          {/* Always visible on this screen. */}
          <View className="flex-row gap-3 rounded-2xl border border-line bg-bronze-bg p-4">
            <Ionicons name="warning-outline" size={22} color="#7A3B1D" />
            <Text className="flex-1 text-sm text-bronze-fg">
              Chest pain, trouble breathing, heavy bleeding, a stroke or a serious injury? Do not wait: call 999 now.
            </Text>
          </View>

          {loading && <ActivityIndicator color="#0F766E" />}

          {open.data && (
            <View className="gap-2 rounded-2xl border border-primary bg-primary-light p-4">
              <Text className="font-semibold text-primary">You already have an open consult</Text>
              <Text className="text-sm text-ink">Finish or cancel it before starting a new one.</Text>
              <Button title="Open my consult" onPress={() => router.push(consultHref(open.data!.id))} />
            </View>
          )}

          {!loading && !ready && (
            <View className="gap-2 rounded-2xl border border-line bg-card p-4">
              <Text className="font-semibold text-ink">One quick thing first</Text>
              <Text className="text-sm text-muted">
                Before you talk to a doctor we need your age, sex and allergies (or "no known allergies"). It takes a
                minute and keeps the advice safe.
              </Text>
              <Button title="Complete my health profile" onPress={() => router.push('/profile')} />
            </View>
          )}

          {!loading && ready && !open.data && (
            <>
              <TextField
                label="Describe your symptoms *"
                value={symptoms}
                onChangeText={setSymptoms}
                placeholder="e.g. Fever and sore throat since last night"
                multiline
                numberOfLines={4}
                textAlignVertical="top"
                maxLength={1000}
                className="min-h-[110px] py-3"
              />
              <Chips label="How long? *" options={DURATION_OPTIONS} value={duration} onChange={setDuration} />
              <Chips label="How do you want to consult? *" options={MODE_OPTIONS} value={mode} onChange={setMode} />

              {error && <Text className="text-red-700">{error}</Text>}
              <Button title="Find doctors near me" onPress={onFind} />
            </>
          )}

          <Button title="Back" variant="secondary" onPress={() => router.back()} />
          <Text className="text-center text-xs text-muted">Sample data only. In an emergency, call 999.</Text>
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}
