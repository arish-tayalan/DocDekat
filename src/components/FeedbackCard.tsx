import { useState } from 'react';
import { Pressable, View } from 'react-native';
import { Text } from '@/components/Text';

import { Button } from '@/components/Button';
import { TextField } from '@/components/TextField';
import type { Consult } from '@/lib/consults';
import { useAwaitingFeedback, useMyFeedback, useSubmitFeedback } from '@/lib/feedback';
import { Icon } from '@/components/Icon';

function Stars({ value, onChange, size = 34 }: { value: number; onChange?: (n: number) => void; size?: number }) {
  return (
    <View className="flex-row gap-1">
      {[1, 2, 3, 4, 5].map((n) => (
        <Pressable
          key={n}
          disabled={!onChange}
          onPress={() => onChange?.(n)}
          accessibilityLabel={`${n} star${n === 1 ? '' : 's'}`}
          className="h-11 w-11 items-center justify-center"
        >
          <Icon name={n <= value ? 'star' : 'star-outline'} size={size} tone="gold-fg" />
        </Pressable>
      ))}
    </View>
  );
}

// Patient: "How was your consult?" after it ended. One rating per consult; it cannot be changed later.
export function FeedbackCard({ consult, userId }: { consult: Consult; userId?: string }) {
  const done = consult.status === 'completed';
  const mine = useMyFeedback(consult.id, done);
  const awaiting = useAwaitingFeedback(userId, done);
  const submit = useSubmitFeedback();

  const [rating, setRating] = useState(0);
  const [comment, setComment] = useState('');
  const [error, setError] = useState<string | null>(null);

  if (!done) return null;

  if (mine.data) {
    return (
      <View className="gap-1 rounded-card border-[1.5px] border-line bg-card p-4">
        <Text className="font-semibold text-ink">Thanks for your feedback</Text>
        <Stars value={mine.data.rating} size={22} />
        {mine.data.comment ? <Text className="text-sm text-muted">"{mine.data.comment}"</Text> : null}
        <Text className="text-xs text-muted">Ratings help other patients and cannot be changed.</Text>
      </View>
    );
  }

  if (mine.isLoading || awaiting.isLoading) return null;
  // Hide the card only when the database clearly said "not eligible" (the doctor did not take part,
  // or the 14 days are over). If the check itself failed, show the card: sending will explain why.
  const canRate = awaiting.isError || (awaiting.data ?? []).some((a) => a.consult_id === consult.id);
  if (!canRate) {
    return (
      <View className="rounded-card border-[1.5px] border-line bg-card p-4">
        <Text className="text-sm text-muted">
          This consult can't be rated (the doctor did not send a message, or the 14 days are over).
        </Text>
      </View>
    );
  }

  async function onSubmit() {
    setError(null);
    if (rating < 1) return setError('Please tap the stars to choose a rating.');
    try {
      await submit.mutateAsync({ consultId: consult.id, rating, comment });
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not send your rating.');
    }
  }

  return (
    <View className="gap-3 rounded-card border-[1.5px] border-primary bg-primary-light p-4">
      <View>
        <Text className="text-base font-extrabold text-primary">How was your consult?</Text>
        <Text className="text-sm text-ink">
          Your rating is shown to other patients as part of the doctor's average. Your name is never shown.
        </Text>
      </View>
      <Stars value={rating} onChange={setRating} />
      <TextField
        label="Comment (optional)"
        value={comment}
        onChangeText={setComment}
        placeholder="What went well, or what could be better?"
        multiline
        numberOfLines={3}
        textAlignVertical="top"
        maxLength={500}
        className="min-h-[84px] py-3"
      />
      {error && <Text className="text-danger">{error}</Text>}
      <Button title="Send rating" loading={submit.isPending} onPress={onSubmit} />
    </View>
  );
}
