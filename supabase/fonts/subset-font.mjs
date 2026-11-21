// Usage: node subset.mjs <input.ttf> <output.ttf>
import fs from 'node:fs';
import subsetFont from 'subset-font';

const [input, output] = process.argv.slice(2);

// Characters to keep: ASCII, common CJK/fullwidth punctuation, GB2312 (Simplified, levels 1+2),
// and Big5 frequently-used (Traditional) characters. Covers nearly all Chinese names.
const chars = new Set();
for (let c = 0x20; c < 0x7f; c++) chars.add(String.fromCharCode(c));
for (const c of '。，、；：？！“”‘’（）《》【】—…·「」『』 ') chars.add(c);

function decodeRange(encoding, hiFrom, hiTo, loFrom, loTo) {
  const dec = new TextDecoder(encoding);
  for (let hi = hiFrom; hi <= hiTo; hi++) {
    for (let lo = loFrom; lo <= loTo; lo++) {
      const s = dec.decode(new Uint8Array([hi, lo]));
      if (s.length === 1 && s !== '�') chars.add(s);
    }
  }
}
decodeRange('gbk', 0xb0, 0xf7, 0xa1, 0xfe);   // GB2312 hanzi (level 1 + 2)
decodeRange('big5', 0xa4, 0xc6, 0x40, 0x7e);  // Big5 frequently used hanzi
decodeRange('big5', 0xa4, 0xc6, 0xa1, 0xfe);

const text = [...chars].join('');
const out = await subsetFont(fs.readFileSync(input), text, {
  targetFormat: 'sfnt',
  variationAxes: { wght: 400 },   // pin the variable font to Regular (no variation tables needed)
});
fs.writeFileSync(output, out);
console.log(`characters kept: ${chars.size}; output ${(out.length / 1024).toFixed(0)} KB`);
