import { useFocusEffect } from 'expo-router';
import { setStatusBarStyle } from 'expo-status-bar';
import { useCallback } from 'react';

import { useTheme } from './ThemeProvider';

// Screens with the dark teal banner at the very top (Home, Login) need light status-bar icons in both
// themes. Other screens use the normal ones. This switches while the screen is showing, then puts it back.
export function useBannerStatusBar() {
  const { scheme } = useTheme();
  useFocusEffect(
    useCallback(() => {
      setStatusBarStyle('light');
      return () => setStatusBarStyle(scheme === 'dark' ? 'light' : 'dark');
    }, [scheme]),
  );
}
