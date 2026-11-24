import Svg, { Circle, Path, Rect } from 'react-native-svg';

// DocDekat mark: a map pin with a medical cross, in a sand circle with a gold ring.
// The colours are the same in light and dark mode (it always sits on the teal banner).
export function Logo({ size = 72 }: { size?: number }) {
  return (
    <Svg width={size} height={size} viewBox="0 0 72 72" accessibilityLabel="DocDekat logo">
      <Circle cx={36} cy={36} r={33.5} fill="#F6EBD9" stroke="#D9A441" strokeWidth={3} />
      <Path
        d="M36 14c-8.3 0-15 6.5-15 14.6 0 10.4 15 28.4 15 28.4s15-18 15-28.4C51 20.5 44.3 14 36 14z"
        fill="#134E4A"
      />
      <Rect x={33.2} y={21.5} width={5.6} height={14} rx={1.6} fill="#F6EBD9" />
      <Rect x={29} y={25.7} width={14} height={5.6} rx={1.6} fill="#F6EBD9" />
    </Svg>
  );
}
