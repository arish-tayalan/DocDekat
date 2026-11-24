import { useRouter } from 'expo-router';
import { useMemo, useState } from 'react';
import { FlatList, Pressable, View } from 'react-native';
import { Text } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { EmptyState } from '@/components/EmptyState';
import { TextField } from '@/components/TextField';
import { useAuth } from '@/lib/auth';
import { consultHref } from '@/lib/consults';
import { statusLabel, useConsultHistory, useSetConsultHidden, type HistoryItem } from '@/lib/history';
import { Icon } from '@/components/Icon';
import { SkeletonCard } from '@/components/Skeleton';

const MODE_LABEL = { chat: 'Chat', video: 'Video', clinic: 'Clinic visit' } as const;

function dateText(iso: string) {
  return new Date(iso).toLocaleDateString('en-MY', { day: 'numeric', month: 'short', year: 'numeric' });
}

// Past consults, newest first, for patients and doctors. Opening one is read-only (the chat is closed).
// "Remove from my list" hides it for you only; nothing is deleted and the other person still sees it.
export default function History() {
  const router = useRouter();
  const { profile, session } = useAuth();
  const isDoctor = profile?.role === 'doctor';
  const history = useConsultHistory(session?.user.id);
  const setHidden = useSetConsultHidden();

  const [showHidden, setShowHidden] = useState(false);
  const [search, setSearch] = useState('');
  const [error, setError] = useState<string | null>(null);

  const all = history.data ?? [];
  const hiddenCount = all.filter((i) => i.hidden).length;

  const shown = useMemo(() => {
    const q = search.trim().toLowerCase();
    return all.filter((i) => {
      if (i.hidden !== showHidden) return false;
      // Doctors can search by the patient's first name.
      if (isDoctor && q && !(i.other_name ?? '').toLowerCase().split(' ')[0].startsWith(q)) return false;
      return true;
    });
  }, [all, showHidden, search, isDoctor]);

  async function toggle(item: HistoryItem) {
    setError(null);
    try {
      await setHidden.mutateAsync({ id: item.id, hidden: !item.hidden });
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Something went wrong.');
    }
  }

  const header = (
    <View className="gap-4 pb-2">
      <View className="flex-row items-center gap-2">
        <Pressable
          onPress={() => (router.canGoBack() ? router.back() : router.replace('/home'))}
          className="h-11 w-11 items-center justify-center"
          accessibilityLabel="Back"
        >
          <Icon name="chevron-back" size={24} tone="ink" />
        </Pressable>
        <View className="flex-1">
          <Text className="text-2xl font-black text-ink">Past consults</Text>
          <Text className="text-muted">Tap one to read it. The chat is closed.</Text>
        </View>
      </View>

      {isDoctor && (
        <TextField label="Search by patient's first name" value={search} onChangeText={setSearch} placeholder="e.g. Alya" />
      )}

      {hiddenCount > 0 || showHidden ? (
        <View className="flex-row items-center justify-between gap-3 rounded-card border-[1.5px] border-line bg-card p-3">
          <Text className="flex-1 text-sm text-ink">
            {showHidden ? 'Showing consults you removed from your list' : `${hiddenCount} removed from your list`}
          </Text>
          <Text onPress={() => setShowHidden((s) => !s)} className="px-2 py-2 font-semibold text-primary">
            {showHidden ? 'Back to list' : 'Show hidden'}
          </Text>
        </View>
      ) : null}

      {history.isLoading && <SkeletonCard />}
      {history.isError && <Text className="text-danger">Could not load your consults.</Text>}
      {error && <Text className="text-danger">{error}</Text>}
    </View>
  );

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <FlatList
        data={shown}
        keyExtractor={(i) => i.id}
        ListHeaderComponent={header}
        contentContainerClassName="gap-3 px-6 pb-10 pt-4"
        keyboardShouldPersistTaps="handled"
        renderItem={({ item }) => (
          <View className="gap-2 rounded-card border-[1.5px] border-line bg-card p-4">
            <Pressable onPress={() => router.push(consultHref(item.id))} className="gap-1" accessibilityRole="button">
              <View className="flex-row items-center justify-between gap-2">
                <Text className="flex-1 text-base font-extrabold text-ink">{item.other_name ?? 'Consult'}</Text>
                <Text className="text-xs text-muted">{dateText(item.completed_at ?? item.requested_at)}</Text>
              </View>
              <Text className="text-xs text-muted">
                {statusLabel(item)} · {MODE_LABEL[item.mode]}
                {item.as_patient && item.doctor_clinic ? ` · ${item.doctor_clinic}` : ''}
              </Text>
              <Text numberOfLines={2} className="text-sm text-ink">
                {item.symptoms}
              </Text>
              {item.as_patient && item.status === 'completed' && !item.rated && !item.hidden && (
                <Text className="text-sm font-semibold text-primary">Not rated yet. Tap to rate.</Text>
              )}
            </Pressable>
            <Pressable
              onPress={() => toggle(item)}
              disabled={setHidden.isPending}
              className="min-h-[44px] justify-center"
              accessibilityLabel={item.hidden ? 'Restore to my list' : 'Remove from my list'}
            >
              <Text className="text-sm font-semibold text-primary">
                {item.hidden ? 'Restore to my list' : 'Remove from my list'}
              </Text>
            </Pressable>
          </View>
        )}
        ListEmptyComponent={
          history.isLoading ? undefined : (
            <EmptyState
              icon="chatbubbles-outline"
              title={showHidden ? 'Nothing is hidden' : search.trim() ? 'No matches' : 'No past consults yet'}
              text={
                showHidden
                  ? 'Consults you remove from your list will appear here.'
                  : search.trim()
                    ? 'No consults match that name.'
                    : 'Finished consults appear here.'
              }
              actionLabel={showHidden ? 'Back to list' : search.trim() ? 'Clear search' : isDoctor ? undefined : 'Talk to a doctor'}
              onAction={
                showHidden
                  ? () => setShowHidden(false)
                  : search.trim()
                    ? () => setSearch('')
                    : isDoctor
                      ? undefined
                      : () => router.push('/symptoms')
              }
            />
          )
        }
        ListFooterComponent={
          <View className="mt-3 gap-3">
            <View className="rounded-card border-[1.5px] border-line bg-card p-4">
              <Text className="text-sm text-muted">
                "Remove from my list" only hides a consult for you. Nothing is deleted: your records, MCs and
                prescriptions stay as they are, and the other person still sees the consult. In an emergency, call 999.
              </Text>
            </View>
            <Button title="Back" variant="secondary" onPress={() => router.back()} />
          </View>
        }
      />
    </SafeAreaView>
  );
}
