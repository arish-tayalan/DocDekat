import { Ionicons } from '@expo/vector-icons';
import { useState } from 'react';
import { Pressable, Text, TextInput, View, type TextInputProps } from 'react-native';

type Props = Omit<TextInputProps, 'secureTextEntry' | 'autoComplete' | 'textContentType'> & {
  label: string;
  // 'new-password' on sign-up, 'current-password' on login, so phone password managers offer the right thing
  kind: 'new' | 'current';
  hint?: string; // the rules, shown under the field before anyone submits
  error?: string | null; // shown next to the field (red), not only in a pop-up
};

// A password box with an eye button inside it. Hidden by default; the button switches between hidden and visible.
export function PasswordField({ label, kind, hint, error, className, ...inputProps }: Props) {
  const [visible, setVisible] = useState(false);

  return (
    <View className="gap-1.5">
      <Text className="text-sm font-medium text-ink">{label}</Text>
      <View className="justify-center">
        <TextInput
          {...inputProps}
          secureTextEntry={!visible}
          autoCapitalize="none"
          autoCorrect={false}
          spellCheck={false}
          autoComplete={kind === 'new' ? 'new-password' : 'current-password'}
          textContentType={kind === 'new' ? 'newPassword' : 'password'}
          placeholderTextColor="#7A8985"
          accessibilityLabel={label}
          accessibilityHint={hint}
          // pr-12 keeps typed text clear of the eye button (44px wide)
          className={`min-h-[48px] rounded-xl border bg-card pl-4 pr-12 text-ink ${
            error ? 'border-red-700' : 'border-line'
          } ${className ?? ''}`}
        />
        <Pressable
          onPress={() => setVisible((v) => !v)}
          accessibilityRole="button"
          accessibilityLabel={visible ? 'Hide password' : 'Show password'}
          hitSlop={4}
          className="absolute right-0 h-12 w-12 items-center justify-center"
        >
          <Ionicons name={visible ? 'eye-off-outline' : 'eye-outline'} size={22} color="#4B5B57" />
        </Pressable>
      </View>
      {error ? (
        <Text accessibilityRole="alert" className="text-sm text-red-700">
          {error}
        </Text>
      ) : hint ? (
        <Text className="text-xs text-muted">{hint}</Text>
      ) : null}
    </View>
  );
}
