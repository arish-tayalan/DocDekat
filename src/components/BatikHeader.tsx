import { View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import Svg, { Circle, Defs, Ellipse, Pattern, Rect } from 'react-native-svg';

import { useTheme } from '@/theme/ThemeProvider';
import { radius } from '@/theme/tokens';

const TILE = 44;

// Kawung batik motif: four ovals around a centre dot, repeated. Drawn as an SVG pattern.
function Kawung({ color, opacity }: { color: string; opacity: number }) {
  return (
    <Svg width="100%" height="100%" style={{ position: 'absolute', top: 0, left: 0, right: 0, bottom: 0 }}>
      <Defs>
        <Pattern id="kawung" width={TILE} height={TILE} patternUnits="userSpaceOnUse">
          <Ellipse cx={22} cy={9} rx={5.5} ry={9} fill={color} fillOpacity={opacity} />
          <Ellipse cx={22} cy={35} rx={5.5} ry={9} fill={color} fillOpacity={opacity} />
          <Ellipse cx={9} cy={22} rx={9} ry={5.5} fill={color} fillOpacity={opacity} />
          <Ellipse cx={35} cy={22} rx={9} ry={5.5} fill={color} fillOpacity={opacity} />
          <Circle cx={22} cy={22} r={2.6} fill={color} fillOpacity={opacity} />
        </Pattern>
      </Defs>
      <Rect x={0} y={0} width="100%" height="100%" fill="url(#kawung)" />
    </Svg>
  );
}

// The teal banner at the top of Home and Login: curved bottom, batik pattern, content on top.
// It also paints behind the phone's status bar, so the safe-area padding is added here.
export function BatikHeader({ children, minHeight }: { children: React.ReactNode; minHeight?: number }) {
  const { c, patternOpacity } = useTheme();
  const insets = useSafeAreaInsets();
  return (
    <View
      className="overflow-hidden bg-header"
      style={{ borderBottomLeftRadius: radius.banner, borderBottomRightRadius: radius.banner, minHeight }}
    >
      <Kawung color={c.pattern} opacity={patternOpacity} />
      <View style={{ paddingTop: insets.top + 20 }} className="px-6 pb-8">
        {children}
      </View>
    </View>
  );
}
