import type { Session } from '@supabase/supabase-js';
import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';

import { unregisterPush } from '@/lib/push';
import { supabase } from '@/lib/supabase';

export type Role = 'patient' | 'doctor' | 'admin';

export type Profile = {
  id: string;
  role: Role;
  full_name: string;
  phone: string | null;
};

type AuthState = {
  session: Session | null;
  profile: Profile | null;
  loading: boolean; // true until we know whether someone is logged in
  signOut: () => Promise<void>;
  refreshProfile: () => Promise<void>; // re-read the profile after editing it
};

const AuthContext = createContext<AuthState | null>(null);

// Wraps the whole app and shares "who is logged in" with every screen.
export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [loading, setLoading] = useState(true);

  // 1) Track the session (restored from AsyncStorage on app start).
  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session);
      if (!data.session) setLoading(false);
    });
    const { data: sub } = supabase.auth.onAuthStateChange((_event, next) => {
      setSession(next);
      if (!next) {
        setProfile(null);
        setLoading(false);
      }
    });
    return () => sub.subscription.unsubscribe();
  }, []);

  // 2) Load the profile row whenever the logged-in user changes.
  const userId = session?.user.id;
  useEffect(() => {
    if (!userId) return;
    let cancelled = false;
    setLoading(true);
    supabase
      .from('profiles')
      .select('id, role, full_name, phone')
      .eq('id', userId)
      .single()
      .then(({ data }) => {
        if (cancelled) return;
        setProfile((data as Profile | null) ?? null);
        setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [userId]);

  const signOut = async () => {
    await unregisterPush(); // while still logged in, so this phone stops getting your notifications
    await supabase.auth.signOut();
  };

  const refreshProfile = async () => {
    if (!userId) return;
    const { data } = await supabase
      .from('profiles')
      .select('id, role, full_name, phone')
      .eq('id', userId)
      .single();
    if (data) setProfile(data as Profile);
  };

  return (
    <AuthContext.Provider value={{ session, profile, loading, signOut, refreshProfile }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside <AuthProvider>');
  return ctx;
}
