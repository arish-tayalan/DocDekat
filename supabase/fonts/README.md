# Fonts for the record PDFs

The `render-record` Edge Function prints Latin text with the built-in Helvetica. When a record
contains **Chinese** or **Tamil** (names, clinic, medicines...), it downloads these fonts from the
private `fonts` Storage bucket (service role only):

| File | What it is |
|---|---|
| `NotoSansSC-Subset.ttf` | Noto Sans SC (Regular), reduced to ~9,000 characters: ASCII, CJK punctuation, GB2312 (Simplified, levels 1+2) and the common Big5 (Traditional) set. ~3 MB. |
| `NotoSansTamil-Regular.ttf` | Noto Sans Tamil Regular, unchanged. |

Rare characters outside that set print as an empty box. Other scripts (Arabic/Jawi, Devanagari...)
print as `?`.

## Licence and sources
Both fonts are from the Noto project and are licensed under the **SIL Open Font License 1.1**
(free to use, embed and redistribute; see the upstream repositories for the full text).

* Noto Sans SC: `google/fonts` -> `ofl/notosanssc/NotoSansSC[wght].ttf` (variable font, pinned to weight 400)
* Noto Sans Tamil: `notofonts/notofonts.github.io` -> `fonts/NotoSansTamil/hinted/ttf/NotoSansTamil-Regular.ttf`

## Rebuilding the Chinese subset
`subset-font.mjs` made `NotoSansSC-Subset.ttf`. In an empty temporary folder (not inside this repo):

```
npm install subset-font@2
node subset-font.mjs NotoSansSC[wght].ttf NotoSansSC-Subset.ttf
```

## Uploading to Supabase
```
npx supabase storage cp --experimental --remote supabase/fonts/NotoSansSC-Subset.ttf ss:///fonts/NotoSansSC-Subset.ttf
npx supabase storage cp --experimental --remote supabase/fonts/NotoSansTamil-Regular.ttf ss:///fonts/NotoSansTamil-Regular.ttf
```
(The `fonts` bucket is created by migration `20261125100000_records_address_fonts.sql`.)

## Why the Chinese font is embedded whole
pdf-lib's own glyph subsetting drops glyphs for this font (tested), so the already-subset file is
embedded as-is. A PDF with Chinese text is therefore about 2 MB; Latin-only PDFs stay tiny.
