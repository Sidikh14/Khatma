import { supabase } from './supabase';

/** Traduit les erreurs de la base en messages clairs. */
const MESSAGES: Record<string, string> = {
  already_taken: 'Cette sourate vient d’être prise ou lue par un autre membre du cercle.',
  not_member: 'Tu ne fais pas partie de ce cercle.',
  too_many_reserved: 'Tu as déjà beaucoup de sourates en cours. Valide-en une avant d’en prendre une autre.',
  not_your_reserved_part: 'Cette sourate n’est pas réservée à ton nom.',
  not_your_done_part: 'Cette sourate n’est pas validée à ton nom.',
  owner_only: 'Seul le propriétaire du cercle peut faire cela.',
  too_many_circles: 'Tu as atteint le nombre maximum de cercles.',
  too_many_attempts: 'Trop d’essais de code. Réessaie dans une heure.',
  circle_full: 'Ce cercle est complet.',
};

export function circleError(err: { message?: string } | null): string | null {
  if (!err) return null;
  const key = Object.keys(MESSAGES).find((k) => err.message?.includes(k));
  return key ? MESSAGES[key] : 'Une erreur est survenue. Réessaie.';
}

export type Part = {
  circle_id: string;
  sourate: number;
  user_id: string | null; // null = ancien membre
  status: 'reserved' | 'done';
};

export async function createCircle(name: string) {
  const { data, error } = await supabase.rpc('create_circle', { p_name: name });
  return { circle: data, error: circleError(error) };
}

/** Retourne l'id du cercle, ou null si le code est invalide. */
export async function joinCircle(code: string) {
  const { data, error } = await supabase.rpc('join_circle', { p_code: code });
  return { circleId: (data as string | null) ?? null, error: circleError(error) };
}

export async function leaveCircle(circleId: string) {
  const { error } = await supabase.rpc('leave_circle', { p_circle: circleId });
  return circleError(error);
}

export async function reservePart(circleId: string, sourate: number) {
  const { error } = await supabase.rpc('reserve_part', { p_circle: circleId, p_sourate: sourate });
  return circleError(error);
}

export async function completePart(circleId: string, sourate: number) {
  const { error } = await supabase.rpc('complete_part', { p_circle: circleId, p_sourate: sourate });
  return circleError(error);
}

export async function undoPart(circleId: string, sourate: number) {
  const { error } = await supabase.rpc('undo_part', { p_circle: circleId, p_sourate: sourate });
  return circleError(error);
}

export async function releasePart(circleId: string, sourate: number) {
  const { error } = await supabase.rpc('release_part', { p_circle: circleId, p_sourate: sourate });
  return circleError(error);
}

export async function balanceCircle(circleId: string) {
  const { data, error } = await supabase.rpc('balance_circle', { p_circle: circleId });
  return { versesDistributed: (data as number | null) ?? 0, error: circleError(error) };
}

export async function fetchParts(circleId: string): Promise<Part[]> {
  const { data } = await supabase
    .from('circle_parts')
    .select('circle_id, sourate, user_id, status')
    .eq('circle_id', circleId);
  return (data as Part[]) ?? [];
}

/** Progression du cercle : { verses_done, verses_reserved, sourates_done } (absent = 0). */
export async function fetchCircleProgress(circleId: string) {
  const { data } = await supabase
    .from('circle_progress')
    .select('verses_done, verses_reserved, sourates_done')
    .eq('circle_id', circleId)
    .maybeSingle();
  return data ?? { verses_done: 0, verses_reserved: 0, sourates_done: 0 };
}

/**
 * Temps réel : chaque changement de part (réservée, lue, libérée) arrive sur tous les téléphones
 * du cercle. À appeler dans un useEffect et à désabonner au démontage.
 */
export function subscribeToCircle(circleId: string, onChange: () => void) {
  const channel = supabase
    .channel(`circle:${circleId}`)
    .on(
      'postgres_changes',
      { event: '*', schema: 'public', table: 'circle_parts', filter: `circle_id=eq.${circleId}` },
      onChange,
    )
    .subscribe();
  return () => {
    supabase.removeChannel(channel);
  };
}

/** Progression solo : l'utilisateur ne voit que la sienne (RLS). */
export async function fetchSolo(): Promise<number[]> {
  const { data } = await supabase.from('solo_progress').select('sourate');
  return (data ?? []).map((r: { sourate: number }) => r.sourate);
}

export async function setSoloRead(userId: string, sourate: number, read: boolean) {
  if (read) {
    await supabase.from('solo_progress').upsert({ user_id: userId, sourate });
  } else {
    await supabase.from('solo_progress').delete().eq('user_id', userId).eq('sourate', sourate);
  }
}
