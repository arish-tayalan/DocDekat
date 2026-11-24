import { Switch } from 'react-native';

import { useTheme } from '@/theme/ThemeProvider';

// An on/off switch in the theme's colours (amber when on).
export function AppSwitch(props: { value: boolean; onValueChange: (v: boolean) => void; disabled?: boolean }) {
  const { c } = useTheme();
  return (
    <Switch
      {...props}
      trackColor={{ false: c.track, true: c.accent }}
      thumbColor={props.value ? c['accent-ink'] : c.card}
      ios_backgroundColor={c.track}
    />
  );
}
