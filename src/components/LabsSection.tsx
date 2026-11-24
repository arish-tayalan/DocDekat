import { useState } from 'react';
import { Platform, Pressable, View } from 'react-native';
import { Text } from '@/components/Text';

import { Button } from '@/components/Button';
import { TextField } from '@/components/TextField';
import { formatDobInput } from '@/lib/health';
import {
  LAB_MAX_FILES,
  openLabFile,
  pickPdf,
  pickPhoto,
  prettySize,
  useDeleteLab,
  useMyLabs,
  useUploadLab,
  type LabUpload,
  type PickedFile,
} from '@/lib/labs';
import { dmyToIso, prettyDate } from '@/lib/records';
import { Icon } from '@/components/Icon';
import { SkeletonCard } from '@/components/Skeleton';

function LabRow({ lab }: { lab: LabUpload }) {
  const del = useDeleteLab();
  const [confirm, setConfirm] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [opening, setOpening] = useState(false);

  async function open() {
    setError(null);
    setOpening(true);
    try {
      await openLabFile(lab.file_path);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not open the file.');
    } finally {
      setOpening(false);
    }
  }

  async function remove() {
    setError(null);
    try {
      const r = await del.mutateAsync(lab.id);
      if (!r.fileRemoved) setNote('Removed from your records. The file itself could not be deleted yet.');
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not delete.');
    }
  }

  return (
    <View className="gap-2 rounded-card border-[1.5px] border-line bg-card p-4">
      <View className="flex-row items-center gap-2">
        <Icon name={lab.mime_type === 'application/pdf' ? 'document-text-outline' : 'image-outline'} size={20} tone="icon" />
        <Text className="flex-1 text-base font-extrabold text-ink">{lab.title}</Text>
      </View>
      <Text className="text-xs text-muted">
        {lab.taken_on ? `Test date ${prettyDate(lab.taken_on)} · ` : ''}
        {lab.mime_type === 'application/pdf' ? 'PDF' : 'Photo'} · {prettySize(lab.size_bytes)}
      </Text>

      <View className="flex-row gap-2">
        <View className="flex-1">
          <Button title="Open" variant="secondary" loading={opening} onPress={open} />
        </View>
        <View className="flex-1">
          <Button title="Delete" variant="secondary" onPress={() => setConfirm((c) => !c)} />
        </View>
      </View>

      {confirm && (
        <View className="gap-2 rounded-field bg-bronze-bg p-3">
          <Text className="text-sm text-bronze-fg">
            Delete this file? It is removed straight away, and your doctor can no longer see it.
          </Text>
          <View className="flex-row gap-2">
            <View className="flex-1">
              <Button title="Yes, delete" loading={del.isPending} onPress={remove} />
            </View>
            <View className="flex-1">
              <Button title="Keep it" variant="secondary" onPress={() => setConfirm(false)} />
            </View>
          </View>
        </View>
      )}
      {note && <Text className="text-xs text-muted">{note}</Text>}
      {error && <Text className="text-xs text-danger">{error}</Text>}
    </View>
  );
}

// Patient's lab results: upload (PDF or photo), list, open, delete.
export function LabsSection({ patientId }: { patientId?: string }) {
  const labs = useMyLabs(patientId);
  const upload = useUploadLab(patientId);

  const [pending, setPending] = useState<PickedFile | null>(null);
  const [title, setTitle] = useState('');
  const [takenOn, setTakenOn] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [picking, setPicking] = useState(false);

  const count = labs.data?.length ?? 0;
  const full = count >= LAB_MAX_FILES;

  async function pick(kind: 'pdf' | 'library' | 'camera') {
    setError(null);
    setPicking(true);
    try {
      const file = kind === 'pdf' ? await pickPdf() : await pickPhoto(kind);
      if (file) {
        setPending(file);
        setTitle(file.suggestedTitle);
        setTakenOn('');
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not choose the file.');
    } finally {
      setPicking(false);
    }
  }

  async function save() {
    if (!pending) return;
    setError(null);
    try {
      if (!title.trim()) throw new Error('Please give the file a title, for example "Blood test".');
      const iso = takenOn.trim() ? dmyToIso(takenOn) : null;
      await upload.mutateAsync({ file: pending, title: title.trim(), takenOn: iso });
      setPending(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not upload.');
    }
  }

  return (
    <View className="gap-3">
      <View>
        <Text className="text-lg font-extrabold text-ink">Lab results</Text>
        <Text className="mt-1 text-sm text-muted">
          Your own copies: PDF or photo, up to 5 MB each ({count} of {LAB_MAX_FILES}). A doctor can see them only during an
          active consult with you, and only if "Share with my doctor" is on in your profile. You can delete a file any time.
        </Text>
      </View>

      {!pending && (
        <View className="gap-2">
          <Button title="Upload a PDF" variant="secondary" loading={picking} onPress={() => pick('pdf')} />
          <View className="flex-row gap-2">
            <View className="flex-1">
              <Button title="Choose a photo" variant="secondary" onPress={() => pick('library')} />
            </View>
            {Platform.OS !== 'web' && (
              <View className="flex-1">
                <Button title="Take a photo" variant="secondary" onPress={() => pick('camera')} />
              </View>
            )}
          </View>
          {full && <Text className="text-xs text-bronze-fg">You have reached {LAB_MAX_FILES} files. Delete one to add another.</Text>}
        </View>
      )}

      {pending && (
        <View className="gap-3 rounded-card border-[1.5px] border-primary bg-primary-light p-4">
          <Text className="font-semibold text-primary">{pending.kind === 'pdf' ? 'PDF ready' : 'Photo ready'}</Text>
          <TextField label="Title *" value={title} onChangeText={setTitle} placeholder="Blood test" maxLength={100} />
          <TextField
            label="Date of the test (optional)"
            value={takenOn}
            onChangeText={(t) => setTakenOn(formatDobInput(t))}
            placeholder="DD/MM/YYYY"
            keyboardType="number-pad"
            maxLength={10}
          />
          <Button title="Save to my records" loading={upload.isPending} onPress={save} />
          <Button title="Cancel" variant="secondary" onPress={() => setPending(null)} />
        </View>
      )}

      {error && <Text className="text-danger">{error}</Text>}
      {labs.isLoading && <SkeletonCard />}
      {labs.isError && <Text className="text-danger">Could not load your lab results.</Text>}
      {!labs.isLoading && count === 0 && <Text className="text-sm text-muted">No lab results yet.</Text>}

      {(labs.data ?? []).map((l) => (
        <LabRow key={l.id} lab={l} />
      ))}
    </View>
  );
}
