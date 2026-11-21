// Edge Function: render-record
//
// Builds the watermarked PDF for an issued record and stores it in the PRIVATE "records" bucket.
//
// SECURITY
//   * The caller must send their login token (Authorization: Bearer <user JWT>). We verify it
//     with Supabase Auth (auth.getUser) - JWT verification at the gateway is off in config.toml
//     (verify_jwt = false) so that this check is the single, explicit gate.
//   * The caller must be BOTH the record's issuing doctor AND the doctor of the record's consult.
//     An unknown record id gets the same 403 as someone else's, so ids cannot be probed.
//   * The PDF is built from what is stored in the database, never from anything the caller sends
//     (the request only carries a record id).
//   * IDEMPOTENT: if the record already has a file, we return it and change nothing. The file path
//     is deterministic (issued/<patient_id>/<record_id>.pdf), uploads never overwrite, and the
//     database only accepts the path once (set_record_file).
//   * Uses the service-role key that Supabase injects into the function. It is never in the app.
//
// FONTS
//   Latin text uses the built-in Helvetica. Chinese and Tamil text needs real fonts: Noto Sans SC
//   (pre-subset to ~9,000 common characters) and Noto Sans Tamil, kept in the private "fonts"
//   bucket and downloaded only when a record actually contains those scripts.

import 'npm:regenerator-runtime@0.14.1/runtime.js'; // fontkit's Indic shaper (Tamil) needs this global
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';
import fontkit from 'npm:@pdf-lib/fontkit@1.1.1';
import { PDFDocument, StandardFonts, rgb, degrees, type PDFFont, type PDFPage } from 'npm:pdf-lib@1.17.1';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// ---- Scripts and fonts ---------------------------------------------------------------------

type Script = 'latin' | 'han' | 'tamil' | 'other';

// What Helvetica (WinAnsi) can print.
const LATIN = /[\x20-\x7E -ÿ–—‘’“”•]/;
const HAN = /[⺀-鿿豈-﫿　-〿＀-￯]/;
const TAMIL = /[஀-௿]/;

function scriptOf(ch: string): Script {
  if (LATIN.test(ch)) return 'latin';
  if (TAMIL.test(ch)) return 'tamil';
  if (HAN.test(ch)) return 'han';
  return 'other';
}

// Fonts are downloaded at most once per warm function instance.
const fontBytes = new Map<string, Uint8Array>();
async function downloadFont(admin: SupabaseClient, name: string): Promise<Uint8Array> {
  const cached = fontBytes.get(name);
  if (cached) return cached;
  const { data, error } = await admin.storage.from('fonts').download(name);
  if (error || !data) throw new Error(`font ${name} unavailable`);
  const bytes = new Uint8Array(await data.arrayBuffer());
  fontBytes.set(name, bytes);
  return bytes;
}

type Fonts = { regular: PDFFont; bold: PDFFont; han: PDFFont | null; tamil: PDFFont | null };
type Run = { font: PDFFont; text: string };

function recordText(rec: any): string {
  return JSON.stringify([rec.title, rec.patient_name, rec.doctor_name, rec.doctor_mmc, rec.doctor_clinic, rec.doctor_address, rec.details]);
}

async function loadFonts(pdf: PDFDocument, admin: SupabaseClient, rec: any): Promise<Fonts> {
  const regular = await pdf.embedFont(StandardFonts.Helvetica);
  const bold = await pdf.embedFont(StandardFonts.HelveticaBold);
  const fonts: Fonts = { regular, bold, han: null, tamil: null };

  const all = recordText(rec);
  const scripts = new Set([...all].map(scriptOf));
  pdf.registerFontkit(fontkit);
  try {
    if (scripts.has('han')) {
      // pdf-lib's own glyph subsetting drops glyphs for this font, so embed the (already subset) file whole.
      fonts.han = await pdf.embedFont(await downloadFont(admin, 'NotoSansSC-Subset.ttf'), { subset: false });
    }
    if (scripts.has('tamil')) {
      fonts.tamil = await pdf.embedFont(await downloadFont(admin, 'NotoSansTamil-Regular.ttf'), { subset: true });
    }
  } catch (e) {
    // Missing font files: carry on; those characters become "?" instead of failing the record.
    console.error('font load failed', e instanceof Error ? e.message : e);
  }
  return fonts;
}

// Split text into runs, each drawn with the font for its script. Unprintable characters become "?".
function runsOf(text: string, fonts: Fonts, bold: boolean): Run[] {
  const runs: Run[] = [];
  const push = (font: PDFFont, ch: string) => {
    const last = runs[runs.length - 1];
    if (last && last.font === font) last.text += ch;
    else runs.push({ font, text: ch });
  };
  for (const ch of String(text ?? '')) {
    const s = scriptOf(ch);
    if (s === 'latin') push(bold ? fonts.bold : fonts.regular, ch);
    else if (s === 'han' && fonts.han) push(fonts.han, ch);
    else if (s === 'tamil' && fonts.tamil) push(fonts.tamil, ch);
    else push(bold ? fonts.bold : fonts.regular, '?');
  }
  return runs;
}

function widthOf(text: string, fonts: Fonts, size: number, bold: boolean): number {
  return runsOf(text, fonts, bold).reduce((w, r) => w + r.font.widthOfTextAtSize(r.text, size), 0);
}

function drawMixed(
  page: PDFPage, text: string, fonts: Fonts,
  o: { x: number; y: number; size: number; bold?: boolean; color: ReturnType<typeof rgb> },
) {
  let x = o.x;
  for (const r of runsOf(text, fonts, !!o.bold)) {
    page.drawText(r.text, { x, y: o.y, size: o.size, font: r.font, color: o.color });
    x += r.font.widthOfTextAtSize(r.text, o.size);
  }
}

// Tokens: every Chinese character on its own (no spaces to break on), words, and single spaces.
function tokens(text: string): string[] {
  const out: string[] = [];
  let word = '';
  for (const ch of text) {
    if (/\s/.test(ch)) {
      if (word) out.push(word);
      word = '';
      out.push(' ');
    } else if (HAN.test(ch)) {
      if (word) out.push(word);
      word = '';
      out.push(ch);
    } else {
      word += ch;
    }
  }
  if (word) out.push(word);
  return out;
}

function wrap(text: string, fonts: Fonts, size: number, bold: boolean, maxWidth: number): string[] {
  const lines: string[] = [];
  for (const para of String(text ?? '').split(/\r?\n/)) {
    let line = '';
    for (const tok of tokens(para)) {
      if (tok === ' ' && line === '') continue;
      const test = line + tok;
      if (widthOf(test, fonts, size, bold) <= maxWidth || line === '') line = test;
      else {
        lines.push(line.trimEnd());
        line = tok === ' ' ? '' : tok;
      }
    }
    lines.push(line.trimEnd());
  }
  return lines;
}

function fit(text: string, fonts: Fonts, size: number, bold: boolean, maxWidth: number): string {
  let t = text;
  while (t.length > 1 && widthOf(t, fonts, size, bold) > maxWidth) t = t.slice(0, -1);
  return t === text ? t : `${t.trimEnd()}...`;
}

// ---- The PDF ---------------------------------------------------------------------------------

// deno-lint-ignore no-explicit-any
async function buildPdf(rec: any, admin: SupabaseClient): Promise<Uint8Array> {
  const pdf = await PDFDocument.create();
  const fonts = await loadFonts(pdf, admin, rec);
  const teal = rgb(0.059, 0.463, 0.431);
  const ink = rgb(0.063, 0.125, 0.11);
  const muted = rgb(0.294, 0.357, 0.341);
  const white = rgb(1, 1, 1);

  const W = 595;
  const H = 842;
  const M = 50;
  let page = pdf.addPage([W, H]);
  let y = H - M;

  // The watermark is always Latin text (SAMPLE – NOT VALID), drawn diagonally on every page.
  const drawWatermark = (p: PDFPage) => {
    if (!rec.watermark) return;
    p.drawText(String(rec.watermark), {
      x: 80, y: 280, size: 58, font: fonts.bold, color: rgb(0.75, 0.2, 0.2), opacity: 0.22, rotate: degrees(40),
    });
  };
  drawWatermark(page);

  const ensure = (needed: number) => {
    if (y - needed < M + 40) {
      page = pdf.addPage([W, H]);
      drawWatermark(page);
      y = H - M;
    }
  };
  const text = (t: string, opts: { size?: number; bold?: boolean; color?: ReturnType<typeof rgb>; gap?: number } = {}) => {
    const size = opts.size ?? 11;
    for (const line of wrap(t, fonts, size, !!opts.bold, W - 2 * M)) {
      ensure(size + 4);
      drawMixed(page, line, fonts, { x: M, y: y - size, size, bold: opts.bold, color: opts.color ?? ink });
      y -= size + 4;
    }
    y -= opts.gap ?? 0;
  };

  const TYPE_TITLE: Record<string, string> = {
    mc: 'Medical Certificate (MC)',
    prescription: 'Prescription',
    note: 'Consultation Summary',
  };

  // Letterhead band: DocDekat + document type on top, the CLINIC NAME large, then its address.
  // (The watermark is separate and always says exactly SAMPLE – NOT VALID.)
  const typeTitle = TYPE_TITLE[rec.type] ?? 'Record';
  page.drawRectangle({ x: 0, y: H - 100, width: W, height: 100, color: teal });
  drawMixed(page, 'DocDekat', fonts, { x: M, y: H - 28, size: 12, bold: true, color: white });
  drawMixed(page, typeTitle, fonts, {
    x: W - M - widthOf(typeTitle, fonts, 12, true), y: H - 28, size: 12, bold: true, color: white,
  });
  const clinicName = String(rec.doctor_clinic || 'Clinic');
  let clinicSize = 24;
  while (clinicSize > 12 && widthOf(clinicName, fonts, clinicSize, true) > W - 2 * M) clinicSize -= 1;
  drawMixed(page, fit(clinicName, fonts, clinicSize, true, W - 2 * M), fonts, {
    x: M, y: H - 62, size: clinicSize, bold: true, color: white,
  });
  if (rec.doctor_address) {
    drawMixed(page, fit(String(rec.doctor_address).replace(/\s*\n\s*/g, ', '), fonts, 9, false, W - 2 * M), fonts, {
      x: M, y: H - 84, size: 9, color: white,
    });
  }
  y = H - 130;

  text(rec.title, { size: 16, bold: true, gap: 6 });
  text(`Patient: ${rec.patient_name ?? '-'}`, { gap: 2 });
  const issued = new Date(rec.created_at).toLocaleString('en-MY', { timeZone: 'Asia/Kuala_Lumpur', dateStyle: 'medium', timeStyle: 'short' });
  text(`Date: ${issued} (Malaysia time)`, { gap: 10 });

  const d = rec.details ?? {};
  if (rec.type === 'mc') {
    text(
      `This is to certify that ${rec.patient_name ?? 'the patient'} was seen by ${rec.doctor_name ?? 'the doctor'} through DocDekat ` +
        `and is unfit for duty for ${d.days} day${d.days === 1 ? '' : 's'}, from ${d.from_date} to ${d.to_date} (inclusive).`,
      { size: 12, gap: 8 },
    );
    if (d.reason) text(`Reason: ${d.reason}`, { gap: 8 });
  } else if (rec.type === 'prescription') {
    text('Medicines', { size: 13, bold: true, gap: 4 });
    (d.items ?? []).forEach((it: Record<string, string>, i: number) => {
      const bits = [it.dose, it.frequency, it.duration ? `for ${it.duration}` : ''].filter(Boolean).join(', ');
      text(`${i + 1}. ${it.name}${bits ? ` - ${bits}` : ''}`);
      if (it.notes) text(`    Note: ${it.notes}`, { color: muted });
      y -= 3;
    });
  } else {
    text('Summary', { size: 13, bold: true, gap: 2 });
    text(d.summary ?? '', { gap: 8 });
    if (d.advice) {
      text('Advice', { size: 13, bold: true, gap: 2 });
      text(d.advice, { gap: 8 });
    }
    if (d.follow_up) {
      text('Follow-up', { size: 13, bold: true, gap: 2 });
      text(d.follow_up, { gap: 8 });
    }
  }

  // Signature block: who issued it (name, MMC number, clinic, address)
  y -= 14;
  ensure(100);
  page.drawLine({ start: { x: M, y }, end: { x: M + 220, y }, thickness: 0.7, color: ink });
  y -= 6;
  text(rec.doctor_name ?? '-', { bold: true });
  if (rec.doctor_mmc) text(`MMC No. ${rec.doctor_mmc}`);
  if (rec.doctor_clinic) text(rec.doctor_clinic, { color: muted });
  if (rec.doctor_address) text(String(rec.doctor_address).replace(/\s*\n\s*/g, ', '), { size: 9, color: muted });
  text('Issued through DocDekat', { size: 9, color: muted });

  // Footer on every page
  const pages = pdf.getPages();
  pages.forEach((p, i) => {
    p.drawLine({ start: { x: M, y: 52 }, end: { x: W - M, y: 52 }, thickness: 0.5, color: muted });
    drawMixed(p, `Record ${rec.id}  |  Version ${rec.version}  |  Page ${i + 1} of ${pages.length}`, fonts, {
      x: M, y: 38, size: 8, color: muted,
    });
    drawMixed(p, 'Prototype with sample data. Not a real medical document. In an emergency, call 999.', fonts, {
      x: M, y: 26, size: 8, color: muted,
    });
  });

  return await pdf.save();
}

// ---- Request handling --------------------------------------------------------------------------

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json({ error: 'Use POST.' }, 405);

  // 1. Who is calling? Verify their login token with Supabase Auth.
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '').trim();
  if (!token) return json({ error: 'Please log in.' }, 401);

  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: who, error: authError } = await admin.auth.getUser(token);
  if (authError || !who?.user) return json({ error: 'Please log in again.' }, 401);
  const uid = who.user.id;

  // 2. Which record?
  let recordId = '';
  try {
    recordId = String((await req.json())?.record_id ?? '');
  } catch {
    return json({ error: 'Send {"record_id": "..."}.' }, 400);
  }
  if (!UUID.test(recordId)) return json({ error: 'Invalid record id.' }, 400);

  const { data: rec, error: recError } = await admin.from('records').select('*').eq('id', recordId).maybeSingle();
  if (recError) return json({ error: 'Could not load the record.' }, 500);

  // 3. Must be the issuing doctor AND the consult's doctor. A record that does not exist gets the
  //    very same 403, so nobody can find out which ids exist.
  const forbidden = () => json({ error: 'Only the consult\'s doctor can create this file.' }, 403);
  if (!rec) return forbidden();
  const { data: consult } = await admin.from('consults').select('doctor_id').eq('id', rec.consult_id).maybeSingle();
  if (rec.doctor_id !== uid || !consult || consult.doctor_id !== uid) return forbidden();
  if (!['mc', 'prescription', 'note'].includes(rec.type)) return json({ error: 'Unsupported record type.' }, 400);

  // 4. Idempotent: already has a file -> nothing to do.
  if (rec.file_path) return json({ path: rec.file_path, created: false });

  // 5. Build, upload (never overwrite), attach.
  const path = `issued/${rec.patient_id}/${rec.id}.pdf`;
  try {
    const bytes = await buildPdf(rec, admin);
    const { error: upError } = await admin.storage.from('records').upload(path, bytes, {
      contentType: 'application/pdf',
      upsert: false,
    });
    // "already exists" = an earlier or parallel call got there first: fine, same record, same path.
    if (upError && !/exists|duplicate/i.test(upError.message)) {
      console.error('upload failed', upError.message);
      return json({ error: 'Could not store the file.' }, 500);
    }
    const { error: setError } = await admin.rpc('set_record_file', { p_id: rec.id, p_path: path });
    if (setError) {
      console.error('set_record_file failed', setError.message);
      return json({ error: 'Could not attach the file.' }, 500);
    }
  } catch (e) {
    console.error('render failed', e instanceof Error ? e.message : e);
    return json({ error: 'Could not create the PDF.' }, 500);
  }

  return json({ path, created: true });
});
