import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect } from 'react';

import { channelName, type Consult } from '@/lib/consults';
import { openFileFrom } from '@/lib/openFile';
import { supabase } from '@/lib/supabase';

export type RecordType = 'mc' | 'prescription' | 'note' | 'lab';

export const RECORD_LABEL: Record<RecordType, string> = {
  mc: 'Medical certificate',
  prescription: 'Prescription',
  note: 'Consultation summary',
  lab: 'Lab result',
};

export const SAMPLE_WATERMARK = 'SAMPLE – NOT VALID';

export type PrescriptionItem = { name: string; dose: string; frequency: string; duration: string; notes: string };

// A row of the records_with_status view: the record plus "replaced by version N".
export type RecordRow = {
  id: string;
  patient_id: string;
  doctor_id: string | null;
  consult_id: string | null;
  type: RecordType;
  title: string;
  details: {
    // mc
    from_date?: string;
    to_date?: string;
    days?: number;
    reason?: string;
    // prescription
    items?: PrescriptionItem[];
    // note
    summary?: string;
    advice?: string;
    follow_up?: string;
  };
  watermark: string | null;
  patient_name: string | null;
  doctor_name: string | null;
  doctor_mmc: string | null;
  doctor_clinic: string | null;
  doctor_address: string | null;
  file_path: string | null;
  version: number;
  supersedes_id: string | null;
  created_at: string;
  replaced_by_id: string | null;
  replaced_by_version: number | null;
};

// Doctors can issue or correct records during the consult and for 24 hours after it completes.
// (The database enforces this too; this only decides which buttons to show.)
export function canIssueRecords(c: Pick<Consult, 'status' | 'completed_at'>): boolean {
  if (c.status === 'accepted' || c.status === 'active') return true;
  if (c.status === 'completed' && c.completed_at) {
    return Date.now() - new Date(c.completed_at).getTime() < 24 * 60 * 60 * 1000;
  }
  return false;
}

// ---- Reading -----------------------------------------------------------------

export function useRecord(id?: string) {
  return useQuery({
    queryKey: ['record', id],
    enabled: !!id,
    queryFn: async () => {
      const { data, error } = await supabase.from('records_with_status').select('*').eq('id', id!).maybeSingle();
      if (error) throw new Error(error.message);
      return data as RecordRow | null;
    },
  });
}

function useRecordsRealtime(filter: string, key: string[], enabled: boolean) {
  const queryClient = useQueryClient();
  useEffect(() => {
    if (!enabled) return;
    const channel = supabase
      .channel(channelName(`records-${filter}`))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'records', filter }, () =>
        queryClient.invalidateQueries({ queryKey: key }),
      )
      .subscribe();
    return () => {
      supabase.removeChannel(channel);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [filter, enabled, queryClient]);
}

// All records of one consult (the "Plan" card in the chat), oldest first.
export function useConsultRecords(consultId?: string) {
  const query = useQuery({
    queryKey: ['consult_records', consultId],
    enabled: !!consultId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('records_with_status')
        .select('*')
        .eq('consult_id', consultId!)
        .order('created_at', { ascending: true })
        .order('version', { ascending: true });
      if (error) throw new Error(error.message);
      return (data ?? []) as RecordRow[];
    },
  });
  useRecordsRealtime(`consult_id=eq.${consultId}`, ['consult_records', consultId ?? ''], !!consultId);
  return query;
}

// All of a patient's records (the Records tab), newest first.
export function useMyRecords(patientId?: string) {
  const query = useQuery({
    queryKey: ['my_records', patientId],
    enabled: !!patientId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('records_with_status')
        .select('*')
        .eq('patient_id', patientId!)
        .order('created_at', { ascending: false })
        .order('version', { ascending: false });
      if (error) throw new Error(error.message);
      return (data ?? []) as RecordRow[];
    },
  });
  useRecordsRealtime(`patient_id=eq.${patientId}`, ['my_records', patientId ?? ''], !!patientId);
  return query;
}

// ---- Writing (always through the database function) -----------------------------------------

// Asks the Edge Function to build the PDF. Safe to call again: it never changes an existing file.
export async function requestRecordFile(recordId: string): Promise<void> {
  const { error } = await supabase.functions.invoke('render-record', { body: { record_id: recordId } });
  if (error) throw new Error('Could not create the PDF file. You can try again.');
}

export type IssueInput = {
  consultId: string;
  type: Exclude<RecordType, 'lab'>;
  title: string;
  details: Record<string, unknown>;
  supersedes?: string | null; // the record being corrected
};

export function useIssueRecord() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (input: IssueInput) => {
      const { data, error } = await supabase.rpc('issue_record', {
        p_consult_id: input.consultId,
        p_type: input.type,
        p_title: input.title,
        p_details: input.details,
        p_supersedes: input.supersedes ?? null,
      });
      if (error) throw new Error(error.message);
      const id = data as string;
      // The record now exists. Build its file; if that fails the doctor can retry from the card.
      let fileError: string | null = null;
      try {
        await requestRecordFile(id);
      } catch (e) {
        fileError = e instanceof Error ? e.message : 'File not created.';
      }
      return { id, fileError };
    },
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ['consult_records'] });
      queryClient.invalidateQueries({ queryKey: ['my_records'] });
      queryClient.invalidateQueries({ queryKey: ['record'] });
    },
  });
}

export function useRetryRecordFile() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: (recordId: string) => requestRecordFile(recordId),
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ['consult_records'] });
      queryClient.invalidateQueries({ queryKey: ['my_records'] });
    },
  });
}

// Short-lived link (60 seconds) to the private PDF. The database decides who may get one.
export async function openRecordFile(path: string): Promise<void> {
  await openFileFrom(async () => {
    const { data, error } = await supabase.storage.from('records').createSignedUrl(path, 60);
    if (error || !data?.signedUrl) throw new Error('Could not open the file. Please try again.');
    return data.signedUrl;
  });
}

// ---- Dates (DD/MM/YYYY on screen, YYYY-MM-DD in the database) -------------------------------

// '24/05/2026' -> '2026-05-24'. Throws on an impossible date.
export function dmyToIso(text: string): string {
  const m = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(text.trim());
  const day = m ? Number(m[1]) : 0;
  const month = m ? Number(m[2]) : 0;
  const year = m ? Number(m[3]) : 0;
  const date = new Date(year, month - 1, day); // local time; do not compare via toISOString (UTC+8)
  const real = !!m && date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day;
  if (!real) throw new Error('Please enter a real date, for example 24/05/2026.');
  return `${m![3]}-${m![2]}-${m![1]}`;
}

export function todayDmy(): string {
  const d = new Date();
  return `${String(d.getDate()).padStart(2, '0')}/${String(d.getMonth() + 1).padStart(2, '0')}/${d.getFullYear()}`;
}

// '2026-05-24' -> '24 May 2026'
export function prettyDate(iso: string | undefined): string {
  if (!iso) return '';
  const d = new Date(`${iso.slice(0, 10)}T00:00:00`);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleDateString('en-MY', { day: 'numeric', month: 'short', year: 'numeric' });
}
