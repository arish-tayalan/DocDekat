import AsyncStorage from '@react-native-async-storage/async-storage';
import { vars } from 'nativewind';
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { Platform, useColorScheme, View } from 'react-native';

import { dark, light, patternOpacity, type ColorName, type Palette } from './tokens';

export type ThemePref = 'system' | 'light' | 'dark';
export type Scheme = 'light' | 'dark';

const STORAGE_KEY = 'docdekat.theme';

type Theme = {
  pref: ThemePref;
  setPref: (p: ThemePref) => void;
  scheme: Scheme; // what is actually showing
  c: Palette; // raw colours for icons, spinners and switches
  patternOpacity: number;
};

const ThemeContext = createContext<Theme | null>(null);

// CSS variable name for a colour, e.g. 'primary-light' -> '--c-primary-light'
const varName = (name: string) => `--c-${name}`;
const toVars = (p: Palette) =>
  Object.fromEntries((Object.keys(p) as ColorName[]).map((k) => [varName(k), p[k]]));
const LIGHT_VARS = vars(toVars(light));
const DARK_VARS = vars(toVars(dark));

// Wrap the whole app in this. It decides light or dark, remembers the choice on this device
// (AsyncStorage: on a phone it is app storage, on the web it is localStorage) and sets the colour
// variables that every Tailwind class reads. Changing the choice re-colours the app at once.
export function ThemeProvider({ children }: { children: ReactNode }) {
  const system = useColorScheme(); // follows the phone / browser setting
  const [pref, setPrefState] = useState<ThemePref>('system');

  useEffect(() => {
    AsyncStorage.getItem(STORAGE_KEY)
      .then((v) => {
        if (v === 'light' || v === 'dark' || v === 'system') setPrefState(v);
      })
      .catch(() => {}); // no storage: just stay on "System"
  }, []);

  const setPref = useCallback((p: ThemePref) => {
    setPrefState(p);
    AsyncStorage.setItem(STORAGE_KEY, p).catch(() => {});
  }, []);

  const scheme: Scheme = pref === 'system' ? (system === 'dark' ? 'dark' : 'light') : pref;
  const palette = scheme === 'dark' ? dark : light;

  // On the web, also put the variables on <html>, so anything drawn outside the app's root view
  // (pop-ups, the page behind the app when you over-scroll) is coloured too.
  useEffect(() => {
    if (Platform.OS !== 'web' || typeof document === 'undefined') return;
    const root = document.documentElement;
    (Object.keys(palette) as ColorName[]).forEach((k) => root.style.setProperty(varName(k), palette[k]));
    root.style.backgroundColor = palette.bg;
    document.body.style.backgroundColor = palette.bg;
    root.style.colorScheme = scheme;
    root.setAttribute('data-theme', scheme);
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', palette.header);
  }, [palette, scheme]);

  const value = useMemo<Theme>(
    () => ({ pref, setPref, scheme, c: palette, patternOpacity: patternOpacity[scheme] }),
    [pref, setPref, scheme, palette],
  );

  return (
    <ThemeContext.Provider value={value}>
      <View style={[{ flex: 1 }, scheme === 'dark' ? DARK_VARS : LIGHT_VARS]}>{children}</View>
    </ThemeContext.Provider>
  );
}

export function useTheme(): Theme {
  const t = useContext(ThemeContext);
  if (!t) throw new Error('useTheme must be used inside <ThemeProvider>');
  return t;
}
