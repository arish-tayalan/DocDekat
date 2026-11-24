export type ColorName =
  | 'bg' | 'card' | 'line' | 'ink' | 'muted' | 'primary' | 'primary-light' | 'icon'
  | 'header' | 'header-ink' | 'header-muted' | 'pattern'
  | 'accent' | 'accent-pressed' | 'accent-ink' | 'ring' | 'online'
  | 'alert-bg' | 'alert-ink' | 'danger' | 'track'
  | 'gold-bg' | 'gold-fg' | 'silver-bg' | 'silver-fg' | 'bronze-bg' | 'bronze-fg';
export type Palette = Record<ColorName, string>;
export const light: Palette;
export const dark: Palette;
export const patternOpacity: { light: number; dark: number };
export const fonts: Record<400 | 600 | 700 | 800 | 900, string>;
export const radius: { card: number; sheet: number; button: number; field: number; banner: number };
export const spacing: { screen: number; gap: number };
export const borderWidth: number;
export const minTouch: number;
