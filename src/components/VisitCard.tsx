import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Pressable, View } from 'react-native';
import { Text } from '@/components/Text';

import { Button } from '@/components/Button';
import { TextField } from '@/components/TextField';
import { openDirections } from '@/lib/directions';
import {
  formatVisitTime,
  isUpcoming,
  useCancelVisit,
  useCompleteVisit,
  useConfirmVisit,
  useRequestVisitChange,
  VISIT_STATUS_LABEL,
  type Visit,
} from '@/lib/visits';
import { Icon } from '@/components/Icon';

const MODE_LABEL = { chat: 'Chat', video: 'Video', clinic: 'Clinic visit' } as const;

const STATUS_STYLE = {
  proposed: 'bg-gold-bg text-gold-fg',
  change_requested: 'bg-gold-bg text-gold-fg',
  confirmed: 'bg-primary-light text-primary',
  cancelled: 'bg-bronze-bg text-bronze-fg',
  completed: 'bg-silver-bg text-silver-fg',
} as const;

// One follow-up. What you can do depends on who you are (patient or doctor) and its status.
export function VisitCard({ visit, role }: { visit: Visit; role: 'patient' | 'doctor' }) {
  const router = useRouter();
  const confirm = useConfirmVisit();
  const askChange = useRequestVisitChange();
  const cancel = useCancelVisit();
  const complete = useCompleteVisit();

  const [asking, setAsking] = useState(false);
  const [note, setNote] = useState('');
  const [error, setError] = useState<string | null>(null);

  const upcoming = isUpcoming(visit);
  const isPatient = role === 'patient';
  const s = STATUS_STYLE[visit.status].split(' ');
  const canDirections = visit.mode === 'clinic' && visit.clinic_lat != null && visit.clinic_lng != null;

  async function run(action: () => Promise<unknown>) {
    setError(null);
    try {
      await action();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Something went wrong.');
    }
  }

  const suggest = () => router.push({ pathname: '/suggest-visit', params: { visitId: visit.id } });
  const bookAgain = () =>
    router.push({ pathname: '/symptoms', params: { doctorId: visit.doctor_id, doctorName: visit.doctor_name ?? '' } });

  return (
    <View className="gap-2 rounded-card border-[1.5px] border-line bg-card p-4">
      <View className="flex-row flex-wrap items-center gap-2">
        <View className={`rounded-full px-2.5 py-1 ${s[0]}`}>
          <Text className={`text-xs font-semibold ${s[1]}`}>{VISIT_STATUS_LABEL[visit.status]}</Text>
        </View>
        <View className="rounded-full bg-silver-bg px-2.5 py-1">
          <Text className="text-xs font-semibold text-silver-fg">{MODE_LABEL[visit.mode]}</Text>
        </View>
        <Text className="text-xs text-muted">Follow-up</Text>
      </View>

      <Text className="text-base font-extrabold text-ink">{formatVisitTime(visit.scheduled_at)}</Text>
      <Text className="text-sm text-ink">
        {isPatient ? visit.doctor_name ?? 'Doctor' : visit.patient_name ?? 'Patient'}
        {isPatient && visit.doctor_clinic ? ` · ${visit.doctor_clinic}` : ''}
      </Text>
      {visit.mode === 'clinic' && visit.doctor_address ? (
        <Text className="text-xs text-muted">{visit.doctor_address}</Text>
      ) : null}
      {visit.reason ? <Text className="text-sm text-ink">For: {visit.reason}</Text> : null}

      {visit.status === 'change_requested' && visit.change_note ? (
        <View className="rounded-field bg-gold-bg p-3">
          <Text className="text-xs font-semibold text-gold-fg">
            {isPatient ? 'You asked for a change' : 'The patient asked for a change'}
          </Text>
          <Text className="text-sm text-ink">{visit.change_note}</Text>
        </View>
      ) : null}

      {/* ---------- patient actions ---------- */}
      {isPatient && visit.status === 'proposed' && upcoming && (
        <View className="gap-2">
          <Button title="Confirm this time" loading={confirm.isPending} onPress={() => run(() => confirm.mutateAsync(visit.id))} />
          <Button title="Ask for a different time" variant="secondary" onPress={() => setAsking((a) => !a)} />
        </View>
      )}
      {isPatient && visit.status === 'change_requested' && (
        <Text className="text-sm text-muted">Waiting for the doctor to suggest a new time.</Text>
      )}
      {isPatient && visit.status === 'confirmed' && upcoming && (
        <View className="gap-2">
          {canDirections && (
            <View className="flex-row gap-2">
              <View className="flex-1">
                <Button
                  title="Google Maps"
                  variant="secondary"
                  onPress={() => run(() => openDirections('google', visit.clinic_lat!, visit.clinic_lng!))}
                />
              </View>
              <View className="flex-1">
                <Button
                  title="Waze"
                  variant="secondary"
                  onPress={() => run(() => openDirections('waze', visit.clinic_lat!, visit.clinic_lng!))}
                />
              </View>
            </View>
          )}
          {visit.mode === 'video' && (
            <View className="min-h-[48px] items-center justify-center rounded-field bg-silver-bg px-4 opacity-70">
              <Text className="font-semibold text-silver-fg">Join video · Coming soon</Text>
            </View>
          )}
          <Button title="Ask for a different time" variant="secondary" onPress={() => setAsking((a) => !a)} />
        </View>
      )}
      {isPatient && asking && (
        <View className="gap-2 rounded-field border-[1.5px] border-line p-3">
          <TextField
            label="What would suit you?"
            value={note}
            onChangeText={setNote}
            placeholder="e.g. Friday afternoon, after 3 pm"
            maxLength={200}
          />
          <Button
            title="Send"
            loading={askChange.isPending}
            onPress={() =>
              run(async () => {
                await askChange.mutateAsync({ id: visit.id, note });
                setAsking(false);
                setNote('');
              })
            }
          />
        </View>
      )}
      {isPatient && (visit.status === 'completed' || visit.status === 'cancelled' || !upcoming) && (
        <Button title="Book again with this doctor" variant="secondary" onPress={bookAgain} />
      )}

      {/* ---------- doctor actions ---------- */}
      {!isPatient && visit.status === 'proposed' && upcoming && (
        <Text className="text-sm text-muted">Waiting for the patient to confirm.</Text>
      )}
      {!isPatient && visit.status === 'change_requested' && (
        <Button title="Suggest a new time" onPress={suggest} />
      )}
      {!isPatient && (visit.status === 'proposed' || visit.status === 'confirmed') && upcoming && (
        <Button title="Change the time" variant="secondary" onPress={suggest} />
      )}
      {!isPatient && visit.status === 'confirmed' && (
        <Button
          title="Mark as completed"
          variant="secondary"
          loading={complete.isPending}
          onPress={() => run(() => complete.mutateAsync(visit.id))}
        />
      )}

      {/* ---------- either side ---------- */}
      {(visit.status === 'proposed' || visit.status === 'change_requested' || visit.status === 'confirmed') && (
        <Pressable
          onPress={() => run(() => cancel.mutateAsync(visit.id))}
          disabled={cancel.isPending}
          className="min-h-[44px] flex-row items-center justify-center gap-2"
        >
          <Icon name="close-circle-outline" size={18} tone="bronze-fg" />
          <Text className="font-semibold text-bronze-fg">Cancel this follow-up</Text>
        </Pressable>
      )}

      {error && <Text className="text-xs text-danger">{error}</Text>}
    </View>
  );
}
