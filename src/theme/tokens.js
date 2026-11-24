// DocDekat theme: "Warm Batik" (light) and "Batik at night" (dark).
//
// THE ONE PLACE to change colours, fonts, corner radius and spacing. Everything else reads from here:
//   * tailwind.config.js turns these into class names (bg-bg, text-ink, bg-accent, rounded-card, ...)
//   * src/theme/ThemeProvider.tsx switches between `light` and `dark` at run time
//   * code that needs a raw colour (icons, spinners, switches) calls useTheme().c
//
// Plain CommonJS on purpose, so the Tailwind config (which Node reads) can import it too.
// Every text colour below was checked for at least 4.5:1 contrast on the colours it sits on
// (run `node scripts/check-contrast.js`).

/** @type {Record<string, string>} */
const light = {
  bg: '#FBF7F0', // warm sand page background
  card: '#FFFFFF',
  line: '#EFE3CE', // card borders (1.5px)
  ink: '#2A2118', // main text
  muted: '#6B5B47', // secondary text
  primary: '#134E4A', // deep teal: links, selected borders, headings accents
  'primary-light': '#F6EBD9', // icon tiles and soft highlights
  icon: '#0F766E', // teal icons
  header: '#134E4A', // top banner
  'header-ink': '#FFFFFF', // text on the banner
  'header-muted': '#F3E9D8', // secondary text on the banner
  pattern: '#F3E9D8', // batik pattern colour (drawn at `patternOpacity`)
  accent: '#B45309', // amber: Find, Log in, Start consult
  'accent-pressed': '#92400E',
  'accent-ink': '#FFFFFF', // text on amber
  ring: '#D9A441', // gold ring around the logo and avatars
  online: '#16A34A',
  'alert-bg': '#FDF0DC', // emergency strip
  'alert-ink': '#7A3E08',
  danger: '#B42318', // error text
  track: '#A39682', // switch track when off
  'gold-bg': '#FBEFD9',
  'gold-fg': '#8A4A0B',
  'silver-bg': '#E7EBEF',
  'silver-fg': '#3F4A55',
  'bronze-bg': '#F5E3D8',
  'bronze-fg': '#7A3B1D',
};

/** @type {Record<string, string>} */
const dark = {
  bg: '#0E1A19',
  card: '#172524',
  line: '#2A3A38',
  ink: '#F3E9D8',
  muted: '#B7A88F',
  primary: '#5EEAD4', // teal-mint
  'primary-light': '#1F3633',
  icon: '#5EEAD4',
  header: '#0F3B38',
  'header-ink': '#F3E9D8',
  'header-muted': '#C9BBA2',
  pattern: '#D9A441',
  accent: '#F2A54A', // lighter amber
  'accent-pressed': '#D98B2C',
  'accent-ink': '#1F1205',
  ring: '#D9A441',
  online: '#4ADE80',
  'alert-bg': '#2A1414',
  'alert-ink': '#F4A7A7',
  danger: '#FCA5A5',
  track: '#64746B',
  'gold-bg': '#3A2A10',
  'gold-fg': '#F2C879',
  'silver-bg': '#2A3138',
  'silver-fg': '#CBD5DE',
  'bronze-bg': '#3A2217',
  'bronze-fg': '#F0B596',
};

module.exports = {
  light,
  dark,
  // How strong the batik pattern is drawn on the banner
  patternOpacity: { light: 0.15, dark: 0.12 },
  // Nunito comes in several files, one per weight. Text.tsx picks the file from the font-* class.
  fonts: {
    400: 'Nunito_400Regular',
    600: 'Nunito_600SemiBold',
    700: 'Nunito_700Bold',
    800: 'Nunito_800ExtraBold',
    900: 'Nunito_900Black',
  },
  radius: { card: 18, sheet: 24, button: 999, field: 14, banner: 40 }, // px
  spacing: { screen: 24, gap: 16 }, // px (screen = side padding)
  borderWidth: 1.5, // card borders
  minTouch: 44, // smallest tappable size
};
