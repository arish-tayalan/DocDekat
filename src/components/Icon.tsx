import { Ionicons } from '@expo/vector-icons';

import { useTheme } from '@/theme/ThemeProvider';
import type { ColorName } from '@/theme/tokens';

type Props = {
  name: React.ComponentProps<typeof Ionicons>['name'];
  size?: number;
  /** A colour NAME from the theme (not a hex), so the icon follows light and dark mode. */
  tone?: ColorName;
};

// An icon coloured from the theme. Use this instead of Ionicons with a hard-coded colour.
export function Icon({ name, size = 20, tone = 'icon' }: Props) {
  const { c } = useTheme();
  return <Ionicons name={name} size={size} color={c[tone]} />;
}
