import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect } from 'react';

import { supabase } from '@/lib/supabase';

export type ConsultMode = 'chat' | 'video' | 'clinic';
export type ConsultDuration = 'today' | '1-2 days' | 'about a week' | 'longer';
export type ConsultStatus = 'requested' | 'accepted' | 'active' | 'completed' | 'cancelled' | 'declined' | 'expired';

export const MODE_OPTIONS = [
  { value: 'chat', label: 'Chat' },
  { value: 'video', label: 'Video' },
  { value: 'clinic', label: 'Clinic visit' },
] as const;

export const DURATION_OPTIONS = [
  { value: 'today', label: 'Today' },
  { value: '1-2 days', label: '1-2 days' },
  { value: 'about a week', label: 'About a week' },
  { value: 'longer', label: 'Longer' },
] as const;

// What the consult_details view returns (the caller's own consults only).
export type Consult = {
  id: string;
  patient_id: string;
  doctor_id: string;
  status: ConsultStatus;
  mode: ConsultMode;
  symptoms: string;
  duration: ConsultDuration;
  requested_at: string;
  expires_at: string;
  accepted_at: string | null;
  completed_at: string | null;
  patient_name: string | null;
  doctor_name: string | null;
  doctor_clinic: string | null;
  doctor_specialty: string | null;
  closed_reason: 'doctor_completed' | 'patient_left' | 'auto_closed' | null;
};

export type Message = { id: string; consult_id: string; sender_id: string; body: string; created_at: string };

export const OPEN_STATUSES: ConsultStatus[] = ['requested', 'accepted', 'active'];

// Supabase reuses a channel when the name matches, and a channel that is already subscribed
// cannot get new listeners. Several screens listen at once (Home + symptoms + chat), so every
// listener gets its own unique channel name.
let channelCounter = 0;
export function channelName(base: string): string {
  channelCounter += 1;
  return `${base}-${channelCounter}`;
}

// A request nobody accepted in time. The database enforces this too; this keeps the screen honest
// between sweeps.
export function isExpired(c: Pick<Consult, 'status' | 'expires_at'>): boolean {
  return c.status === 'expired' || (c.status === 'requested' && new Date(c.expires_at).getTime() <= Date.now());
}

function errorText(e: { message: string }): string {
  return e.message;
}

// ---- Reading -----------------------------------------------------------------

export function useConsult(id?: string) {
  return useQuery({
    queryKey: ['consult', id],
    enabled: !!id,
    queryFn: async () => {
      const { data, error } = await supabase.from('consult_details').select('*').eq('id', id!).maybeSingle();
      if (error) throw new Error(errorText(error));
      return data as Consult | null;
    },
  });
}

// The patient's current open consult (requested / accepted / active), if any.
export function useMyOpenConsult(userId?: string, enabled = true) {
  const queryClient = useQueryClient();
  const query = useQuery({
    queryKey: ['open_consult', userId],
    enabled: !!userId && enabled,
    queryFn: async () => {
      await supabase.rpc('expire_stale_consults'); // clear out unanswered requests first
      const { data, error } = await supabase
        .from('consult_details')
        .select('*')
        .eq('patient_id', userId!)
        .in('status', OPEN_STATUSES)
        .order('requested_at', { ascending: false })
        .limit(1);
      if (error) throw new Error(errorText(error));
      return ((data ?? [])[0] as Consult | undefined) ?? null;
    },
  });

  // Update live when the doctor accepts, declines, or the status changes.
  useEffect(() => {
    if (!userId || !enabled) return;
    const channel = supabase
      .channel(channelName(`patient-consults-${userId}`))
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'consults', filter: `patient_id=eq.${userId}` },
        () => queryClient.invalidateQueries({ queryKey: ['open_consult', userId] }),
      )
      .subscribe();
    return () => {
      supabase.removeChannel(channel);
    };
  }, [userId, enabled, queryClient]);

  return query;
}

// The doctor's dashboard: incoming requests and consults in progress.
export function useDoctorInbox(userId?: string, enabled = true) {
  const queryClient = useQueryClient();
  const query = useQuery({
    queryKey: ['doctor_inbox', userId],
    enabled: !!userId && enabled,
    queryFn: async () => {
      await supabase.rpc('expire_stale_consults');
      const { data, error } = await supabase
        .from('consult_details')
        .select('*')
        .eq('doctor_id', userId!)
        .in('status', OPEN_STATUSES)
        .order('requested_at', { ascending: true });
      if (error) throw new Error(errorText(error));
      return (data ?? []) as Consult[];
    },
  });

  // New requests appear instantly (Supabase Realtime), no refresh needed.
  useEffect(() => {
    if (!userId || !enabled) return;
    const channel = supabase
      .channel(channelName(`doctor-consults-${userId}`))
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'consults', filter: `doctor_id=eq.${userId}` },
        () => queryClient.invalidateQueries({ queryKey: ['doctor_inbox', userId] }),
      )
      .subscribe();
    return () => {
      supabase.removeChannel(channel);
    };
  }, [userId, enabled, queryClient]);

  return query;
}

// Live status of one consult (accepted, completed, ...).
export function useConsultRealtime(consultId?: string) {
  const queryClient = useQueryClient();
  useEffect(() => {
    if (!consultId) return;
    const channel = supabase
      .channel(channelName(`consult-${consultId}`))
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'consults', filter: `id=eq.${consultId}` },
        () => {
          queryClient.invalidateQueries({ queryKey: ['consult', consultId] });
          queryClient.invalidateQueries({ queryKey: ['open_consult'] });
          queryClient.invalidateQueries({ queryKey: ['doctor_inbox'] });
        },
      )
      .subscribe();
    return () => {
      supabase.removeChannel(channel);
    };
  }, [consultId, queryClient]);
}

export function useMessages(consultId?: string) {
  const queryClient = useQueryClient();
  const query = useQuery({
    queryKey: ['messages', consultId],
    enabled: !!consultId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('messages')
        .select('id, consult_id, sender_id, body, created_at')
        .eq('consult_id', consultId!)
        .order('created_at', { ascending: true });
      if (error) throw new Error(errorText(error));
      return (data ?? []) as Message[];
    },
  });

  // New messages arrive live; add them without a full reload.
  useEffect(() => {
    if (!consultId) return;
    const channel = supabase
      .channel(channelName(`messages-${consultId}`))
      .on(
        'postgres_changes',
        { event: 'INSERT', schema: 'public', table: 'messages', filter: `consult_id=eq.${consultId}` },
        (payload) => {
          const m = payload.new as Message;
          queryClient.setQueryData<Message[]>(['messages', consultId], (old) =>
            old && !old.some((x) => x.id === m.id) ? [...old, m] : old ?? [m],
          );
        },
      )
      .subscribe();
    return () => {
      supabase.removeChannel(channel);
    };
  }, [consultId, queryClient]);

  return query;
}

// ---- Changing things (always through the database functions) -------------------------------

function useInvalidateConsults() {
  const queryClient = useQueryClient();
  return () => {
    queryClient.invalidateQueries({ queryKey: ['consult'] });
    queryClient.invalidateQueries({ queryKey: ['open_consult'] });
    queryClient.invalidateQueries({ queryKey: ['doctor_inbox'] });
  };
}

export function useRequestConsult() {
  const invalidate = useInvalidateConsults();
  return useMutation({
    mutationFn: async (input: { doctorId: string; mode: ConsultMode; symptoms: string; duration: ConsultDuration }) => {
      const { data, error } = await supabase.rpc('request_consult', {
        p_doctor_id: input.doctorId,
        p_mode: input.mode,
        p_symptoms: input.symptoms,
        p_duration: input.duration,
      });
      if (error) throw new Error(errorText(error));
      return data as string; // the new consult id
    },
    onSuccess: invalidate,
  });
}

// cancel / accept / decline / complete share the same shape: call a function with the consult id.
function useConsultAction(
  fn: 'cancel_consult' | 'end_consult' | 'accept_consult' | 'decline_consult' | 'complete_consult',
) {
  const invalidate = useInvalidateConsults();
  return useMutation({
    mutationFn: async (consultId: string) => {
      const { error } = await supabase.rpc(fn, { p_id: consultId });
      if (error) throw new Error(errorText(error));
    },
    onSettled: invalidate, // refresh even on failure (e.g. it expired meanwhile)
  });
}

export const useCancelConsult = () => useConsultAction('cancel_consult');
export const useEndConsult = () => useConsultAction('end_consult'); // patient leaves an accepted/active consult
export const useAcceptConsult = () => useConsultAction('accept_consult');
export const useDeclineConsult = () => useConsultAction('decline_consult');
export const useCompleteConsult = () => useConsultAction('complete_consult');

export function useSendMessage(consultId?: string) {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (body: string) => {
      const { data, error } = await supabase
        .from('messages')
        .insert({ consult_id: consultId, body })
        .select('id, consult_id, sender_id, body, created_at')
        .single();
      if (error) throw new Error(errorText(error));
      return data as Message;
    },
    onSuccess: (m) => {
      queryClient.setQueryData<Message[]>(['messages', consultId], (old) =>
        old && !old.some((x) => x.id === m.id) ? [...old, m] : old ?? [m],
      );
      queryClient.invalidateQueries({ queryKey: ['consult', consultId] }); // accepted -> active
    },
  });
}

// ---- Doctor: patient's health summary ------------------------------------------------------
// Read through the consult_patient_health view: only age, sex, blood type, allergies and
// conditions/medicines, during an accepted/active consult, and only if the patient shares.
// No phone, no emergency contact, no date of birth (the database never returns them).

export type PatientHealthSummary = {
  age: number | null;
  sex: string | null;
  blood_type: string | null;
  allergies: string[];
  conditions: string;
};

export function usePatientHealthForDoctor(consultId?: string, enabled = true) {
  return useQuery({
    queryKey: ['patient_health_for_doctor', consultId],
    enabled: !!consultId && enabled,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('consult_patient_health')
        .select('age, sex, blood_type, allergies, conditions')
        .eq('consult_id', consultId!)
        .maybeSingle();
      if (error) throw new Error(errorText(error));
      return data as PatientHealthSummary | null; // null = patient is not sharing
    },
  });
}

// Typed-route link to one consult screen: router.push(consultHref(id)).
export function consultHref(id: string) {
  return { pathname: '/consult/[id]', params: { id } } as const;
}
