import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import type { Session, User } from '@supabase/supabase-js';
import { supabase } from '../../services/supabase';

type AuthState = {
  session: Session | null;
  user: User | null;
  loading: boolean;
  signUp: (displayName: string, email: string, password: string) => Promise<string | null>;
  signIn: (email: string, password: string) => Promise<string | null>;
  signOut: () => Promise<void>;
  deleteAccount: () => Promise<string | null>;
};

const AuthContext = createContext<AuthState | null>(null);

/** Messages en français ; on ne renvoie jamais le texte technique brut à l'utilisateur. */
function frError(message: string): string {
  const m = message.toLowerCase();
  if (m.includes('invalid login credentials')) return 'E-mail ou mot de passe incorrect.';
  if (m.includes('email not confirmed')) return 'Confirme ton e-mail avant de te connecter (vérifie ta boîte de réception).';
  if (m.includes('password should be at least') || m.includes('weak')) return 'Mot de passe trop faible : choisis-en un plus long et plus varié.';
  if (m.includes('rate limit') || m.includes('too many')) return 'Trop de tentatives. Réessaie dans quelques minutes.';
  if (m.includes('network') || m.includes('fetch')) return 'Pas de connexion. Réessaie quand tu as du réseau.';
  return 'Une erreur est survenue. Réessaie.';
}

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    // 1) Retrouve la session enregistrée au lancement : pas de nouvelle connexion à faire.
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session);
      setLoading(false);
    });
    // 2) Suit les changements : connexion, renouvellement du jeton, déconnexion.
    const { data: sub } = supabase.auth.onAuthStateChange((_event, next) => setSession(next));
    return () => sub.subscription.unsubscribe();
  }, []);

  const signUp = useCallback(async (displayName: string, email: string, password: string) => {
    const name = displayName.trim();
    if (!name) return 'Entre ton prénom.';
    if (password.length < 10) return 'Le mot de passe doit contenir au moins 10 caractères.';
    const { error } = await supabase.auth.signUp({
      email: email.trim().toLowerCase(),
      password,
      options: { data: { display_name: name } }, // lu par le trigger handle_new_user
    });
    return error ? frError(error.message) : null;
  }, []);

  const signIn = useCallback(async (email: string, password: string) => {
    const { error } = await supabase.auth.signInWithPassword({
      email: email.trim().toLowerCase(),
      password,
    });
    return error ? frError(error.message) : null;
  }, []);

  // Seule action qui met fin à la session : le bouton « Se déconnecter ».
  const signOut = useCallback(async () => {
    await supabase.auth.signOut();
  }, []);

  const deleteAccount = useCallback(async () => {
    const { error } = await supabase.rpc('delete_my_account');
    if (error) return frError(error.message);
    await supabase.auth.signOut();
    return null;
  }, []);

  const value = useMemo<AuthState>(
    () => ({ session, user: session?.user ?? null, loading, signUp, signIn, signOut, deleteAccount }),
    [session, loading, signUp, signIn, signOut, deleteAccount],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth doit être utilisé dans <AuthProvider>');
  return ctx;
}
