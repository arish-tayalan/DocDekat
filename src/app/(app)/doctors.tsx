import { Ionicons } from '@expo/vector-icons';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { useEffect, useMemo, useState } from 'react';
import { ActivityIndicator, FlatList, Text, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { Chips } from '@/components/Chips';
import { DoctorCard } from '@/components/DoctorCard';
import { TextField } from '@/components/TextField';
import { consultHref, useRequestConsult, type ConsultDuration, type ConsultMode } from '@/lib/consults';
import { locateFromText, locateWithGps, useNearbyDoctors, type NearbyDoctor, type Origin } from '@/lib/nearby';

type Sort = 'nearest' | 'fastest' | 'tier';
const SORTS = [
  { value: 'nearest', label: 'Nearest' },
  { value: 'fastest', label: 'Fastest reply' },
  { value: 'tier', label: 'Top tier' },
] as const;
// New doctors (not enough consults/ratings for a tier yet) sit between Silver and Bronze, so one
// early rating can never push them to the bottom.
const TIER_RANK = { Gold: 0, Silver: 1, New: 2, Bronze: 3 } as const;
const rankOf = (d: NearbyDoctor) => (d.tier_provisional ? TIER_RANK.New : TIER_RANK[d.tier]);

function sortDoctors(list: NearbyDoctor[], sort: Sort) {
  const by = [...list];
  const dist = (d: NearbyDoctor) => d.distance_km ?? 1e9;
  const reply = (d: NearbyDoctor) => d.avg_reply_minutes ?? 1e9;
  if (sort === 'nearest') by.sort((a, b) => dist(a) - dist(b));
  if (sort === 'fastest') by.sort((a, b) => reply(a) - reply(b) || dist(a) - dist(b));
  if (sort === 'tier') by.sort((a, b) => rankOf(a) - rankOf(b) || dist(a) - dist(b));
  return by;
}

export default function Doctors() {
  const router = useRouter();
  const params = useLocalSearchParams<{ symptoms?: string; duration?: string; mode?: string }>();
  const request = useRequestConsult();
  const [requestingId, setRequestingId] = useState<string | null>(null);
  const [requestError, setRequestError] = useState<string | null>(null);

  // The symptoms screen passes these along; without them we cannot start a consult.
  const canStart = !!params.symptoms && !!params.duration && !!params.mode;

  function startConsult(doctor: NearbyDoctor) {
    if (!canStart) return;
    setRequestError(null);
    setRequestingId(doctor.id);
    request.mutate(
      {
        doctorId: doctor.id,
        mode: params.mode as ConsultMode,
        symptoms: params.symptoms!,
        duration: params.duration as ConsultDuration,
      },
      {
        onSuccess: (consultId) => router.replace(consultHref(consultId)),
        onError: (e) => setRequestError(e.message),
        onSettled: () => setRequestingId(null),
      },
    );
  }

  const [origin, setOrigin] = useState<Origin | null>(null);
  const [locating, setLocating] = useState(true);
  const [needTyped, setNeedTyped] = useState(false);
  const [typed, setTyped] = useState('');
  const [message, setMessage] = useState<string | null>(null);
  const [sort, setSort] = useState<Sort>('nearest');

  const search = useNearbyDoctors(origin);

  // On open, try the phone's location first.
  useEffect(() => {
    locateWithGps().then((r) => {
      if (r.ok) setOrigin(r.origin);
      else {
        setNeedTyped(true);
        setMessage(r.message);
      }
      setLocating(false);
    });
  }, []);

  async function onTyped() {
    if (!typed.trim()) return setMessage('Please type your area or postcode, e.g. Taman Molek or 81100.');
    setMessage(null);
    setLocating(true);
    const r = await locateFromText(typed.trim());
    setLocating(false);
    if (r.ok) setOrigin(r.origin);
    else setMessage(r.message);
  }

  const sorted = useMemo(() => sortDoctors(search.data?.doctors ?? [], sort), [search.data, sort]);

  const header = (
    <View className="gap-4 pb-2">
      <View>
        <Text className="text-2xl font-bold text-ink">Doctors near you</Text>
        <Text className="mt-1 text-muted">Online, verified doctors. Prototype with sample doctors.</Text>
      </View>

      {origin && (
        <View className="flex-row items-center gap-2 rounded-2xl border border-line bg-card p-3">
          <Ionicons name="location-outline" size={20} color="#0F766E" />
          <Text className="flex-1 text-ink">
            {origin.source === 'gps' ? 'Near you: ' : 'Searching near: '}
            {origin.area}
          </Text>
          <Text
            onPress={() => {
              setOrigin(null);
              setNeedTyped(true);
            }}
            className="px-2 py-2 font-semibold text-primary"
          >
            Change
          </Text>
        </View>
      )}

      {needTyped && !origin && (
        <View className="gap-3">
          <TextField
            label="Your area or postcode"
            value={typed}
            onChangeText={setTyped}
            placeholder="e.g. Taman Molek or 81100"
          />
          <Button title="Search this area" loading={locating} onPress={onTyped} />
          <Button
            title="Use my phone's location"
            variant="secondary"
            onPress={async () => {
              setLocating(true);
              const r = await locateWithGps();
              setLocating(false);
              if (r.ok) {
                setOrigin(r.origin);
                setMessage(null);
              } else setMessage(r.message);
            }}
          />
        </View>
      )}

      {message && <Text className="text-red-700">{message}</Text>}
      {requestError && <Text className="text-red-700">{requestError}</Text>}
      {!canStart && (
        <View className="gap-2 rounded-2xl border border-line bg-card p-4">
          <Text className="text-sm text-muted">Tell us your symptoms first so a doctor knows how to help.</Text>
          <Button title="Describe my symptoms" variant="secondary" onPress={() => router.replace('/symptoms')} />
        </View>
      )}
      {locating && !needTyped && <ActivityIndicator color="#0F766E" />}

      {origin && search.isLoading && <ActivityIndicator color="#0F766E" />}
      {search.isError && <Text className="text-red-700">Could not load doctors. Please try again.</Text>}

      {search.data && (
        <>
          <Text className="text-sm text-muted">
            {search.data.anywhere
              ? search.data.doctors.length > 0
                ? 'No doctors within 50 km. Showing online doctors anywhere.'
                : 'No doctors are online right now.'
              : `${search.data.doctors.length} doctor${search.data.doctors.length === 1 ? '' : 's'} within ${search.data.radiusKm} km`}
          </Text>
          {search.data.doctors.length > 1 && (
            <Chips label="Sort by" options={SORTS} value={sort} onChange={(v) => setSort(v ?? 'nearest')} />
          )}
        </>
      )}
    </View>
  );

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <FlatList
        data={sorted}
        keyExtractor={(d) => d.id}
        ListHeaderComponent={header}
        contentContainerClassName="gap-3 px-6 pb-10 pt-6"
        keyboardShouldPersistTaps="handled"
        renderItem={({ item }) => (
          <DoctorCard
            doctor={item}
            onStart={canStart ? () => startConsult(item) : undefined}
            starting={requestingId === item.id}
          />
        )}
        ListFooterComponent={
          <View className="mt-3 gap-3">
            <View className="rounded-2xl border border-line bg-card p-4">
              <Text className="text-sm text-muted">In an emergency, call 999.</Text>
            </View>
            <Button title="Back" variant="secondary" onPress={() => router.back()} />
          </View>
        }
      />
    </SafeAreaView>
  );
}
