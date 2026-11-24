import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import * as Location from 'expo-location';
import { useFocusEffect } from 'expo-router';
import { useCallback } from 'react';

import { supabase } from '@/lib/supabase';

export const SPECIALTIES = [
  'General Practice',
  'Family Medicine',
  'Paediatrics',
  'Dermatology',
  'Internal Medicine',
  "Women's Health",
] as const;

// My own doctor row, read through the doctor_self view (gives readable lat/lng).
export type DoctorSelf = {
  id: string;
  mmc_number: string | null;
  verified: boolean;
  specialty: string | null;
  clinic_name: string | null;
  clinic_address: string | null;
  clinic_lat: number | null;
  clinic_lng: number | null;
  is_online: boolean;
  tier: 'Bronze' | 'Silver' | 'Gold';
  rating: number | null;
  avg_reply_minutes: number | null;
  followup_rate: number | null;
  rating_count: number;
  tier_provisional: boolean;
  tier_score: number | null;
};

export type DoctorInput = {
  mmc_number: string;
  specialty: string;
  clinic_name: string;
  clinic_address: string;
  is_online: boolean;
  // Only sent when the clinic location was (re)confirmed.
  location?: { lat: number; lng: number };
};

// Returns null if this doctor has not filled in clinic details yet.
export function useMyDoctor(userId?: string, enabled = true) {
  const query = useQuery({
    queryKey: ['doctor_self', userId],
    enabled: !!userId && enabled,
    queryFn: async () => {
      const { data, error } = await supabase.from('doctor_self').select('*').eq('id', userId!).maybeSingle();
      if (error) throw error;
      return data as DoctorSelf | null;
    },
  });

  // Tabs stay mounted, so re-check the database each time the doctor opens a tab
  // (e.g. right after an admin verifies them).
  const { refetch } = query;
  useFocusEffect(
    useCallback(() => {
      if (userId && enabled) refetch();
    }, [userId, enabled, refetch]),
  );

  return query;
}

export function useSaveDoctor(userId?: string) {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async ({ input, exists }: { input: DoctorInput; exists: boolean }) => {
      const { location, ...rest } = input;
      const row = {
        ...rest,
        // PostGIS wants longitude first: POINT(lng lat)
        ...(location ? { location: `SRID=4326;POINT(${location.lng} ${location.lat})` } : {}),
      };
      // Insert the first time, update after that. (Upsert would try to write the id column,
      // which the app is not allowed to change.)
      const { error } = exists
        ? await supabase.from('doctors').update(row).eq('id', userId!)
        : await supabase.from('doctors').insert({ id: userId, ...row });
      if (error) {
        if (error.code === '23505') throw new Error('That MMC number is already registered.');
        throw new Error(error.message);
      }
    },
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['doctor_self', userId] }),
  });
}

// ---- Location helpers -------------------------------------------------------

export type FoundPlace = { lat: number; lng: number; area: string };

// Turn a placemark into "Taman Molek, Johor Bahru, Johor 81100".
function describePlace(p: Location.LocationGeocodedAddress | undefined): string {
  if (!p) return 'Unknown area';
  const parts = [p.district ?? p.subregion, p.city, [p.region, p.postalCode].filter(Boolean).join(' ')]
    .filter((x): x is string => !!x && x.trim().length > 0);
  // drop repeats, e.g. district === city
  return [...new Set(parts)].join(', ') || p.name || 'Unknown area';
}

export async function reverseArea(lat: number, lng: number): Promise<string> {
  try {
    const [p] = await Location.reverseGeocodeAsync({ latitude: lat, longitude: lng });
    return describePlace(p);
  } catch {
    return 'Area name not available';
  }
}

function inMalaysia(lat: number, lng: number) {
  return lat >= 0.8 && lat <= 7.5 && lng >= 99 && lng <= 119.5;
}

// Address text -> coordinates + area name, so the doctor can confirm it is the right place.
export async function findFromAddress(address: string): Promise<FoundPlace> {
  const query = /malaysia/i.test(address) ? address : `${address}, Malaysia`;
  const results = await Location.geocodeAsync(query);
  const first = results[0];
  if (!first) {
    throw new Error("We couldn't find that address. Try adding the area and postcode, e.g. Taman Molek, 81100 Johor Bahru.");
  }
  if (!inMalaysia(first.latitude, first.longitude)) {
    throw new Error('That address does not look like it is in Malaysia. Please check it.');
  }
  return { lat: first.latitude, lng: first.longitude, area: await reverseArea(first.latitude, first.longitude) };
}

export async function findFromCurrentLocation(): Promise<FoundPlace> {
  const perm = await Location.requestForegroundPermissionsAsync();
  if (perm.status !== 'granted') {
    throw new Error('Location permission was denied. You can type the clinic address and use "Find from address" instead.');
  }
  const pos = await Location.getCurrentPositionAsync({ accuracy: Location.Accuracy.Balanced });
  const { latitude: lat, longitude: lng } = pos.coords;
  if (!inMalaysia(lat, lng)) throw new Error('Your location does not look like it is in Malaysia.');
  return { lat, lng, area: await reverseArea(lat, lng) };
}
