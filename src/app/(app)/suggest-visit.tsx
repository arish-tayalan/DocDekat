import { useLocalSearchParams, useRouter } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { KeyboardAvoidingView, Platform, ScrollView, View } from 'react-native';
import { Text } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { Chips } from '@/components/Chips';
import { TextField } from '@/components/TextField';
import { MODE_OPTIONS, type ConsultMode } from '@/lib/consults';
import { formatDobInput } from '@/lib/health';
import {
  dmyInDays,
  formatTimeInput,
  formatVisitTime,
  malaysiaTimeToIso,
  useProposeVisit,
  useReproposeVisit,
  useVisit,
} from '@/lib/visits';
import { SkeletonCard } from '@/components/Skeleton';

const DAY_CHIPS = [
  { value: '1', label: 'Tomorrow' },
  { value: '3', label: 'In 3 days' },
  { value: '7', label: 'In 1 week' },
] as const;
const TIME_CHIPS = [
  { value: '09:00', label: '9:00 am' },
  { value: '11:00', label: '11:00 am' },
  { value: '14:00', label: '2:00 pm' },
  { value: '16:00', label: '4:00 pm' },
] as const;

// Doctor: suggest a follow-up (?consultId=...) or a new time for an existing one (?visitId=...).
export default function SuggestVisit() {
  const router = useRouter();
  const { consultId, visitId } = useLocalSearchParams<{ consultId?: string; visitId?: string }>();
  const existing = useVisit(visitId);
  const propose = useProposeVisit();
  const repropose = useReproposeVisit();

  const [mode, setMode] = useState<ConsultMode | null>('clinic');
  const [date, setDate] = useState(dmyInDays(3));
  const [time, setTime] = useState('10:00');
  const [reason, setReason] = useState('');
  const [error, setError] = useState<string | null>(null);

  // When changing an existing follow-up, start from what is there (once).
  const hydrated = useRef(false);
  useEffect(() => {
    if (!visitId || hydrated.current || !existing.data) return;
    hydrated.current = true;
    setReason(existing.data.reason ?? '');
    setMode(existing.data.mode);
  }, [visitId, existing.data]);

  const changing = !!visitId;

  // Which quick chip (if any) matches what is typed right now.
  const selectedDay = DAY_CHIPS.find((c) => dmyInDays(Number(c.value)) === date)?.value ?? null;
  const selectedTime = TIME_CHIPS.find((c) => c.value === time)?.value ?? null;

  async function onSubmit() {
    setError(null);
    try {
      const scheduledAt = malaysiaTimeToIso(date, time);
      if (new Date(scheduledAt).getTime() <= Date.now()) throw new Error('Please choose a time in the future.');
      if (changing) {
        await repropose.mutateAsync({ id: visitId!, scheduledAt, reason });
      } else {
        if (!consultId) throw new Error('Open this from a consult.');
        if (!mode) throw new Error('Please choose how the follow-up will happen.');
        await propose.mutateAsync({ consultId, scheduledAt, mode, reason: reason.trim() });
      }
      router.back();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not save the follow-up.');
    }
  }

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <KeyboardAvoidingView className="flex-1" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
        <ScrollView contentContainerClassName="gap-4 px-6 pb-10 pt-6" keyboardShouldPersistTaps="handled">
          <View>
            <Text className="text-2xl font-black text-ink">{changing ? 'Suggest a new time' : 'Suggest a follow-up'}</Text>
            <Text className="mt-1 text-muted">
              The patient will be asked to confirm, or to ask for another time. Times are Malaysia time, within 60 days.
            </Text>
          </View>

          {changing && existing.isLoading && <SkeletonCard />}
          {changing && existing.data && (
            <View className="gap-1 rounded-card border-[1.5px] border-line bg-card p-4">
              <Text className="text-xs text-muted">Current time</Text>
              <Text className="text-ink">{formatVisitTime(existing.data.scheduled_at)}</Text>
              {existing.data.change_note ? (
                <Text className="text-sm text-ink">Patient says: {existing.data.change_note}</Text>
              ) : null}
            </View>
          )}

          {!changing && <Chips label="How? *" options={MODE_OPTIONS} value={mode} onChange={setMode} />}

          {/* The chip that matches the typed date/time looks selected; if you type something else, none does. */}
          <Chips
            label="Quick date"
            options={DAY_CHIPS}
            value={selectedDay}
            onChange={(v) => v && setDate(dmyInDays(Number(v)))}
          />
          <TextField
            label="Date * (DD/MM/YYYY)"
            value={date}
            onChangeText={(t) => setDate(formatDobInput(t))}
            placeholder="DD/MM/YYYY"
            keyboardType="number-pad"
            maxLength={10}
          />
          <Chips label="Quick time" options={TIME_CHIPS} value={selectedTime} onChange={(v) => v && setTime(v)} />
          <TextField
            label="Time * (24-hour, HH:MM)"
            value={time}
            onChangeText={(t) => setTime(formatTimeInput(t))}
            placeholder="14:30"
            keyboardType="number-pad"
            maxLength={5}
          />
          <TextField
            label="What is it for? (optional)"
            value={reason}
            onChangeText={setReason}
            placeholder="e.g. Review the cough"
            maxLength={200}
          />

          {error && <Text className="text-danger">{error}</Text>}
          <Button
            title={changing ? 'Send the new time' : 'Send to the patient'}
            loading={propose.isPending || repropose.isPending}
            onPress={onSubmit}
          />
          <Button title="Cancel" variant="secondary" onPress={() => router.back()} />
          <Text className="text-center text-xs text-muted">Sample data only. In an emergency, call 999.</Text>
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}
