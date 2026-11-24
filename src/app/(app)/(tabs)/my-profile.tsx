import { useRouter } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { KeyboardAvoidingView, Platform, ScrollView, View } from 'react-native';
import { Text } from '@/components/Text';
import { SafeAreaView } from 'react-native-safe-area-context';

import { AppearanceSection } from '@/components/AppearanceSection';
import { AppSwitch } from '@/components/AppSwitch';
import { Button } from '@/components/Button';
import { Checkbox } from '@/components/Checkbox';
import { Chips } from '@/components/Chips';
import { NotificationsSwitch } from '@/components/NotificationsSwitch';
import { PerformanceSection } from '@/components/TierCard';
import { TextField } from '@/components/TextField';
import { useAuth } from '@/lib/auth';
import {
  ageFromDob,
  BLOOD_TYPES,
  dobInputToIso,
  formatDobInput,
  isoToDobInput,
  missingOptionalHealth,
  SEX_OPTIONS,
  useHealth,
  useSaveHealth,
  type PatientHealth,
} from '@/lib/health';
import { supabase } from '@/lib/supabase';
import { SkeletonCard } from '@/components/Skeleton';

const BLOOD_OPTIONS = BLOOD_TYPES.map((b) => ({ value: b, label: b }));

// Optional number field: '' -> null, otherwise must be inside [min, max].
// Loose check: 9 to 15 digits, optional +, spaces and dashes.
function isValidPhone(text: string): boolean {
  const t = text.trim();
  return /^\+?[0-9\s-]+$/.test(t) && t.replace(/\D/g, '').length >= 9 && t.replace(/\D/g, '').length <= 15;
}

function parseNumber(text: string, label: string, min: number, max: number): number | null {
  const t = text.trim();
  if (!t) return null;
  const n = Number(t);
  if (Number.isNaN(n) || n < min || n > max) throw new Error(`${label} must be between ${min} and ${max}.`);
  return n;
}

export default function Profile() {
  const router = useRouter();
  const { profile, session, signOut, refreshProfile } = useAuth();
  const isPatient = profile?.role === 'patient';
  const userId = session?.user.id;

  const health = useHealth(isPatient ? userId : undefined);
  const saveHealth = useSaveHealth(userId);

  // Form state. Everything is text while typing; we convert on save.
  const [fullName, setFullName] = useState('');
  const [phone, setPhone] = useState('');
  const [dob, setDob] = useState('');
  const [sex, setSex] = useState<PatientHealth['sex']>(null);
  const [blood, setBlood] = useState<PatientHealth['blood_type']>(null);
  const [height, setHeight] = useState('');
  const [weight, setWeight] = useState('');
  const [allergies, setAllergies] = useState('');
  const [noAllergies, setNoAllergies] = useState(false);
  const [conditions, setConditions] = useState('');
  const [emName, setEmName] = useState('');
  const [emRelation, setEmRelation] = useState('');
  const [emPhone, setEmPhone] = useState('');
  const [share, setShare] = useState(true);

  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);

  // Fill the form once when data arrives (not again after saving, or we would erase edits).
  const hydratedProfile = useRef(false);
  const hydratedHealth = useRef(false);

  useEffect(() => {
    if (profile && !hydratedProfile.current) {
      hydratedProfile.current = true;
      setFullName(profile.full_name);
      setPhone(profile.phone ?? '');
    }
  }, [profile]);

  useEffect(() => {
    if (!health.isSuccess || hydratedHealth.current) return;
    hydratedHealth.current = true;
    const h = health.data;
    if (!h) return; // nothing saved yet: keep empty form, share switch defaults to on
    setDob(isoToDobInput(h.date_of_birth));
    setSex(h.sex);
    setBlood(h.blood_type);
    setHeight(h.height_cm?.toString() ?? '');
    setWeight(h.weight_kg?.toString() ?? '');
    setAllergies(h.allergies.join(', '));
    setNoAllergies(h.allergies.length === 0); // a saved row with no allergies means "none known"
    setConditions(h.conditions);
    setEmName(h.emergency_name ?? '');
    setEmRelation(h.emergency_relation ?? '');
    setEmPhone(h.emergency_phone ?? '');
    setShare(h.share_with_doctor);
  }, [health.isSuccess, health.data]);

  async function onSave() {
    setError(null);
    setSaved(false);
    if (!userId) return;
    if (!fullName.trim()) return setError('Please enter your full name.');

    let values: PatientHealth | null = null;
    if (isPatient) {
      try {
        // Required: only what a doctor needs to start safely (age, sex, allergies).
        if (!dob.trim()) throw new Error('Please enter your date of birth.');
        if (!sex) throw new Error('Please choose your sex.');
        if (!noAllergies && !allergies.trim()) {
          throw new Error('Please list your allergies, or tick "No known allergies".');
        }
        // Optional, but must look right when filled in.
        if (phone.trim() && !isValidPhone(phone)) throw new Error('Please check your phone number, for example +60 12-345 6789.');
        if (emPhone.trim() && !isValidPhone(emPhone)) throw new Error('Please check the emergency contact phone number.');
        if (emPhone.trim() && !emName.trim()) throw new Error('Please add the emergency contact name too.');

        values = {
          date_of_birth: dobInputToIso(dob),
          allergies_reviewed: true,
          sex,
          blood_type: blood,
          height_cm: parseNumber(height, 'Height (cm)', 30, 250),
          weight_kg: parseNumber(weight, 'Weight (kg)', 2, 400),
          allergies: noAllergies
            ? []
            : allergies
                .split(',')
                .map((a) => a.trim())
                .filter(Boolean),
          conditions: conditions.trim(),
          emergency_name: emName.trim() || null,
          emergency_relation: emRelation.trim() || null,
          emergency_phone: emPhone.trim() || null,
          share_with_doctor: share,
        };
      } catch (e) {
        return setError(e instanceof Error ? e.message : 'Please check the form.');
      }
    }

    setSaving(true);
    try {
      const { error: profileError } = await supabase
        .from('profiles')
        .update({ full_name: fullName.trim(), phone: phone.trim() || null })
        .eq('id', userId);
      if (profileError) throw profileError;
      if (values) await saveHealth.mutateAsync(values);
      await refreshProfile();
      setSaved(true);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not save. Please try again.');
    } finally {
      setSaving(false);
    }
  }

  let age: number | null = null;
  try {
    age = ageFromDob(dobInputToIso(dob));
  } catch {
    // still typing or invalid: show no age
  }

  return (
    <SafeAreaView edges={['top']} className="flex-1 bg-bg">
      <KeyboardAvoidingView className="flex-1" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
        <ScrollView contentContainerClassName="gap-4 px-6 pb-10 pt-6" keyboardShouldPersistTaps="handled">
          <View>
            <Text className="text-2xl font-black text-ink">{isPatient ? 'Health profile' : 'Profile'}</Text>
            <Text className="mt-1 text-muted">{session?.user.email}</Text>
          </View>

          {profile?.role === 'doctor' && userId && <PerformanceSection userId={userId} />}

          <TextField label="Full name" value={fullName} onChangeText={setFullName} autoComplete="name" />
          <TextField
            label="Phone"
            value={phone}
            onChangeText={setPhone}
            keyboardType="phone-pad"
            placeholder="+60 12-345 6789"
          />
          {isPatient && (
            <Text className="-mt-2 text-xs text-muted">* required to talk to a doctor. The rest is optional.</Text>
          )}

          {isPatient && !health.isLoading && missingOptionalHealth(health.data).length > 0 && (
            <View className="gap-1 rounded-card border-[1.5px] border-line bg-primary-light p-4">
              <Text className="font-semibold text-primary">Help your doctor help you</Text>
              <Text className="text-sm text-ink">
                Optional, but it makes consults safer: add {missingOptionalHealth(health.data).join(', ')}.
              </Text>
            </View>
          )}

          {isPatient && health.isLoading && <SkeletonCard />}

          {isPatient && health.isError && (
            <Text className="text-danger">Could not load your health profile. Pull to retry by reopening this tab.</Text>
          )}

          {isPatient && !health.isLoading && (
            <>
              <Text className="mt-2 text-lg font-extrabold text-ink">About you</Text>
              <TextField
                label={age !== null ? `Date of birth * (age ${age})` : 'Date of birth *'}
                value={dob}
                onChangeText={(t) => setDob(formatDobInput(t))}
                placeholder="DD/MM/YYYY"
                keyboardType="number-pad"
                maxLength={10}
              />
              <Chips label="Sex *" options={SEX_OPTIONS} value={sex} onChange={setSex} />
              <Chips label="Blood type" options={BLOOD_OPTIONS} value={blood} onChange={setBlood} />
              <View className="flex-row gap-3">
                <View className="flex-1">
                  <TextField label="Height (cm)" value={height} onChangeText={setHeight} keyboardType="decimal-pad" placeholder="170" />
                </View>
                <View className="flex-1">
                  <TextField label="Weight (kg)" value={weight} onChangeText={setWeight} keyboardType="decimal-pad" placeholder="65" />
                </View>
              </View>

              <Text className="mt-2 text-lg font-extrabold text-ink">Medical</Text>
              <Checkbox label="No known allergies *" checked={noAllergies} onChange={setNoAllergies} />
              {!noAllergies && (
                <TextField
                  label="Allergies * (separate with commas)"
                  value={allergies}
                  onChangeText={setAllergies}
                  placeholder="Penicillin, peanuts"
                />
              )}
              <TextField
                label="Conditions & current medicines (optional)"
                value={conditions}
                onChangeText={setConditions}
                placeholder="e.g. Asthma; Metformin 500mg twice daily"
                multiline
                numberOfLines={4}
                textAlignVertical="top"
                className="min-h-[110px] py-3"
              />

              <Text className="mt-2 text-lg font-extrabold text-ink">Emergency contact</Text>
              <TextField label="Name" value={emName} onChangeText={setEmName} />
              <TextField
                label="Relationship"
                value={emRelation}
                onChangeText={setEmRelation}
                placeholder="Spouse, parent, friend"
              />
              <TextField
                label="Phone"
                value={emPhone}
                onChangeText={setEmPhone}
                keyboardType="phone-pad"
                placeholder="+60 12-345 6789"
              />

              <View className="flex-row items-center gap-3 rounded-card border-[1.5px] border-line bg-card p-4">
                <View className="flex-1">
                  <Text className="font-semibold text-ink">Share with my doctor</Text>
                  <Text className="mt-0.5 text-xs text-muted">
                    Only a doctor in your active consult can see this, and only while this is on.
                  </Text>
                </View>
                <AppSwitch value={share} onValueChange={setShare} />
              </View>
            </>
          )}

          <AppearanceSection />

          {userId && <NotificationsSwitch userId={userId} />}

          {error && <Text className="text-danger">{error}</Text>}
          {saved && <Text className="text-primary">Saved.</Text>}

          <Button title="Save" onPress={onSave} loading={saving} />
          <Button title="Past consults" variant="secondary" onPress={() => router.push('/history')} />
          <Button title="Log out" variant="secondary" onPress={signOut} />

          <Text className="mt-2 text-center text-xs text-muted">
            Sample data only. In an emergency, call 999.
          </Text>
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}
