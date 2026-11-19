/** @type {import('tailwindcss').Config} */
module.exports = {
  // The app is light-only for now. "class" also stops NativeWind's web build from crashing
  // ("Cannot manually set color scheme, as dark mode is type 'media'").
  darkMode: 'class',
  content: ['./src/**/*.{js,jsx,ts,tsx}'],
  presets: [require('nativewind/preset')],
  theme: {
    extend: {
      // DocDekat palette (from CLAUDE.md)
      colors: {
        bg: '#F4F7F6',
        card: '#FFFFFF',
        ink: '#10201C',
        muted: '#4B5B57',
        line: '#CBD5D2',
        primary: { DEFAULT: '#0F766E', pressed: '#0B5A54', light: '#E3F1EF' },
        gold: { bg: '#FBEFD9', fg: '#8A4A0B' },
        silver: { bg: '#E7EBEF', fg: '#3F4A55' },
        bronze: { bg: '#F5E3D8', fg: '#7A3B1D' },
      },
    },
  },
  plugins: [],
};
