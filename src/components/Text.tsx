import { useTheme } from '@/theme/ThemeProvider';
import { Text as RNText, TextInput as RNTextInput, type TextInputProps, type TextProps } from 'react-native';

import { fonts } from '@/theme/tokens';

// Nunito ships one font file per weight, and phones do not pick the right file from `font-extrabold` alone.
// So these two wrappers read the weight class (font-semibold, font-extrabold, font-extrabold, font-black)
// and set the matching Nunito file. Use them instead of the react-native Text and TextInput.
function familyFor(className?: string) {
  if (className) {
    if (/\bfont-black\b/.test(className)) return fonts[900];
    if (/\bfont-extrabold\b/.test(className)) return fonts[800];
    if (/\bfont-extrabold\b/.test(className)) return fonts[700];
    if (/\bfont-(semibold|medium)\b/.test(className)) return fonts[600];
  }
  return fonts[400];
}

export function Text({ style, ...props }: TextProps & { className?: string }) {
  // fontWeight 'normal': the weight is already inside the chosen font file
  return <RNText {...props} style={[{ fontFamily: familyFor(props.className), fontWeight: 'normal' }, style]} />;
}

export function TextInput({ style, ...props }: TextInputProps & { className?: string }) {
  const { c } = useTheme();
  return (
    <RNTextInput
      placeholderTextColor={c.muted}
      {...props}
      style={[{ fontFamily: fonts[400], fontWeight: 'normal' }, style]}
    />
  );
}
