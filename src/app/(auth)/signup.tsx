import { Link } from 'expo-router';
import { useState } from 'react';
import { KeyboardAvoidingView, Platform, Pressable, ScrollView, Text, View } from 'react-native';

import { Button } from '@/components/Button';
import { TextField } from '@/components/TextField';
import { supabase } from '@/lib/supabase';

type SignupRole = 'patient' | 'doctor';

const ROLES: { value: SignupRole; label: string; hint: string }[] = [
  { value: 'patient', label: "I'm a patient", hint: 'Find a doctor near me' },
  { value: 'doctor', label: "I'm a doctor", hint: 'Receive patient requests' },
];

export default function Signup() {
  const [role, setRole] = useState<SignupRole>('patient');
  const [fullName, setFullName] = useState('');
  const [phone, setPhone] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  async function onSignup() {
    setError(null);
    setNotice(null);
    if (!fullName.trim()) return setError('Please enter your full name.');
    if (password.length < 6) return setError('Password must be at least 6 characters.');

    setBusy(true);
    // role/full_name/phone travel as metadata; a database trigger turns them into a profiles row.
    const { data, error } = await supabase.auth.signUp({
      email: email.trim(),
      password,
      options: { data: { role, full_name: fullName.trim(), phone: phone.trim() } },
    });
    setBusy(false);

    if (error) return setError(error.message);
    // If email confirmation is switched on in Supabase there is no session yet.
    if (!data.session) setNotice('Account created. Check your email to confirm, then log in.');
  }

  return (
    <KeyboardAvoidingView className="flex-1 bg-bg" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
      <ScrollView contentContainerClassName="flex-grow justify-center gap-4 px-6 py-10" keyboardShouldPersistTaps="handled">
        <View className="mb-2">
          <Text className="text-3xl font-bold text-ink">Create account</Text>
          <Text className="mt-1 text-muted">Choose how you will use DocDekat.</Text>
        </View>

        <View className="flex-row gap-3">
          {ROLES.map((r) => {
            const selected = role === r.value;
            return (
              <Pressable
                key={r.value}
                onPress={() => setRole(r.value)}
                className={`min-h-[72px] flex-1 justify-center rounded-2xl border p-3 ${
                  selected ? 'border-primary bg-primary-light' : 'border-line bg-card'
                }`}
              >
                <Text className={`font-semibold ${selected ? 'text-primary' : 'text-ink'}`}>{r.label}</Text>
                <Text className="mt-0.5 text-xs text-muted">{r.hint}</Text>
              </Pressable>
            );
          })}
        </View>

        <TextField label="Full name" value={fullName} onChangeText={setFullName} autoComplete="name" />
        <TextField
          label="Phone (optional)"
          value={phone}
          onChangeText={setPhone}
          keyboardType="phone-pad"
          placeholder="+60 12-345 6789"
        />
        <TextField
          label="Email"
          value={email}
          onChangeText={setEmail}
          autoCapitalize="none"
          autoComplete="email"
          keyboardType="email-address"
        />
        <TextField
          label="Password"
          value={password}
          onChangeText={setPassword}
          secureTextEntry
          autoCapitalize="none"
          placeholder="At least 6 characters"
        />

        {error && <Text className="text-red-700">{error}</Text>}
        {notice && <Text className="text-primary">{notice}</Text>}

        <Button title="Sign up" onPress={onSignup} loading={busy} />

        <Link href="/login" className="mt-2 text-center text-primary">
          Already have an account? Log in
        </Link>
      </ScrollView>
    </KeyboardAvoidingView>
  );
}
