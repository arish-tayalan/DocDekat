import { useLocalSearchParams, useRouter } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { KeyboardAvoidingView, Platform, ScrollView, View } from 'react-native';
import { Text } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { TextField } from '@/components/TextField';
import { formatDobInput, isoToDobInput } from '@/lib/health';
import {
  dmyToIso,
  RECORD_LABEL,
  SAMPLE_WATERMARK,
  todayDmy,
  useIssueRecord,
  useRecord,
  type PrescriptionItem,
} from '@/lib/records';
import { SkeletonCard } from '@/components/Skeleton';

type IssueType = 'note' | 'mc' | 'prescription';
const emptyItem = (): PrescriptionItem => ({ name: '', dose: '', frequency: '', duration: '', notes: '' });
const DEFAULT_TITLE: Record<IssueType, string> = {
  note: 'Consultation summary',
  mc: 'Medical certificate',
  prescription: 'Prescription',
};

// Issue a new record, or (with ?supersedes=<id>) a corrected version of an earlier one.
export default function IssueRecord() {
  const router = useRouter();
  const { consultId, type, supersedes } = useLocalSearchParams<{ consultId: string; type: IssueType; supersedes?: string }>();
  const issue = useIssueRecord();
  const original = useRecord(supersedes);

  const [title, setTitle] = useState(DEFAULT_TITLE[type] ?? '');
  // note
  const [summary, setSummary] = useState('');
  const [advice, setAdvice] = useState('');
  const [followUp, setFollowUp] = useState('');
  // mc
  const [days, setDays] = useState('1');
  const [fromDate, setFromDate] = useState(todayDmy());
  const [reason, setReason] = useState('');
  // prescription
  const [items, setItems] = useState<PrescriptionItem[]>([emptyItem()]);

  const [error, setError] = useState<string | null>(null);

  // When correcting, start from the old version's content (once).
  const hydrated = useRef(false);
  useEffect(() => {
    if (!supersedes || hydrated.current || !original.data) return;
    hydrated.current = true;
    const r = original.data;
    setTitle(r.title);
    const d = r.details;
    setSummary(d.summary ?? '');
    setAdvice(d.advice ?? '');
    setFollowUp(d.follow_up ?? '');
    setDays(String(d.days ?? 1));
    setFromDate(isoToDobInput(d.from_date ?? null) || todayDmy());
    setReason(d.reason ?? '');
    if (d.items && d.items.length > 0) setItems(d.items);
  }, [supersedes, original.data]);

  function updateItem(i: number, patch: Partial<PrescriptionItem>) {
    setItems((list) => list.map((it, idx) => (idx === i ? { ...it, ...patch } : it)));
  }

  async function onSubmit() {
    setError(null);
    let details: Record<string, unknown>;
    try {
      if (!title.trim()) throw new Error('Please give the record a title.');
      if (type === 'mc') {
        const n = Number(days);
        if (!Number.isInteger(n) || n < 1 || n > 14) throw new Error('MC days must be a whole number from 1 to 14.');
        details = { days: n, from_date: dmyToIso(fromDate), reason: reason.trim() };
      } else if (type === 'prescription') {
        const filled = items.filter((it) => it.name.trim() || it.dose.trim() || it.frequency.trim() || it.duration.trim());
        if (filled.length === 0) throw new Error('Add at least one medicine.');
        if (filled.length > 10) throw new Error('A prescription can have up to 10 medicines.');
        if (filled.some((it) => !it.name.trim())) throw new Error('Each medicine needs a name.');
        details = { items: filled };
      } else {
        if (!summary.trim()) throw new Error('Please write the summary.');
        details = { summary: summary.trim(), advice: advice.trim(), follow_up: followUp.trim() };
      }
    } catch (e) {
      return setError(e instanceof Error ? e.message : 'Please check the form.');
    }

    try {
      await issue.mutateAsync({ consultId, type, title: title.trim(), details, supersedes: supersedes ?? null });
      router.back();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not issue the record.');
    }
  }

  if (!consultId || !['note', 'mc', 'prescription'].includes(type)) {
    return (
      <SafeAreaView edges={['top']} className="flex-1 gap-4 bg-bg px-6 pt-6">
        <Text className="text-ink">Nothing to issue here.</Text>
        <Button title="Back" variant="secondary" onPress={() => router.back()} />
      </SafeAreaView>
    );
  }

  const correcting = !!supersedes;

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <KeyboardAvoidingView className="flex-1" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
        <ScrollView contentContainerClassName="gap-4 px-6 pb-10 pt-6" keyboardShouldPersistTaps="handled">
          <View>
            <Text className="text-2xl font-black text-ink">
              {correcting ? 'Corrected ' : 'Issue '}
              {RECORD_LABEL[type].toLowerCase()}
            </Text>
            <Text className="mt-1 text-muted">
              {correcting
                ? `This creates version ${(original.data?.version ?? 1) + 1}. The earlier version stays on file, marked as replaced.`
                : 'Once issued it cannot be edited. To fix a mistake you issue a corrected version.'}
            </Text>
          </View>

          {type !== 'note' && (
            <View className="self-start rounded-lg bg-bronze-bg px-3 py-1.5">
              <Text className="text-xs font-extrabold tracking-wide text-bronze-fg">{SAMPLE_WATERMARK}</Text>
            </View>
          )}

          {correcting && original.isLoading && <SkeletonCard />}

          <TextField label="Title *" value={title} onChangeText={setTitle} maxLength={120} />

          {type === 'note' && (
            <>
              <TextField
                label="Summary / diagnosis *"
                value={summary}
                onChangeText={setSummary}
                multiline
                numberOfLines={4}
                textAlignVertical="top"
                maxLength={2000}
                className="min-h-[110px] py-3"
              />
              <TextField
                label="Advice"
                value={advice}
                onChangeText={setAdvice}
                multiline
                numberOfLines={3}
                textAlignVertical="top"
                maxLength={2000}
                className="min-h-[90px] py-3"
              />
              <TextField
                label="Follow-up"
                value={followUp}
                onChangeText={setFollowUp}
                placeholder="e.g. Review in 3 days if no better"
                maxLength={200}
              />
            </>
          )}

          {type === 'mc' && (
            <>
              <TextField
                label="Number of days * (1 to 14)"
                value={days}
                onChangeText={(t) => setDays(t.replace(/\D/g, '').slice(0, 2))}
                keyboardType="number-pad"
              />
              <TextField
                label="Starting from *"
                value={fromDate}
                onChangeText={(t) => setFromDate(formatDobInput(t))}
                placeholder="DD/MM/YYYY"
                keyboardType="number-pad"
                maxLength={10}
              />
              <Text className="-mt-2 text-xs text-muted">From 3 days ago up to 7 days ahead.</Text>
              <TextField
                label="Reason (optional)"
                value={reason}
                onChangeText={setReason}
                placeholder="e.g. Fever and sore throat"
                maxLength={200}
              />
            </>
          )}

          {type === 'prescription' && (
            <>
              {items.map((it, i) => (
                <View key={i} className="gap-3 rounded-card border-[1.5px] border-line bg-card p-4">
                  <Text className="font-semibold text-ink">Medicine {i + 1}</Text>
                  <TextField label="Name *" value={it.name} onChangeText={(v) => updateItem(i, { name: v })} maxLength={100} />
                  <TextField label="Dose" value={it.dose} onChangeText={(v) => updateItem(i, { dose: v })} placeholder="500 mg" maxLength={50} />
                  <TextField
                    label="How often"
                    value={it.frequency}
                    onChangeText={(v) => updateItem(i, { frequency: v })}
                    placeholder="3 times a day"
                    maxLength={50}
                  />
                  <TextField
                    label="For how long"
                    value={it.duration}
                    onChangeText={(v) => updateItem(i, { duration: v })}
                    placeholder="3 days"
                    maxLength={50}
                  />
                  <TextField label="Note" value={it.notes} onChangeText={(v) => updateItem(i, { notes: v })} placeholder="After food" maxLength={200} />
                  {items.length > 1 && (
                    <Button title="Remove this medicine" variant="secondary" onPress={() => setItems((l) => l.filter((_, idx) => idx !== i))} />
                  )}
                </View>
              ))}
              {items.length < 10 && (
                <Button title="Add another medicine" variant="secondary" onPress={() => setItems((l) => [...l, emptyItem()])} />
              )}
            </>
          )}

          {error && <Text className="text-danger">{error}</Text>}
          <Button title={correcting ? 'Issue corrected version' : 'Issue'} loading={issue.isPending} onPress={onSubmit} />
          <Button title="Cancel" variant="secondary" onPress={() => router.back()} />
          <Text className="text-center text-xs text-muted">Sample data only. In an emergency, call 999.</Text>
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}
