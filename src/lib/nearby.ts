import { useQuery } from '@tanstack/react-query';
import * as Location from 'expo-location';

import { findFromAddress, reverseArea, type FoundPlace } from '@/lib/doctor';
import { supabase } from '@/lib/supabase';

// Public doctor fields only (same columns as the doctor_directory view).
export type NearbyDoctor = {
  id: string;
  full_name: string | null;
  specialty: string | null;
  clinic_name: string | null;
  clinic_address: string | null;
  clinic_lat: number | null;
  clinic_lng: number | null;
  tier: 'Bronze' | 'Silver' | 'Gold';
  rating: number | null;
  avg_reply_minutes: number | null;
  is_online: boolean;
  is_sample: boolean;
  distance_km: number | null;
  rating_count: number;
  tier_provisional: boolean;
};

export type Coords = { lat: number; lng: number };

// Try 10 km first, then widen.
export const RADII_KM = [10, 20, 50] as const;

export type SearchResult = {
  doctors: NearbyDoctor[];
  radiusKm: number | null; // null = nobody within 50 km, showing online doctors anywhere
  anywhere: boolean;
};

// Straight-line distance between two points (km), used only for the "online anywhere" fallback.
function haversineKm(a: Coords, b: Coords) {
  const rad = (d: number) => (d * Math.PI) / 180;
  const h =
    Math.sin(rad(b.lat - a.lat) / 2) ** 2 +
    Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(rad(b.lng - a.lng) / 2) ** 2;
  return Math.round(12742 * Math.asin(Math.sqrt(h)) * 10) / 10;
}

async function searchNearby(coords: Coords): Promise<SearchResult> {
  for (const radius of RADII_KM) {
    const { data, error } = await supabase.rpc('nearby_doctors', {
      lat: coords.lat,
      lng: coords.lng,
      radius_km: radius,
    });
    if (error) throw new Error(error.message);
    if (data && data.length > 0) return { doctors: data as NearbyDoctor[], radiusKm: radius, anywhere: false };
  }

  // Nobody within 50 km: offer online doctors anywhere (public view, verified only).
  const { data, error } = await supabase
    .from('doctor_directory')
    .select('id, full_name, specialty, clinic_name, clinic_address, clinic_lat, clinic_lng, tier, rating, avg_reply_minutes, is_online, is_sample, rating_count, tier_provisional')
    .eq('is_online', true)
    .limit(30);
  if (error) throw new Error(error.message);

  const doctors = ((data ?? []) as Omit<NearbyDoctor, 'distance_km'>[])
    .map((d) => ({
      ...d,
      distance_km:
        d.clinic_lat != null && d.clinic_lng != null
          ? haversineKm(coords, { lat: d.clinic_lat, lng: d.clinic_lng })
          : null,
    }))
    .sort((a, b) => (a.distance_km ?? 1e9) - (b.distance_km ?? 1e9));
  return { doctors, radiusKm: null, anywhere: true };
}

export function useNearbyDoctors(coords: Coords | null) {
  return useQuery({
    queryKey: ['nearby_doctors', coords?.lat, coords?.lng],
    enabled: !!coords,
    queryFn: () => searchNearby(coords!),
  });
}

// ---- Where is the patient? ---------------------------------------------------

export type Origin = FoundPlace & { source: 'gps' | 'typed' };

export type LocationOutcome = { ok: true; origin: Origin } | { ok: false; reason: 'denied' | 'error'; message: string };

// GPS and place-name lookups can hang (no signal, indoors, geocoder busy), so never wait forever.
function withTimeout<T>(promise: Promise<T>, ms: number): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('timeout')), ms);
    promise.then(
      (v) => {
        clearTimeout(timer);
        resolve(v);
      },
      (e) => {
        clearTimeout(timer);
        reject(e);
      },
    );
  });
}

export async function locateWithGps(): Promise<LocationOutcome> {
  try {
    const perm = await Location.requestForegroundPermissionsAsync();
    if (perm.status !== 'granted') {
      return { ok: false, reason: 'denied', message: 'Location permission was denied. Type your area instead.' };
    }
    // A recent saved position is instant; otherwise ask for a fresh one (max 10 s).
    const pos =
      (await Location.getLastKnownPositionAsync({ maxAge: 10 * 60 * 1000 }).catch(() => null)) ??
      (await withTimeout(Location.getCurrentPositionAsync({ accuracy: Location.Accuracy.Balanced }), 10000));
    const { latitude: lat, longitude: lng } = pos.coords;
    const area = await withTimeout(reverseArea(lat, lng), 5000).catch(() => 'Your current location');
    return { ok: true, origin: { lat, lng, area, source: 'gps' } };
  } catch {
    return { ok: false, reason: 'error', message: 'Could not get your location. Type your area instead.' };
  }
}

export async function locateFromText(text: string): Promise<LocationOutcome> {
  try {
    const place = await findFromAddress(text);
    return { ok: true, origin: { ...place, source: 'typed' } };
  } catch (e) {
    return { ok: false, reason: 'error', message: e instanceof Error ? e.message : 'Could not find that area.' };
  }
}
