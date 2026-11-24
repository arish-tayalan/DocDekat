import { useState } from 'react';
import { Pressable, View } from 'react-native';
import { Text } from '@/components/Text';

import { Button } from '@/components/Button';
import { openRecordFile, prettyDate, RECORD_LABEL, useRetryRecordFile, type RecordRow } from '@/lib/records';
import { Icon } from '@/components/Icon';
import { SkeletonCard } from '@/components/Skeleton';

type Props = {
  record: RecordRow;
  // Doctor-only actions (shown on the doctor's side of the consult, while corrections are allowed)
  canCorrect?: boolean;
  onCorrect?: () => void;
  isIssuingDoctor?: boolean;
};

function Summary({ record }: { record: RecordRow }) {
  const d = record.details;
  if (record.type === 'mc') {
    return (
      <View className="gap-0.5">
        <Text className="text-ink">
          Unfit for duty: {d.days} day{d.days === 1 ? '' : 's'}
        </Text>
        <Text className="text-sm text-muted">
          {prettyDate(d.from_date)} to {prettyDate(d.to_date)}
        </Text>
        {d.reason ? <Text className="text-sm text-ink">Reason: {d.reason}</Text> : null}
      </View>
    );
  }
  if (record.type === 'prescription') {
    return (
      <View className="gap-1.5">
        {(d.items ?? []).map((it, i) => (
          <View key={i}>
            <Text className="text-ink">
              {i + 1}. {it.name}
            </Text>
            <Text className="text-sm text-muted">
              {[it.dose, it.frequency, it.duration ? `for ${it.duration}` : ''].filter(Boolean).join(' · ')}
            </Text>
            {it.notes ? <Text className="text-sm text-muted">Note: {it.notes}</Text> : null}
          </View>
        ))}
      </View>
    );
  }
  return (
    <View className="gap-1">
      <Text className="text-ink">{d.summary}</Text>
      {d.advice ? <Text className="text-sm text-ink">Advice: {d.advice}</Text> : null}
      {d.follow_up ? <Text className="text-sm text-ink">Follow-up: {d.follow_up}</Text> : null}
    </View>
  );
}

// One issued record. Replaced versions stay visible, dimmed, with "Replaced by version N".
export function RecordCard({ record, canCorrect, onCorrect, isIssuingDoctor }: Props) {
  const retry = useRetryRecordFile();
  const [opening, setOpening] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const replaced = record.replaced_by_version != null;

  async function onOpen() {
    if (!record.file_path) return;
    setError(null);
    setOpening(true);
    try {
      await openRecordFile(record.file_path);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not open the file.');
    } finally {
      setOpening(false);
    }
  }

  return (
    <View className={`gap-2 rounded-card border-[1.5px] p-4 ${replaced ? 'border-line bg-bg opacity-70' : 'border-line bg-card'}`}>
      <View className="flex-row flex-wrap items-center gap-2">
        <View className="rounded-full bg-primary-light px-2.5 py-1">
          <Text className="text-xs font-semibold text-primary">{RECORD_LABEL[record.type]}</Text>
        </View>
        <View className="rounded-full bg-silver-bg px-2.5 py-1">
          <Text className="text-xs font-semibold text-silver-fg">Version {record.version}</Text>
        </View>
        {replaced && (
          <View className="rounded-full bg-bronze-bg px-2.5 py-1">
            <Text className="text-xs font-semibold text-bronze-fg">Replaced by version {record.replaced_by_version}</Text>
          </View>
        )}
      </View>

      <Text className={`text-base font-extrabold text-ink ${replaced ? 'line-through' : ''}`}>{record.title}</Text>

      {record.watermark && (
        <View className="self-start rounded-lg bg-bronze-bg px-2.5 py-1">
          <Text className="text-xs font-extrabold tracking-wide text-bronze-fg">{record.watermark}</Text>
        </View>
      )}

      <Summary record={record} />

      <Text className="text-xs text-muted">
        {record.doctor_name ?? 'Doctor'}
        {record.doctor_clinic ? ` · ${record.doctor_clinic}` : ''} ·{' '}
        {new Date(record.created_at).toLocaleString('en-MY', { dateStyle: 'medium', timeStyle: 'short' })}
      </Text>

      {record.file_path ? (
        <Pressable
          onPress={onOpen}
          disabled={opening}
          className="min-h-[44px] flex-row items-center justify-center gap-2 rounded-field border-[1.5px] border-line bg-card px-4"
        >
          {opening ? (
            <SkeletonCard />
          ) : (
            <>
              <Icon name="document-text-outline" size={18} tone="icon" />
              <Text className="font-semibold text-primary">Open PDF</Text>
            </>
          )}
        </Pressable>
      ) : isIssuingDoctor ? (
        <Button
          title="Create the PDF file"
          variant="secondary"
          loading={retry.isPending}
          onPress={() => retry.mutate(record.id)}
        />
      ) : (
        <Text className="text-xs text-muted">The PDF file is being prepared…</Text>
      )}

      {retry.isError && <Text className="text-xs text-danger">{(retry.error as Error).message}</Text>}
      {error && <Text className="text-xs text-danger">{error}</Text>}

      {canCorrect && !replaced && onCorrect && (
        <Button title="Issue a corrected version" variant="secondary" onPress={onCorrect} />
      )}
    </View>
  );
}
