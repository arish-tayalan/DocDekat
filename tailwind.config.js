const { light, radius } = require('./src/theme/tokens');

// Every colour is a CSS variable (--c-<name>) whose value comes from src/theme/tokens.js.
// ThemeProvider sets the variables for the current theme, so a class like `bg-card` is white in light
// mode and dark teal in dark mode, with no per-screen changes. Add or change colours in tokens.js only.
const colors = Object.fromEntries(Object.keys(light).map((name) => [name, `var(--c-${name})`]));

/** @type {import('tailwindcss').Config} */
module.exports = {
  // Dark mode is handled by ThemeProvider (variables), not by `dark:` classes.
  // "class" also stops NativeWind's web build from crashing ("Cannot manually set color scheme").
  darkMode: 'class',
  content: ['./src/**/*.{js,jsx,ts,tsx}'],
  presets: [require('nativewind/preset')],
  theme: {
    extend: {
      colors,
      borderRadius: {
        card: `${radius.card}px`,
        sheet: `${radius.sheet}px`,
        field: `${radius.field}px`,
        banner: `${radius.banner}px`,
      },
    },
  },
  plugins: [],
};
