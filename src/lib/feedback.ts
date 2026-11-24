import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';

import { supabase } from '@/lib/supabase';

// A completed consult the patient has not rated yet (from consults_awaiting_feedback()).
export type AwaitingFeedback = {
  consult_id: string;
  doctor_name: string | null;
  doctor_clinic: string | null;
  completed_at: string;
};

export type MyFeedback = { id: string; consult_id: string; rating: number; comment: string | null; created_at: string };

// Consults that can still be rated: completed, the doctor took part, within 14 days, not rated yet.
export function useAwaitingFeedback(userId?: string, enabled = true) {
  return useQuery({
    queryKey: ['awaiting_feedback', userId],
    enabled: !!userId && enabled,
    // Tabs stay mounted, so always re-check when a screen using this opens: the list changes
    // whenever a doctor ends a consult.
    refetchOnMount: 'always',
    queryFn: async () => {
      const { data, error } = await supabase.rpc('consults_awaiting_feedback');
      if (error) throw new Error(error.message);
      return (data ?? []) as AwaitingFeedback[];
    },
  });
}

// The rating this patient already gave for one consult (null if none).
export function useMyFeedback(consultId?: string, enabled = true) {
  return useQuery({
    queryKey: ['my_feedback', consultId],
    enabled: !!consultId && enabled,
    refetchOnMount: 'always',
    queryFn: async () => {
      const { data, error } = await supabase
        .from('feedback')
        .select('id, consult_id, rating, comment, created_at')
        .eq('consult_id', consultId!)
        .maybeSingle();
      if (error) throw new Error(error.message);
      return data as MyFeedback | null;
    },
  });
}

export function useSubmitFeedback() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (input: { consultId: string; rating: number; comment: string }) => {
      const { error } = await supabase.rpc('submit_feedback', {
        p_consult_id: input.consultId,
        p_rating: input.rating,
        p_comment: input.comment.trim() === '' ? null : input.comment,
      });
      if (error) throw new Error(error.message);
    },
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ['awaiting_feedback'] });
      queryClient.invalidateQueries({ queryKey: ['my_feedback'] });
    },
  });
}

// "4.6 · 12 ratings" for patients. The database only gives an average from 3 ratings on, so with
// fewer we show just how many ratings there are (or "New").
export function ratingText(rating: number | null, count: number | null | undefined): string {
  const n = count ?? 0;
  if (rating != null && n >= 3) return `${rating.toFixed(1)} · ${n} ratings`;
  return n === 0 ? 'New' : `${n} rating${n === 1 ? '' : 's'}`;
}
