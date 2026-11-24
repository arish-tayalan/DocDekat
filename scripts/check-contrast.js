// Checks that text colours in src/theme/tokens.js reach 4.5:1 (WCAG AA) on the colours they sit on.
// Run: node scripts/check-contrast.js
const { light, dark } = require('../src/theme/tokens');

const lum = (hex) => {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((v) =>
    v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4,
  );
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const ratio = (a, b) => {
  const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
};

// [text colour, background colour]
const PAIRS = [
  ['ink', 'bg'], ['ink', 'card'], ['ink', 'primary-light'],
  ['muted', 'bg'], ['muted', 'card'], ['muted', 'primary-light'],
  ['primary', 'bg'], ['primary', 'card'], ['primary', 'primary-light'],
  ['accent-ink', 'accent'], ['accent-ink', 'accent-pressed'],
  ['header-ink', 'header'], ['header-muted', 'header'],
  ['alert-ink', 'alert-bg'],
  ['danger', 'bg'], ['danger', 'card'],
  ['gold-fg', 'gold-bg'], ['silver-fg', 'silver-bg'], ['bronze-fg', 'bronze-bg'],
  ['accent', 'bg'], ['accent', 'card'], // amber used as link/text colour
];

let failed = 0;
for (const [name, palette] of [['light', light], ['dark', dark]]) {
  for (const [fg, bg] of PAIRS) {
    const r = ratio(palette[fg], palette[bg]);
    const ok = r >= 4.5;
    if (!ok) failed++;
    console.log(`${ok ? 'ok  ' : 'FAIL'} ${name.padEnd(5)} ${fg} on ${bg}: ${r.toFixed(2)}`);
  }
}
console.log(failed ? `\n${failed} pair(s) below 4.5:1` : '\nAll text pairs pass 4.5:1');
process.exit(failed ? 1 : 0);
