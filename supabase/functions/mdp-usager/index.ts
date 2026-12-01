// BliGO - Mot de passe d'un usager remis à sa date de naissance par un agent
// (01/12/2026, postes publics). Format JJMMAAAA, à changer à la 1re connexion
// (sur un ordinateur de la médiathèque via Neos, ou dans l'appli).
// Appelée depuis admin.html : supabase.functions.invoke('mdp-usager', { body: { user_id } }).
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const URL_ = Deno.env.get('SUPABASE_URL')!;
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  const caller = createClient(URL_, Deno.env.get('SUPABASE_ANON_KEY')!, {
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  });
  let body: { user_id?: string } = {};
  try { body = await req.json(); } catch { return json({ ok: false, message: 'Requête invalide' }, 400); }
  if (!body.user_id) return json({ ok: false, message: 'Usager manquant' }, 400);

  // Droit vérifié côté base avec le jeton de l'agent (même règle que la fiche usager).
  const { data: allowed, error: rightErr } = await caller.rpc('agent_can_manage_user', { p_user_id: body.user_id });
  if (rightErr || !allowed) return json({ ok: false, message: 'Réservé aux agents de la médiathèque de cet usager' }, 403);

  const admin = createClient(URL_, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const { data: p } = await admin.from('profiles').select('birth_date, role').eq('id', body.user_id).single();
  if (!p?.birth_date) return json({ ok: false, message: 'Renseigne d\'abord la date de naissance.' }, 400);
  if (p.role && p.role !== 'user' && p.role !== 'usager') return json({ ok: false, message: 'Impossible pour un compte agent.' }, 403);
  const [y, m, d] = String(p.birth_date).split('-');
  const pwd = `${d}${m}${y}`;
  const { error } = await admin.auth.admin.updateUserById(body.user_id, { password: pwd });
  if (error) return json({ ok: false, message: error.message }, 500);
  await admin.from('profiles').update({ must_change_password: true }).eq('id', body.user_id);
  return json({ ok: true });
});
