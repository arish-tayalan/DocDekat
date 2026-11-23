import { Ionicons } from '@expo/vector-icons';
import { useState } from 'react';
import { ActivityIndicator, Pressable, Text, View } from 'react-native';

import type { Consult } from '@/lib/consults';
import { openLabFile, prettySize, useConsultLabs } from '@/lib/labs';
import { prettyDate } from '@/lib/records';

// Doctor only: the patient's lab files. They appear only while the consult is accepted/active
// and the patient has "share with my doctor" on; the database returns nothing otherwise.
export function PatientLabsCard({ consult }: { consult: Consult }) {
  const live = consult.status === 'accepted' || consult.status === 'active';
  const labs = useConsultLabs(consult.id, live);
  const [open, setOpen] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (!live) return null;
  const list = labs.data ?? [];

  async function view(path: string) {
    setError(null);
    try {
      await openLabFile(path);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not open the file.');
    }
  }

  return (
    <View className="rounded-2xl border border-line bg-card">
      <Pressable onPress={() => setOpen((o) => !o)} className="min-h-[48px] flex-row items-center gap-2 px-4">
        <Ionicons name="flask-outline" size={20} color="#0F766E" />
        <Text className="flex-1 font-semibold text-ink">Patient's lab results{list.length > 0 ? ` (${list.length})` : ''}</Text>
        <Ionicons name={open ? 'chevron-up' : 'chevron-down'} size={18} color="#4B5B57" />
      </Pressable>
      {open && (
        <View className="gap-2 px-4 pb-4">
          {labs.isLoading && <ActivityIndicator color="#0F766E" />}
          {!labs.isLoading && list.length === 0 && (
            <Text className="text-sm text-muted">No lab files are shared for this consult.</Text>
          )}
          {list.map((l) => (
            <Pressable
              key={l.id}
              onPress={() => view(l.file_path)}
              className="min-h-[44px] flex-row items-center gap-2 rounded-xl border border-line px-3 py-2"
            >
              <Ionicons name={l.mime_type === 'application/pdf' ? 'document-text-outline' : 'image-outline'} size={18} color="#0F766E" />
              <View className="flex-1">
                <Text className="text-ink">{l.title}</Text>
                <Text className="text-xs text-muted">
                  {l.taken_on ? `${prettyDate(l.taken_on)} · ` : ''}
                  {prettySize(l.size_bytes)}
                </Text>
              </View>
              <Text className="text-sm font-semibold text-primary">Open</Text>
            </Pressable>
          ))}
          {error && <Text className="text-xs text-red-700">{error}</Text>}
          <Text className="text-xs text-muted">Shared by the patient for this consult only.</Text>
        </View>
      )}
    </View>
  );
}
