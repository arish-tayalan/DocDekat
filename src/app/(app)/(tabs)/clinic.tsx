import { useEffect, useRef, useState } from 'react';
import { KeyboardAvoidingView, Platform, Pressable, ScrollView, View } from 'react-native';
import { Text } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { Button } from '@/components/Button';
import { Chips } from '@/components/Chips';
import { DoctorStatusBanner } from '@/components/DoctorStatusBanner';
import { TextField } from '@/components/TextField';
import { useAuth } from '@/lib/auth';
import {
  findFromAddress,
  findFromCurrentLocation,
  reverseArea,
  SPECIALTIES,
  useMyDoctor,
  useSaveDoctor,
  type FoundPlace,
} from '@/lib/doctor';
import { Icon } from '@/components/Icon';
import { SkeletonCard } from '@/components/Skeleton';

const OTHER = 'Other';
const SPECIALTY_OPTIONS = [...SPECIALTIES, OTHER].map((s) => ({ value: s, label: s }));

// A found place plus whether the doctor has confirmed it is the right one.
type Place = FoundPlace & { confirmed: boolean };

export default function Clinic() {
  const { profile, session } = useAuth();
  const userId = session?.user.id;
  const isDoctor = profile?.role === 'doctor';

  const doctor = useMyDoctor(userId, isDoctor);
  const save = useSaveDoctor(userId);

  const [mmc, setMmc] = useState('');
  const [specialty, setSpecialty] = useState<string | null>(null); // a chip value, or OTHER
  const [otherSpecialty, setOtherSpecialty] = useState('');
  const [clinicName, setClinicName] = useState('');
  const [address, setAddress] = useState('');
  const [place, setPlace] = useState<Place | null>(null);
  const [locationDirty, setLocationDirty] = useState(false); // true once we found a new location
  const [online, setOnline] = useState(false);

  const [finding, setFinding] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);

  // Fill the form once from the saved row (not again after saving, or we would erase edits).
  const hydrated = useRef(false);
  useEffect(() => {
    if (!doctor.isSuccess || hydrated.current) return;
    hydrated.current = true;
    const d = doctor.data;
    if (!d) return;
    setMmc(d.mmc_number ?? '');
    if (d.specialty && (SPECIALTIES as readonly string[]).includes(d.specialty)) {
      setSpecialty(d.specialty);
    } else if (d.specialty) {
      setSpecialty(OTHER);
      setOtherSpecialty(d.specialty);
    }
    setClinicName(d.clinic_name ?? '');
    setAddress(d.clinic_address ?? '');
    setOnline(d.is_online);
    if (d.clinic_lat != null && d.clinic_lng != null) {
      const { clinic_lat: lat, clinic_lng: lng } = d;
      setPlace({ lat, lng, area: 'Loading area...', confirmed: true });
      reverseArea(lat, lng).then((area) => setPlace((p) => (p ? { ...p, area } : p)));
    }
  }, [doctor.isSuccess, doctor.data]);

  async function runFind(finder: () => Promise<FoundPlace>) {
    setError(null);
    setSaved(false);
    setFinding(true);
    try {
      const found = await finder();
      setPlace({ ...found, confirmed: false }); // doctor must confirm before saving
      setLocationDirty(true);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not find the location.');
    } finally {
      setFinding(false);
    }
  }

  async function onSave() {
    setError(null);
    setSaved(false);
    const specialtyText = specialty === OTHER ? otherSpecialty.trim() : specialty;

    if (!mmc.trim()) return setError('Please enter your MMC number.');
    if (!specialtyText) return setError('Please choose your specialty.');
    if (!clinicName.trim()) return setError('Please enter your clinic name.');
    if (!address.trim()) return setError('Please enter your clinic address.');
    if (!place) return setError('Please find your clinic location first.');
    if (!place.confirmed) return setError('Please confirm that the clinic area shown is correct.');

    setSaving(true);
    try {
      await save.mutateAsync({
        exists: !!doctor.data,
        input: {
          mmc_number: mmc.trim(),
          specialty: specialtyText,
          clinic_name: clinicName.trim(),
          clinic_address: address.trim(),
          is_online: doctor.data?.verified ? online : false,
          ...(locationDirty ? { location: { lat: place.lat, lng: place.lng } } : {}),
        },
      });
      setLocationDirty(false);
      setSaved(true);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not save. Please try again.');
    } finally {
      setSaving(false);
    }
  }

  if (!isDoctor) {
    return (
      <SafeAreaView edges={['top']} className="flex-1 bg-bg px-6 pt-6">
        <Text className="text-muted">This page is for doctors.</Text>
      </SafeAreaView>
    );
  }

  const verified = !!doctor.data?.verified;

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <KeyboardAvoidingView className="flex-1" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
        <ScrollView contentContainerClassName="gap-4 px-6 pb-10 pt-6" keyboardShouldPersistTaps="handled">
          <View>
            <Text className="text-2xl font-black text-ink">Clinic details</Text>
            <Text className="mt-1 text-muted">Shown to patients once you are verified. * required</Text>
          </View>

          {doctor.isLoading && <SkeletonCard />}
          {doctor.isError && <Text className="text-danger">Could not load your clinic details.</Text>}

          {!doctor.isLoading && (
            <>
              <DoctorStatusBanner doctor={doctor.data} showLink={false} />

              <TextField
                label="MMC number *"
                value={mmc}
                onChangeText={setMmc}
                autoCapitalize="characters"
                placeholder="Malaysian Medical Council registration no."
              />

              <Chips label="Specialty *" options={SPECIALTY_OPTIONS} value={specialty} onChange={setSpecialty} />
              {specialty === OTHER && (
                <TextField label="Your specialty *" value={otherSpecialty} onChangeText={setOtherSpecialty} />
              )}

              <TextField label="Clinic name *" value={clinicName} onChangeText={setClinicName} />
              <TextField
                label="Clinic address *"
                value={address}
                onChangeText={(t) => {
                  setAddress(t);
                  // The address changed, so the found location must be checked again.
                  setPlace((p) => (p ? { ...p, confirmed: false } : p));
                }}
                placeholder="Street, area, postcode, city"
                multiline
                numberOfLines={3}
                textAlignVertical="top"
                className="min-h-[84px] py-3"
              />

              <Text className="text-lg font-extrabold text-ink">Clinic location *</Text>
              <Button
                title="Find from address"
                variant="secondary"
                loading={finding}
                onPress={() => {
                  if (!address.trim()) return setError('Please type the clinic address first.');
                  runFind(() => findFromAddress(address.trim()));
                }}
              />
              <Button
                title="Use my current location"
                variant="secondary"
                loading={finding}
                onPress={() => runFind(findFromCurrentLocation)}
              />
              <Text className="-mt-2 text-xs text-muted">
                Only use your current location if you are at the clinic right now. Never use your home.
              </Text>

              {place && (
                <View
                  className={`gap-2 rounded-card border-[1.5px] p-4 ${
                    place.confirmed ? 'border-primary bg-primary-light' : 'border-line bg-card'
                  }`}
                >
                  <View className="flex-row items-center gap-2">
                    <Icon name="location-outline" size={20} tone="icon" />
                    <Text className="font-semibold text-ink">{place.confirmed ? 'Clinic location' : 'We found this area'}</Text>
                  </View>
                  <Text className="text-ink">{place.area}</Text>
                  <Text className="text-xs text-muted">
                    {place.lat.toFixed(5)}, {place.lng.toFixed(5)}
                  </Text>
                  {place.confirmed ? (
                    <Text className="font-semibold text-primary">Confirmed</Text>
                  ) : (
                    <>
                      <Text className="text-sm text-muted">
                        Is this where your clinic is? If not, edit the address and search again.
                      </Text>
                      <Button
                        title="Yes, this is my clinic"
                        onPress={() => setPlace((p) => (p ? { ...p, confirmed: true } : p))}
                      />
                    </>
                  )}
                </View>
              )}

              {/* The whole card is the button, so it is easy to tap. */}
              <Pressable
                accessibilityRole="switch"
                accessibilityState={{ checked: verified && online, disabled: !verified }}
                disabled={!verified}
                onPress={() => {
                  setSaved(false);
                  setOnline((v) => !v);
                }}
                className={`min-h-[64px] flex-row items-center gap-3 rounded-card border-[1.5px] p-4 ${
                  verified && online ? 'border-primary bg-primary-light' : 'border-line bg-card'
                } ${verified ? '' : 'opacity-60'}`}
              >
                <View className="flex-1">
                  <Text className="font-semibold text-ink">Online for patients</Text>
                  <Text className="mt-0.5 text-xs text-muted">
                    {!verified
                      ? 'Available after your MMC number is verified.'
                      : online
                        ? 'You are set to online. Tap Save to apply.'
                        : 'Tap to go online, then Save, to receive consult requests.'}
                  </Text>
                </View>
                <View
                  className={`h-8 w-14 justify-center rounded-full px-1 ${
                    verified && online ? 'items-end bg-accent' : 'items-start bg-track'
                  }`}
                >
                  <View className={`h-6 w-6 rounded-full ${verified && online ? 'bg-accent-ink' : 'bg-card'}`} />
                </View>
              </Pressable>

              {error && <Text className="text-danger">{error}</Text>}
              {saved && <Text className="text-primary">Saved.</Text>}

              <Button title="Save clinic details" onPress={onSave} loading={saving} />
            </>
          )}
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}
