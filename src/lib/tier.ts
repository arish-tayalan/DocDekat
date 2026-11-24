import { useQuery } from '@tanstack/react-query';

import { supabase } from '@/lib/supabase';

// What my_tier_progress() returns for the doctor dashboard.
export type TierProgress = {
  tier: 'Bronze' | 'Silver' | 'Gold';
  provisional: boolean; // true = "New": not enough consults / ratings yet
  score: number; // 0-100
  next_tier: 'Silver' | 'Gold' | null;
  progress_pct: number | null; // % of the way to next_tier (null while New)
  inputs: {
    consults: number;
    ratings: number;
    rating_avg: number | null;
    feedback_samples: number;
    smoothed_rating: number;
    feedback_score: number;
    reply_samples: number;
    reply_median: number | null;
    reply_score: number;
    followups_closed: number;
    followup_rate: number | null;
    followup_score: number;
    score: number;
  };
  config: {
    min_consults: number;
    min_ratings: number;
    silver_at: number;
    gold_at: number;
    demote_buffer: number;
    weight_feedback: number;
    weight_reply: number;
    weight_followup: number;
    min_followups: number;
    reply_cap_minutes: number;
  };
};

export function useTierProgress(userId?: string, enabled = true) {
  return useQuery({
    queryKey: ['tier_progress', userId],
    enabled: !!userId && enabled,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('my_tier_progress');
      if (error) throw new Error(error.message);
      return data as TierProgress;
    },
  });
}

// The doctor's own comments. The database returns NOTHING until there are at least 3 visible ones,
// and never a name, a consult or an exact date.
export type FeedbackComment = { rating: number; comment: string; when_label: 'this month' | 'last month' | 'earlier' };

export function useFeedbackComments(userId?: string, enabled = true) {
  return useQuery({
    queryKey: ['feedback_comments', userId],
    enabled: !!userId && enabled,
    queryFn: async () => {
      const { data, error } = await supabase.from('my_feedback_comments').select('rating, comment, when_label');
      if (error) throw new Error(error.message);
      return (data ?? []) as FeedbackComment[];
    },
  });
}
