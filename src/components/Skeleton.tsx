import { useEffect, useRef } from 'react';
import { Animated, Platform, View } from 'react-native';

import { useTheme } from '@/theme/ThemeProvider';

// Grey blocks that gently pulse while real content loads. Used instead of spinners.
// (Respects screen readers: the group is announced once as "Loading".)
function usePulse() {
  const v = useRef(new Animated.Value(0.25)).current;
  useEffect(() => {
    const loop = Animated.loop(
      Animated.sequence([
        Animated.timing(v, { toValue: 0.5, duration: 800, useNativeDriver: Platform.OS !== 'web' }),
        Animated.timing(v, { toValue: 0.25, duration: 800, useNativeDriver: Platform.OS !== 'web' }),
      ]),
    );
    loop.start();
    return () => loop.stop();
  }, [v]);
  return v;
}

export function SkeletonBar({ width = '100%', height = 14 }: { width?: number | `${number}%`; height?: number }) {
  const opacity = usePulse();
  const { c } = useTheme();
  // Animated.View takes a plain style (no className), so the colour comes from the theme here
  return <Animated.View style={{ opacity, width, height, borderRadius: height / 2, backgroundColor: c.track }} />;
}

// A card-shaped placeholder with a title line and a few text lines.
export function SkeletonCard({ lines = 2 }: { lines?: number }) {
  return (
    <View
      accessible
      accessibilityLabel="Loading"
      accessibilityRole="progressbar"
      className="gap-3 rounded-card border-[1.5px] border-line bg-card p-4"
    >
      <SkeletonBar width="55%" height={16} />
      {Array.from({ length: lines }, (_, i) => (
        <SkeletonBar key={i} width={i === lines - 1 ? '75%' : '100%'} height={12} />
      ))}
    </View>
  );
}

export function SkeletonList({ count = 3, lines = 2 }: { count?: number; lines?: number }) {
  return (
    <View className="gap-3">
      {Array.from({ length: count }, (_, i) => (
        <SkeletonCard key={i} lines={lines} />
      ))}
    </View>
  );
}
