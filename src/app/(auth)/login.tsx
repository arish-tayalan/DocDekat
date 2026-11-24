import { Link } from 'expo-router';
import { useState } from 'react';
import { KeyboardAvoidingView, Platform, Pressable, ScrollView, View } from 'react-native';
import { Text } from '@/components/Text';

import { BatikHeader } from '@/components/BatikHeader';
import { Button } from '@/components/Button';
import { Logo } from '@/components/Logo';
import { PasswordField } from '@/components/PasswordField';
import { TextField } from '@/components/TextField';
import { supabase } from '@/lib/supabase';
import { useBannerStatusBar } from '@/theme/useStatusBarStyle';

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

  useBannerStatusBar();

  return (
    <KeyboardAvoidingView className="flex-1 bg-bg" behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
      <ScrollView contentContainerClassName="flex-grow" keyboardShouldPersistTaps="handled">
        <BatikHeader>
          <View className="items-center gap-2 pb-2 pt-4">
            <Logo size={84} />
            <Text className="mt-1 text-3xl font-black text-header-ink">DocDekat</Text>
            <Text className="text-lg font-extrabold text-header-ink">Doctors near you</Text>
            <Text className="text-center text-header-muted">Talk to a doctor nearby, when you need one.</Text>
          </View>
        </BatikHeader>

        <View className="gap-4 px-6 py-8">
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

          {error && <Text className="text-danger">{error}</Text>}

          <Button title="Log in" onPress={onLogin} loading={busy} />

          <Link href="/signup" asChild>
            <Pressable accessibilityRole="link" className="min-h-[44px] items-center justify-center">
              <Text className="text-center font-extrabold text-primary">New here? Create an account</Text>
            </Pressable>
          </Link>

          <Text className="mt-4 text-center text-xs text-muted">
            Prototype with sample data only. In an emergency, call 999.
          </Text>
        </View>
      </ScrollView>
    </KeyboardAvoidingView>
  );
}
