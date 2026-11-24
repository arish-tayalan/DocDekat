import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import * as DocumentPicker from 'expo-document-picker';
import { ImageManipulator, SaveFormat } from 'expo-image-manipulator';
import * as ImagePicker from 'expo-image-picker';

import { openFileFrom } from '@/lib/openFile';
import { supabase } from '@/lib/supabase';

// Same limits as the database and the private "labs" bucket (they are enforced there too).
export const LAB_MAX_BYTES = 5 * 1024 * 1024;
export const LAB_MAX_FILES = 30;

export type LabUpload = {
  id: string;
  patient_id: string;
  title: string;
  taken_on: string | null;
  file_path: string;
  mime_type: 'application/pdf' | 'image/jpeg';
  size_bytes: number;
  created_at: string;
};

export function prettySize(bytes: number): string {
  return bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

// ---- Reading -----------------------------------------------------------------

export function useMyLabs(patientId?: string) {
  return useQuery({
    queryKey: ['my_labs', patientId],
    enabled: !!patientId,
    queryFn: async () => {
      const { data, error } = await supabase.from('lab_uploads').select('*').order('created_at', { ascending: false });
      if (error) throw new Error(error.message);
      return (data ?? []) as LabUpload[];
    },
  });
}

// A doctor's view: only during an accepted/active consult with sharing on (the database decides).
export function useConsultLabs(consultId?: string, enabled = true) {
  return useQuery({
    queryKey: ['consult_labs', consultId],
    enabled: !!consultId && enabled,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('consult_lab_uploads')
        .select('id, patient_id, title, taken_on, file_path, mime_type, size_bytes, created_at')
        .eq('consult_id', consultId!)
        .order('created_at', { ascending: false });
      if (error) throw new Error(error.message);
      return (data ?? []) as LabUpload[];
    },
  });
}

// Short-lived link (60 seconds). The database decides who may get one.
export async function openLabFile(path: string): Promise<void> {
  await openFileFrom(async () => {
    const { data, error } = await supabase.storage.from('labs').createSignedUrl(path, 60);
    if (error || !data?.signedUrl) throw new Error('Could not open the file. Please try again.');
    return data.signedUrl;
  });
}

// ---- Choosing a file -----------------------------------------------------------------------

export type PickedFile = { uri: string; kind: 'pdf' | 'jpg'; suggestedTitle: string };

function titleFromName(name: string | null | undefined): string {
  const base = (name ?? '').replace(/\.[^.]+$/, '').replace(/[_-]+/g, ' ').trim();
  return base.slice(0, 100);
}

export async function pickPdf(): Promise<PickedFile | null> {
  const res = await DocumentPicker.getDocumentAsync({ type: 'application/pdf', copyToCacheDirectory: true });
  if (res.canceled || !res.assets?.[0]) return null;
  const a = res.assets[0];
  if (a.size != null && a.size > LAB_MAX_BYTES) throw new Error('That PDF is over 5 MB. Please choose a smaller one.');
  return { uri: a.uri, kind: 'pdf', suggestedTitle: titleFromName(a.name) };
}

// Photos are shrunk (max 1600 px wide) and saved as JPEG, so they stay well under 5 MB and
// iPhone HEIC photos work too.
async function toJpeg(uri: string, width?: number): Promise<string> {
  const ctx = ImageManipulator.manipulate(uri);
  if (width && width > 1600) ctx.resize({ width: 1600 });
  const image = await ctx.renderAsync();
  const out = await image.saveAsync({ format: SaveFormat.JPEG, compress: 0.7 });
  return out.uri;
}

export async function pickPhoto(from: 'library' | 'camera'): Promise<PickedFile | null> {
  if (from === 'camera') {
    const perm = await ImagePicker.requestCameraPermissionsAsync();
    if (!perm.granted) throw new Error('Camera permission was denied. You can choose a photo from your library instead.');
  } else {
    const perm = await ImagePicker.requestMediaLibraryPermissionsAsync();
    if (!perm.granted) throw new Error('Photo access was denied. You can upload a PDF instead.');
  }
  const res =
    from === 'camera'
      ? await ImagePicker.launchCameraAsync({ mediaTypes: ['images'], quality: 1 })
      : await ImagePicker.launchImageLibraryAsync({ mediaTypes: ['images'], quality: 1 });
  if (res.canceled || !res.assets?.[0]) return null;
  const a = res.assets[0];
  return { uri: await toJpeg(a.uri, a.width), kind: 'jpg', suggestedTitle: titleFromName(a.fileName) || 'Lab photo' };
}

// ---- Uploading and deleting ----------------------------------------------------------------

function randomName(): string {
  return Array.from({ length: 16 }, () => Math.floor(Math.random() * 16).toString(16)).join('');
}

export function useUploadLab(patientId?: string) {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (input: { file: PickedFile; title: string; takenOn: string | null }) => {
      if (!patientId) throw new Error('Please log in again.');
      const bytes = await (await fetch(input.file.uri)).arrayBuffer();
      if (bytes.byteLength > LAB_MAX_BYTES) throw new Error('That file is over 5 MB. Please choose a smaller one.');

      const ext = input.file.kind === 'pdf' ? 'pdf' : 'jpg';
      const path = `${patientId}/${randomName()}.${ext}`;
      const up = await supabase.storage.from('labs').upload(path, bytes, {
        contentType: input.file.kind === 'pdf' ? 'application/pdf' : 'image/jpeg',
        upsert: false,
      });
      if (up.error) throw new Error('The upload failed. Please check your connection and try again.');

      // Register it. If the database refuses (limit reached, bad title...), clean the file up again.
      const { error } = await supabase.rpc('register_lab_upload', {
        p_path: path,
        p_title: input.title,
        p_taken_on: input.takenOn,
      });
      if (error) {
        await supabase.storage.from('labs').remove([path]);
        throw new Error(error.message);
      }
    },
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['my_labs'] }),
  });
}

// The database row goes first (so a doctor loses access at once); then we remove the file itself.
export function useDeleteLab() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (id: string) => {
      const { data, error } = await supabase.rpc('delete_lab_upload', { p_id: id });
      if (error) throw new Error(error.message);
      const removed = await supabase.storage.from('labs').remove([data as string]);
      return { fileRemoved: !removed.error };
    },
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['my_labs'] }),
  });
}
