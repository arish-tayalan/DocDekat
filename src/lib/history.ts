import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';

import type { ConsultDuration, ConsultMode, ConsultStatus } from '@/lib/consults';
import { supabase } from '@/lib/supabase';

// One row of the my_consult_history view: a finished consult, from the caller's side.
export type HistoryItem = {
  id: string;
  status: ConsultStatus;
  mode: ConsultMode;
  symptoms: string;
  duration: ConsultDuration;
  requested_at: string;
  completed_at: string | null;
  closed_reason: 'doctor_completed' | 'patient_left' | 'auto_closed' | null;
  as_patient: boolean;
  other_name: string | null; // the doctor for a patient, the patient for a doctor
  doctor_clinic: string | null;
  doctor_specialty: string | null;
  hidden: boolean; // hidden from MY list only; the other person is not affected
  rated: boolean; // patients only
};

export function useConsultHistory(userId?: string) {
  return useQuery({
    queryKey: ['consult_history', userId],
    enabled: !!userId,
    refetchOnMount: 'always',
    queryFn: async () => {
      const { data, error } = await supabase
        .from('my_consult_history')
        .select('*')
        .order('requested_at', { ascending: false })
        .limit(200);
      if (error) throw new Error(error.message);
      return (data ?? []) as HistoryItem[];
    },
  });
}

// Removing from "my list" hides it for me only. Nothing is deleted.
export function useSetConsultHidden() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async ({ id, hidden }: { id: string; hidden: boolean }) => {
      const { error } = await supabase.rpc(hidden ? 'hide_consult' : 'unhide_consult', { p_id: id });
      if (error) throw new Error(error.message);
    },
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ['consult_history'] });
      queryClient.invalidateQueries({ queryKey: ['awaiting_feedback'] });
    },
  });
}

export function statusLabel(item: HistoryItem): string {
  if (item.status === 'completed') return 'Completed';
  if (item.status === 'declined') return 'Declined';
  if (item.status === 'expired') return 'No reply';
  return 'Cancelled';
}
