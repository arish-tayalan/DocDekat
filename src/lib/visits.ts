import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect } from 'react';

import { channelName, type ConsultMode } from '@/lib/consults';
import { supabase } from '@/lib/supabase';

export type VisitStatus = 'proposed' | 'confirmed' | 'change_requested' | 'cancelled' | 'completed';

// A row of the visit_details view (the caller's own visits only).
export type Visit = {
  id: string;
  consult_id: string;
  patient_id: string;
  doctor_id: string;
  mode: ConsultMode;
  scheduled_at: string;
  reason: string;
  change_note: string | null;
  status: VisitStatus;
  confirmed_at: string | null;
  created_at: string;
  updated_at: string;
  patient_name: string | null;
  doctor_name: string | null;
  doctor_clinic: string | null;
  doctor_address: string | null;
  clinic_lat: number | null;
  clinic_lng: number | null;
};

export const OPEN_VISIT: VisitStatus[] = ['proposed', 'change_requested', 'confirmed'];

export const VISIT_STATUS_LABEL: Record<VisitStatus, string> = {
  proposed: 'Waiting for confirmation',
  change_requested: 'Change requested',
  confirmed: 'Confirmed',
  cancelled: 'Cancelled',
  completed: 'Completed',
};

// Upcoming = still open and not long past; everything else is "Past".
export function isUpcoming(v: Pick<Visit, 'status' | 'scheduled_at'>): boolean {
  return OPEN_VISIT.includes(v.status) && new Date(v.scheduled_at).getTime() > Date.now() - 2 * 60 * 60 * 1000;
}

// "Fri, 21 Nov, 10:30 am" in Malaysia time.
export function formatVisitTime(iso: string): string {
  return new Date(iso).toLocaleString('en-MY', {
    timeZone: 'Asia/Kuala_Lumpur',
    weekday: 'short',
    day: 'numeric',
    month: 'short',
    hour: 'numeric',
    minute: '2-digit',
  });
}

// ---- Typing a date and time (Malaysia time, UTC+8) ------------------------------------------

// '24/11/2026' + '14:30' -> ISO instant. Throws a friendly error if either is not real.
export function malaysiaTimeToIso(dmy: string, hm: string): string {
  const d = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(dmy.trim());
  const t = /^(\d{1,2}):(\d{2})$/.exec(hm.trim());
  if (!d) throw new Error('Please enter the date as DD/MM/YYYY.');
  if (!t) throw new Error('Please enter the time as HH:MM, for example 14:30.');
  const [day, month, year, hour, minute] = [Number(d[1]), Number(d[2]), Number(d[3]), Number(t[1]), Number(t[2])];
  const check = new Date(year, month - 1, day);
  if (check.getFullYear() !== year || check.getMonth() !== month - 1 || check.getDate() !== day) {
    throw new Error('Please enter a real date, for example 24/11/2026.');
  }
  if (hour > 23 || minute > 59) throw new Error('Please enter a real time, for example 14:30.');
  const pad = (n: number) => String(n).padStart(2, '0');
  const instant = new Date(`${year}-${pad(month)}-${pad(day)}T${pad(hour)}:${pad(minute)}:00+08:00`);
  if (Number.isNaN(instant.getTime())) throw new Error('That date and time do not look right.');
  return instant.toISOString();
}

// Keep digits and add the colon: 1430 -> 14:30
export function formatTimeInput(text: string): string {
  const d = text.replace(/\D/g, '').slice(0, 4);
  return d.length <= 2 ? d : `${d.slice(0, 2)}:${d.slice(2)}`;
}

// DD/MM/YYYY for "today + n days" (device calendar)
export function dmyInDays(n: number): string {
  const d = new Date();
  d.setDate(d.getDate() + n);
  return `${String(d.getDate()).padStart(2, '0')}/${String(d.getMonth() + 1).padStart(2, '0')}/${d.getFullYear()}`;
}

// ---- Reading -----------------------------------------------------------------

function useVisitsRealtime(column: 'patient_id' | 'doctor_id', userId: string | undefined, enabled: boolean) {
  const queryClient = useQueryClient();
  useEffect(() => {
    if (!userId || !enabled) return;
    const channel = supabase
      .channel(channelName(`visits-${column}-${userId}`))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'visits', filter: `${column}=eq.${userId}` }, () =>
        queryClient.invalidateQueries({ queryKey: ['visits'] }),
      )
      .subscribe();
    return () => {
      supabase.removeChannel(channel);
    };
  }, [column, userId, enabled, queryClient]);
}

// All my visits (as patient or as doctor), soonest first. Updates live.
export function useMyVisits(userId: string | undefined, role: 'patient' | 'doctor', enabled = true) {
  const query = useQuery({
    queryKey: ['visits', 'mine', userId],
    enabled: !!userId && enabled,
    queryFn: async () => {
      const { data, error } = await supabase.from('visit_details').select('*').order('scheduled_at', { ascending: true });
      if (error) throw new Error(error.message);
      return (data ?? []) as Visit[];
    },
  });
  useVisitsRealtime(role === 'patient' ? 'patient_id' : 'doctor_id', userId, enabled);
  return query;
}

// The visits of one consult (shown in the chat).
export function useConsultVisits(consultId: string | undefined, userId: string | undefined, role: 'patient' | 'doctor') {
  const query = useQuery({
    queryKey: ['visits', 'consult', consultId],
    enabled: !!consultId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('visit_details')
        .select('*')
        .eq('consult_id', consultId!)
        .order('created_at', { ascending: false });
      if (error) throw new Error(error.message);
      return (data ?? []) as Visit[];
    },
  });
  useVisitsRealtime(role === 'patient' ? 'patient_id' : 'doctor_id', userId, !!consultId);
  return query;
}

export function useVisit(id: string | undefined) {
  return useQuery({
    queryKey: ['visits', 'one', id],
    enabled: !!id,
    queryFn: async () => {
      const { data, error } = await supabase.from('visit_details').select('*').eq('id', id!).maybeSingle();
      if (error) throw new Error(error.message);
      return data as Visit | null;
    },
  });
}

// ---- Changing things (always through the database functions) -------------------------------

function useVisitAction<TVars>(call: (vars: TVars) => PromiseLike<{ error: { message: string } | null; data?: unknown }>) {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (vars: TVars) => {
      const { error } = await call(vars);
      if (error) throw new Error(error.message);
    },
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['visits'] }),
  });
}

export const useProposeVisit = () =>
  useVisitAction((v: { consultId: string; scheduledAt: string; mode: ConsultMode; reason: string }) =>
    supabase.rpc('propose_visit', {
      p_consult_id: v.consultId,
      p_scheduled_at: v.scheduledAt,
      p_mode: v.mode,
      p_reason: v.reason,
    }),
  );

export const useReproposeVisit = () =>
  useVisitAction((v: { id: string; scheduledAt: string; reason?: string | null }) =>
    supabase.rpc('repropose_visit', { p_id: v.id, p_scheduled_at: v.scheduledAt, p_reason: v.reason ?? null }),
  );

export const useConfirmVisit = () => useVisitAction((id: string) => supabase.rpc('confirm_visit', { p_id: id }));

export const useRequestVisitChange = () =>
  useVisitAction((v: { id: string; note: string }) => supabase.rpc('request_visit_change', { p_id: v.id, p_note: v.note }));

export const useCancelVisit = () => useVisitAction((id: string) => supabase.rpc('cancel_visit', { p_id: id }));

export const useCompleteVisit = () => useVisitAction((id: string) => supabase.rpc('complete_visit', { p_id: id }));
