import { Linking } from 'react-native';

// Directions open in the patient's own maps app. We only send the CLINIC's location as the
// destination; the maps app finds where the patient is by itself. Nothing about the patient's
// position ever reaches DocDekat.

export type MapsApp = 'google' | 'waze';

export function directionsUrl(app: MapsApp, lat: number, lng: number): string {
  if (app === 'waze') return `https://waze.com/ul?ll=${lat},${lng}&navigate=yes`;
  return `https://www.google.com/maps/dir/?api=1&destination=${lat},${lng}`;
}

export async function openDirections(app: MapsApp, lat: number, lng: number): Promise<void> {
  await Linking.openURL(directionsUrl(app, lat, lng));
}
