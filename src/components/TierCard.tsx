import { useRouter } from 'expo-router';
import { Pressable, View } from 'react-native';
import { Text } from '@/components/Text';

import { TierBadge } from '@/components/DoctorCard';
import { useFeedbackComments, useTierProgress, type TierProgress } from '@/lib/tier';
import { Icon } from '@/components/Icon';
import { SkeletonCard } from '@/components/Skeleton';

function Bar({ pct }: { pct: number }) {
  const w = Math.max(0, Math.min(100, Math.round(pct)));
  return (
    <View className="h-2.5 overflow-hidden rounded-full bg-line">
      <View className="h-2.5 rounded-full bg-primary" style={{ width: `${w}%` }} />
    </View>
  );
}

function Signal({
  title, value, pct, weight, hint,
}: { title: string; value: string; pct: number; weight: number; hint: string }) {
  return (
    <View className="gap-1.5">
      <View className="flex-row items-baseline justify-between gap-2">
        <Text className="font-semibold text-ink">{title}</Text>
        <Text className="text-xs text-muted">{weight}% of your score</Text>
      </View>
      <Text className="text-sm text-ink">{value}</Text>
      <Bar pct={pct} />
      <Text className="text-xs text-muted">{hint}</Text>
    </View>
  );
}

function Details({ t }: { t: TierProgress }) {
  const i = t.inputs;
  const c = t.config;
  return (
    <View className="gap-4">
      <Signal
        title="Patient feedback"
        value={
          i.ratings > 0 && i.rating_avg != null
            ? `${i.rating_avg.toFixed(1)} average from ${i.ratings} rating${i.ratings === 1 ? '' : 's'}`
            : 'No ratings yet'
        }
        pct={i.feedback_score}
        weight={c.weight_feedback}
        hint="Ratings are smoothed so one rating cannot swing your tier. Good care and clear replies raise it."
      />
      <Signal
        title="Reply time"
        value={
          i.reply_samples > 0 && i.reply_median != null
            ? `${i.reply_median.toFixed(1)} min typical reply (last ${i.reply_samples} requests)`
            : 'No requests yet'
        }
        pct={i.reply_score}
        weight={c.weight_reply}
        hint={`Accept or pass quickly. A request nobody answers counts as ${c.reply_cap_minutes} minutes. Passing is fine and is not held against you.`}
      />
      <Signal
        title="Follow-ups"
        value={
          i.followup_rate != null
            ? `${Math.round(i.followup_rate * 100)}% completed (${i.followups_closed} finished)`
            : `Needs ${c.min_followups} finished follow-ups (${i.followups_closed} so far)`
        }
        pct={i.followup_score}
        weight={c.weight_followup}
        hint="Complete the follow-ups you suggest. Ones the patient cancels are not counted against you."
      />
    </View>
  );
}

// Doctor's Home: one small line (badge + progress) that opens the full details in the Profile tab.
export function TierSummary({ userId }: { userId: string }) {
  const router = useRouter();
  const progress = useTierProgress(userId);
  const t = progress.data;

  if (progress.isLoading) return <SkeletonCard />;
  if (progress.isError || !t) return null;

  const c = t.config;
  const line = t.provisional
    ? `${Math.min(t.inputs.consults, c.min_consults)} of ${c.min_consults} consults`
    : t.next_tier
      ? `${t.progress_pct ?? 0}% to ${t.next_tier}`
      : 'Top tier';

  return (
    <Pressable
      onPress={() => router.push('/my-profile')}
      accessibilityLabel="Open my performance"
      className="min-h-[56px] flex-row items-center gap-3 rounded-card border-[1.5px] border-line bg-card px-4 py-3 active:bg-primary-light"
    >
      <TierBadge tier={t.tier} provisional={t.provisional} />
      <Text className="flex-1 text-ink">{line}</Text>
      <Text className="text-sm font-semibold text-primary">Details</Text>
      <Icon name="chevron-forward" size={18} tone="muted" />
    </Pressable>
  );
}

// Doctor's Profile tab, "My performance": tier, progress, the three signals, and (once there are 3)
// anonymous comments.
export function PerformanceSection({ userId }: { userId: string }) {
  const progress = useTierProgress(userId);
  const comments = useFeedbackComments(userId);
  const t = progress.data;

  if (progress.isLoading) return <SkeletonCard />;
  if (progress.isError || !t) return <Text className="text-danger">Could not load your tier.</Text>;

  const c = t.config;
  const consultsPct = Math.min(100, (t.inputs.consults / Math.max(1, c.min_consults)) * 100);
  const ratingsPct = Math.min(100, (t.inputs.ratings / Math.max(1, c.min_ratings)) * 100);

  return (
    <View className="gap-4">
      <View className="gap-3 rounded-card border-[1.5px] border-line bg-card p-4">
        <View className="flex-row items-center justify-between">
          <Text className="text-lg font-extrabold text-ink">My performance</Text>
          <TierBadge tier={t.tier} provisional={t.provisional} />
        </View>

        {t.provisional ? (
          <View className="gap-3">
            <Text className="text-sm text-ink">
              You are a new doctor. Tiers start after {c.min_consults} consults and {c.min_ratings} ratings, so one bad
              day can never define you.
            </Text>
            <View className="gap-1">
              <Text className="text-sm text-ink">
                Consults: {Math.min(t.inputs.consults, c.min_consults)} of {c.min_consults}
              </Text>
              <Bar pct={consultsPct} />
            </View>
            <View className="gap-1">
              <Text className="text-sm text-ink">
                Ratings: {Math.min(t.inputs.ratings, c.min_ratings)} of {c.min_ratings}
              </Text>
              <Bar pct={ratingsPct} />
            </View>
          </View>
        ) : (
          <View className="gap-2">
            {t.next_tier ? (
              <>
                <Text className="text-sm text-ink">
                  {t.progress_pct ?? 0}% of the way to {t.next_tier}
                </Text>
                <Bar pct={t.progress_pct ?? 0} />
              </>
            ) : (
              <View className="flex-row items-center gap-2">
                <Icon name="trophy-outline" size={18} tone="gold-fg" />
                <Text className="text-sm text-ink">You are at the top tier. Keep your quality up to stay there.</Text>
              </View>
            )}
            <Text className="text-xs text-muted">Score {t.score.toFixed(0)} out of 100</Text>
          </View>
        )}

        <Text className="text-xs text-muted">
          Your tier rewards quality, not how many patients you see. It uses your 3 signals below, from your most recent
          30 consults. Number of consults so far: {t.inputs.consults} (shown for information; it is not part of the score).
        </Text>
      </View>

      <View className="gap-1">
        <Text className="text-lg font-extrabold text-ink">What your tier is based on</Text>
      </View>
      <View className="rounded-card border-[1.5px] border-line bg-card p-4">
        <Details t={t} />
      </View>

      <View className="gap-2">
        <Text className="text-lg font-extrabold text-ink">Patient comments</Text>
        {comments.isLoading && <SkeletonCard />}
        {!comments.isLoading && (comments.data ?? []).length === 0 && (
          <View className="rounded-card border-[1.5px] border-line bg-card p-4">
            <Text className="text-sm text-muted">
              Comments appear once you have at least 3, so that no single patient can be picked out. They never show a
              name, and dates are only "this month", "last month" or "earlier".
            </Text>
          </View>
        )}
        {(comments.data ?? []).map((cm, idx) => (
          <View key={idx} className="gap-1 rounded-card border-[1.5px] border-line bg-card p-4">
            <View className="flex-row items-center justify-between">
              <View className="flex-row gap-0.5">
                {[1, 2, 3, 4, 5].map((n) => (
                  <Icon key={n} name={n <= cm.rating ? 'star' : 'star-outline'} size={16} tone="gold-fg" />
                ))}
              </View>
              <Text className="text-xs text-muted">{cm.when_label}</Text>
            </View>
            <Text className="text-ink">{cm.comment}</Text>
          </View>
        ))}
      </View>
    </View>
  );
}
