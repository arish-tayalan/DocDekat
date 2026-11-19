import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';

import { supabase } from '@/lib/supabase';

export const SEX_OPTIONS = [
  { value: 'female', label: 'Female' },
  { value: 'male', label: 'Male' },
  { value: 'other', label: 'Other' },
] as const;

export const BLOOD_TYPES = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'] as const;

export type PatientHealth = {
  date_of_birth: string | null; // YYYY-MM-DD
  sex: 'female' | 'male' | 'other' | null;
  blood_type: (typeof BLOOD_TYPES)[number] | null;
  height_cm: number | null;
  weight_kg: number | null;
  allergies: string[];
  // true once the patient has answered the allergies question (an empty list then means "none")
  allergies_reviewed: boolean;
  conditions: string;
  emergency_name: string | null;
  emergency_relation: string | null;
  emergency_phone: string | null;
  share_with_doctor: boolean;
};

const COLUMNS =
  'date_of_birth, sex, blood_type, height_cm, weight_kg, allergies, allergies_reviewed, conditions, emergency_name, emergency_relation, emergency_phone, share_with_doctor';

// The only things a doctor must know to start: age, sex and allergies (or "none").
// The same rule is enforced again in the database (request_consult).
export function isHealthReady(h: PatientHealth | null | undefined): boolean {
  return !!h && !!h.date_of_birth && !!h.sex && h.allergies_reviewed;
}

// Optional details we nudge the patient to add.
export function missingOptionalHealth(h: PatientHealth | null | undefined): string[] {
  const missing: string[] = [];
  if (!h?.height_cm || !h?.weight_kg) missing.push('height and weight');
  if (!h?.emergency_name || !h?.emergency_phone) missing.push('an emergency contact');
  if (!h?.conditions) missing.push('conditions and current medicines');
  return missing;
}

// Read my health profile. Returns null if I have not saved one yet.
export function useHealth(patientId?: string) {
  return useQuery({
    queryKey: ['patient_health', patientId],
    enabled: !!patientId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('patient_health')
        .select(COLUMNS)
        .eq('patient_id', patientId!)
        .maybeSingle();
      if (error) throw error;
      return data as PatientHealth | null;
    },
  });
}

// Create or update my health profile (upsert = insert, or update if the row exists).
export function useSaveHealth(patientId?: string) {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (values: PatientHealth) => {
      const { error } = await supabase
        .from('patient_health')
        .upsert({ patient_id: patientId, ...values }, { onConflict: 'patient_id' });
      if (error) throw error;
    },
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['patient_health', patientId] }),
  });
}

// Date of birth is typed as DD/MM/YYYY (Malaysian order) but stored as YYYY-MM-DD.

// Keep digits only and add the slashes automatically: 24051990 -> 24/05/1990
export function formatDobInput(text: string): string {
  const d = text.replace(/\D/g, '').slice(0, 8);
  if (d.length <= 2) return d;
  if (d.length <= 4) return `${d.slice(0, 2)}/${d.slice(2)}`;
  return `${d.slice(0, 2)}/${d.slice(2, 4)}/${d.slice(4)}`;
}

// '1990-05-24' -> '24/05/1990'
export function isoToDobInput(iso: string | null): string {
  if (!iso) return '';
  const [y, m, d] = iso.split('-');
  return y && m && d ? `${d}/${m}/${y}` : '';
}

// '24/05/1990' -> '1990-05-24'. Returns null if empty, throws if invalid.
export function dobInputToIso(text: string): string | null {
  const t = text.trim();
  if (!t) return null;
  const m = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(t);
  const day = m ? Number(m[1]) : 0;
  const month = m ? Number(m[2]) : 0;
  const year = m ? Number(m[3]) : 0;
  // Build the date in local time and check it did not roll over (e.g. 31/02 -> 3 March).
  // Do not compare via toISOString(): that converts to UTC and breaks in Malaysia (UTC+8).
  const date = new Date(year, month - 1, day);
  const real = !!m && date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day;
  if (!real) throw new Error('Please enter a real date of birth, for example 24/05/1990.');
  if (date > new Date() || year < 1900) throw new Error('Please check your date of birth.');
  return `${m[3]}-${m[2]}-${m[1]}`;
}

export function ageFromDob(dob: string | null): number | null {
  if (!dob) return null;
  const d = new Date(`${dob}T00:00:00`);
  if (Number.isNaN(d.getTime())) return null;
  const now = new Date();
  let age = now.getFullYear() - d.getFullYear();
  const hadBirthday =
    now.getMonth() > d.getMonth() || (now.getMonth() === d.getMonth() && now.getDate() >= d.getDate());
  if (!hadBirthday) age -= 1;
  return age >= 0 ? age : null;
}
