import { Link } from 'expo-router';
import { useState } from 'react';
import { KeyboardAvoidingView, Platform, ScrollView, Text, View } from 'react-native';

import { Button } from '@/components/Button';
import { PasswordField } from '@/components/PasswordField';
import { TextField } from '@/components/TextField';
import { supabase } from '@/lib/supabase';

export default function Login() {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function onLogin() {
    setError(null);
    setBusy(true);
    const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
    setBusy(false);
    // On success the auth provider sees the new session and the router moves us to the app.
    if (error) setError(error.message);
  }

  return (
    <KeyboardAvoidingView className="flex-1 bg-bg" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
      <ScrollView contentContainerClassName="flex-grow justify-center gap-4 px-6 py-10" keyboardShouldPersistTaps="handled">
        <View className="mb-2">
          <Text className="text-3xl font-bold text-ink">DocDekat</Text>
          <Text className="mt-1 text-muted">Log in to talk to a doctor nearby.</Text>
        </View>

        <TextField
          label="Email"
          value={email}
          onChangeText={setEmail}
          autoCapitalize="none"
          autoComplete="email"
          keyboardType="email-address"
          placeholder="you@example.com"
        />
        <PasswordField
          label="Password"
          kind="current"
          value={password}
          onChangeText={setPassword}
          placeholder="Your password"
          returnKeyType="go"
          onSubmitEditing={onLogin}
        />

        {error && <Text className="text-red-700">{error}</Text>}

        <Button title="Log in" onPress={onLogin} loading={busy} />

        <Link href="/signup" className="mt-2 text-center text-primary">
          New here? Create an account
        </Link>

        <Text className="mt-6 text-center text-xs text-muted">
          Prototype with sample data only. In an emergency, call 999.
        </Text>
      </ScrollView>
    </KeyboardAvoidingView>
  );
}
