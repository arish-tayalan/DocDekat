// Edge Function: render-record
//
// Builds the watermarked PDF for an issued record and stores it in the PRIVATE "records" bucket.
//
// SECURITY
//   * The caller must send their login token (Authorization: Bearer <user JWT>). We verify it
//     with Supabase Auth (auth.getUser) - JWT verification at the gateway is off in config.toml
//     (verify_jwt = false) so that this check is the single, explicit gate.
//   * The caller must be BOTH the record's issuing doctor AND the doctor of the record's consult.
//   * The PDF is built from what is stored in the database, never from anything the caller sends
//     (the request only carries a record id).
//   * IDEMPOTENT: if the record already has a file, we return it and change nothing. The file path
//     is deterministic (issued/<patient_id>/<record_id>.pdf), uploads never overwrite, and the
//     database only accepts the path once (set_record_file).
//   * Uses the service-role key that Supabase injects into the function. It is never in the app.

import { createClient } from 'npm:@supabase/supabase-js@2';
import { PDFDocument, StandardFonts, rgb, degrees, type PDFFont } from 'npm:pdf-lib@1.17.1';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Standard PDF fonts only handle Latin text; replace anything else so drawing never throws.
function safe(text: unknown): string {
  return String(text ?? '').replace(/[^\x20-\x7E -ÿ–—‘’“”•]/g, '?');
}

function wrap(text: string, font: PDFFont, size: number, maxWidth: number): string[] {
  const lines: string[] = [];
  for (const para of safe(text).split(/\r?\n/)) {
    let line = '';
    for (const word of para.split(/\s+/).filter(Boolean)) {
      const test = line ? `${line} ${word}` : word;
      if (font.widthOfTextAtSize(test, size) <= maxWidth) line = test;
      else {
        if (line) lines.push(line);
        line = word;
      }
    }
    lines.push(line);
  }
  return lines;
}

// deno-lint-ignore no-explicit-any
async function buildPdf(rec: any): Promise<Uint8Array> {
  const pdf = await PDFDocument.create();
  const font = await pdf.embedFont(StandardFonts.Helvetica);
  const bold = await pdf.embedFont(StandardFonts.HelveticaBold);
  const teal = rgb(0.059, 0.463, 0.431);
  const ink = rgb(0.063, 0.125, 0.11);
  const muted = rgb(0.294, 0.357, 0.341);

  const W = 595;
  const H = 842;
  const M = 50;
  let page = pdf.addPage([W, H]);
  let y = H - M;

  const watermark = (p: typeof page) => {
    if (!rec.watermark) return;
    p.drawText(safe(rec.watermark), {
      x: 80,
      y: 280,
      size: 58,
      font: bold,
      color: rgb(0.75, 0.2, 0.2),
      opacity: 0.22,
      rotate: degrees(40),
    });
  };
  watermark(page);

  const ensure = (needed: number) => {
    if (y - needed < M + 40) {
      page = pdf.addPage([W, H]);
      watermark(page);
      y = H - M;
    }
  };
  const text = (t: string, opts: { size?: number; bold?: boolean; color?: ReturnType<typeof rgb>; gap?: number } = {}) => {
    const size = opts.size ?? 11;
    const f = opts.bold ? bold : font;
    for (const line of wrap(t, f, size, W - 2 * M)) {
      ensure(size + 4);
      page.drawText(line, { x: M, y: y - size, size, font: f, color: opts.color ?? ink });
      y -= size + 4;
    }
    y -= opts.gap ?? 0;
  };

  const TYPE_TITLE: Record<string, string> = {
    mc: 'Medical Certificate (MC)',
    prescription: 'Prescription',
    note: 'Consultation Summary',
  };

  // Letterhead band: DocDekat (small) and the document type on top, the CLINIC NAME large below.
  // (The watermark is separate and always says exactly SAMPLE – NOT VALID.)
  const white = rgb(1, 1, 1);
  const typeTitle = safe(TYPE_TITLE[rec.type] ?? 'Record');
  page.drawRectangle({ x: 0, y: H - 96, width: W, height: 96, color: teal });
  page.drawText('DocDekat', { x: M, y: H - 30, size: 12, font: bold, color: white });
  page.drawText(typeTitle, {
    x: W - M - bold.widthOfTextAtSize(typeTitle, 12),
    y: H - 30,
    size: 12,
    font: bold,
    color: white,
  });
  const clinicName = safe(rec.doctor_clinic || 'Clinic');
  let clinicSize = 24;
  while (clinicSize > 12 && bold.widthOfTextAtSize(clinicName, clinicSize) > W - 2 * M) clinicSize -= 1;
  page.drawText(clinicName, { x: M, y: H - 68, size: clinicSize, font: bold, color: white });
  y = H - 126;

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
      text(`${i + 1}. ${it.name}${bits ? ` - ${bits}` : ''}`, { bold: false });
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

  // Signature block: who issued it (name, MMC number, clinic)
  y -= 14;
  ensure(90);
  page.drawLine({ start: { x: M, y }, end: { x: M + 220, y }, thickness: 0.7, color: ink });
  y -= 6;
  text(rec.doctor_name ?? '-', { bold: true });
  if (rec.doctor_mmc) text(`MMC No. ${rec.doctor_mmc}`);
  if (rec.doctor_clinic) text(rec.doctor_clinic, { color: muted });
  text('Issued through DocDekat', { size: 9, color: muted });

  // Footer on every page
  const pages = pdf.getPages();
  pages.forEach((p, i) => {
    p.drawLine({ start: { x: M, y: 52 }, end: { x: W - M, y: 52 }, thickness: 0.5, color: muted });
    p.drawText(safe(`Record ${rec.id}  |  Version ${rec.version}  |  Page ${i + 1} of ${pages.length}`), {
      x: M, y: 38, size: 8, font, color: muted,
    });
    p.drawText('Prototype with sample data. Not a real medical document. In an emergency, call 999.', {
      x: M, y: 26, size: 8, font, color: muted,
    });
  });

  return await pdf.save();
}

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
  if (!rec) return json({ error: 'Record not found.' }, 404);

  // 3. Must be the issuing doctor AND the consult's doctor (an unknown record gets the same 403
  //    as someone else's, so ids cannot be probed).
  const { data: consult } = await admin.from('consults').select('doctor_id').eq('id', rec.consult_id).maybeSingle();
  if (rec.doctor_id !== uid || !consult || consult.doctor_id !== uid) {
    return json({ error: 'Only the consult\'s doctor can create this file.' }, 403);
  }
  if (!['mc', 'prescription', 'note'].includes(rec.type)) return json({ error: 'Unsupported record type.' }, 400);

  // 4. Idempotent: already has a file -> nothing to do.
  if (rec.file_path) return json({ path: rec.file_path, created: false });

  // 5. Build, upload (never overwrite), attach.
  const path = `issued/${rec.patient_id}/${rec.id}.pdf`;
  try {
    const bytes = await buildPdf(rec);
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
