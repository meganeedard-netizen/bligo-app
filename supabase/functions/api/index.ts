// BliGO - API REST usagers pour les éditeurs partenaires (postes publics Neos /
// Novatice, 01/12/2026).
// Base : https://<projet>.supabase.co/functions/v1/api/v1
//   GET  /v1/etat                  -> le service répond
//   POST /v1/authentification      -> { identifiant, mot_de_passe } : vérifie et renvoie l'usager
//   GET  /v1/usagers/{identifiant} -> l'usager, sans mot de passe (carte scannée)
//   POST /v1/mot-de-passe          -> { identifiant, mot_de_passe_actuel, nouveau_mot_de_passe } : change et renvoie l'usager
// Accès : en-tête X-API-Key (clé propre à chaque partenaire, limitée à ses
// médiathèques, adresses IP filtrables). Déployée sans vérification JWT.
// L'identifiant peut être le n° de carte (3 lettres + 6 chiffres, ex. CLA482615) ou l'e-mail.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  { auth: { persistSession: false } });

const HEADERS = {
  'Content-Type': 'application/json; charset=utf-8',
  'Cache-Control': 'no-store',
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'x-api-key, content-type',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
};
const out = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: HEADERS });
const err = (status: number, code: string, message: string) => out({ erreur: code, message }, status);

async function sha256(s: string) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, '0')).join('');
}

function clientIp(req: Request) {
  return (req.headers.get('x-forwarded-for') || '').split(',')[0].trim() || req.headers.get('x-real-ip') || '';
}

async function journal(client_id: number | null, route: string, identifiant: string | null, user_id: string | null, resultat: string, ip: string) {
  await db.from('api_journal').insert({ client_id, route, identifiant, user_id, resultat, ip });
}

type U = Record<string, any>;

function ageAt(birth: string | null, year: number | null) {
  if (birth) {
    const b = new Date(birth + 'T00:00:00Z'), n = new Date();
    let a = n.getUTCFullYear() - b.getUTCFullYear();
    if (n.getUTCMonth() < b.getUTCMonth() || (n.getUTCMonth() === b.getUTCMonth() && n.getUTCDate() < b.getUTCDate())) a--;
    return a;
  }
  return year ? new Date().getUTCFullYear() - year : null; // approximatif (année seule)
}

function usager(u: U) {
  const age = ageAt(u.birth_date, u.birth_year);
  const mineur = age == null ? null : age < 18;
  const fin = u.membership_expires_at ? String(u.membership_expires_at).slice(0, 10) : null;
  const today = new Date().toISOString().slice(0, 10);
  const compteValide = u.registration_status === 'valide';
  const abonnementValide = compteValide && (!fin || fin >= today);
  const parts = String(u.full_name || '').trim().split(/\s+/);
  let motif: string | null = null;
  if (!compteValide) motif = 'compte_non_valide';
  else if (!abonnementValide) motif = 'abonnement_expire';
  return {
    autorise: motif === null,
    motif,
    usager: {
      id: u.user_id,
      identifiant: u.pc_login,
      numero_carte: u.subscriber_number,
      prenom: u.first_name ?? (parts.length > 1 ? parts[0] : null),
      nom: u.last_name ?? (parts.length > 1 ? parts.slice(1).join(' ') : (parts[0] || null)),
      nom_complet: u.full_name,
      date_naissance: u.birth_date,
      annee_naissance: u.birth_year ?? (u.birth_date ? Number(String(u.birth_date).slice(0, 4)) : null),
      age,
      mineur,
      autorisation_parentale: mineur ? (u.parental_consent === true ? 1 : 0) : null,
      compte_valide: compteValide,
      abonnement: { valide: abonnementValide, date_fin: fin },
      charte_informatique: { exigee: !!u.require_charte, acceptee: !!u.charte_at, date: u.charte_at },
      reglement_interieur: { exige: !!u.require_reglement, accepte: !!u.reglement_at, date: u.reglement_at },
      doit_changer_mot_de_passe: !!u.must_change_password,
      mediatheque: { id: u.commune_id, nom: u.commune_name },
    },
  };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: HEADERS });
  const segs = new URL(req.url).pathname.split('/').filter(Boolean);
  const i = segs.indexOf('v1');
  const path = i >= 0 ? segs.slice(i + 1) : [];
  const ip = clientIp(req);

  if (path[0] === 'etat' && req.method === 'GET') return out({ ok: true, service: 'BliGO API usagers', version: '1.1' });

  // ----- clé d'API -----
  const key = req.headers.get('x-api-key') || '';
  if (!key) return err(401, 'cle_manquante', 'En-tête X-API-Key absent.');
  const { data: client } = await db.from('api_clients').select('id, commune_ids, allowed_ips, active')
    .eq('key_hash', await sha256(key)).maybeSingle();
  if (!client || !client.active) return err(401, 'cle_invalide', 'Clé d\'API inconnue ou désactivée.');
  if (client.allowed_ips?.length && !client.allowed_ips.includes(ip)) {
    await journal(client.id, path.join('/'), null, null, 'ip_refusee', ip);
    return err(403, 'ip_refusee', 'Adresse IP non autorisée pour cette clé.');
  }
  db.from('api_clients').update({ last_used_at: new Date().toISOString() }).eq('id', client.id).then(() => {});

  const find = async (ident: string): Promise<U | null> => {
    const { data } = await db.rpc('api_find_user', { p_ident: ident });
    const u = Array.isArray(data) ? data[0] : null;
    if (!u || !client.commune_ids.includes(Number(u.commune_id))) return null;
    // Prénom et nom séparés (03/12/2026).
    const { data: n } = await db.from('profiles').select('first_name, last_name').eq('id', u.user_id).maybeSingle();
    return { ...u, first_name: n?.first_name ?? null, last_name: n?.last_name ?? null };
  };
  let body: U = {};
  if (req.method === 'POST') { try { body = await req.json(); } catch { return err(400, 'json_invalide', 'Corps JSON invalide.'); } }
  const ident = String(body.identifiant ?? (path[0] === 'usagers' ? decodeURIComponent(path[1] || '') : '')).replace(/\s+/g, '');

  // ----- GET /usagers/{identifiant} -----
  if (path[0] === 'usagers' && req.method === 'GET') {
    if (!ident) return err(400, 'identifiant_manquant', 'Identifiant manquant.');
    const u = await find(ident);
    await journal(client.id, 'usagers', ident, u?.user_id ?? null, u ? 'ok' : 'inconnu', ip);
    return u ? out(usager(u)) : err(404, 'inconnu', 'Usager introuvable.');
  }

  // ----- POST /authentification et /mot-de-passe -----
  if ((path[0] === 'authentification' || path[0] === 'mot-de-passe') && req.method === 'POST') {
    const route = path[0];
    const pwd = String(route === 'authentification' ? body.mot_de_passe ?? '' : body.mot_de_passe_actuel ?? '');
    if (!ident || !pwd) return err(400, 'champs_manquants', 'Identifiant et mot de passe obligatoires.');
    const { data: fails } = await db.rpc('api_recent_failures', { p_ident: ident });
    if ((fails ?? 0) >= 5) {
      await journal(client.id, route, ident, null, 'bloque', ip);
      return err(429, 'trop_de_tentatives', 'Trop d\'essais : réessayer dans 15 minutes.');
    }
    const u = await find(ident);
    if (!u) { await journal(client.id, route, ident, null, 'inconnu', ip); return err(401, 'identifiants_incorrects', 'Identifiant ou mot de passe incorrect.'); }
    const { data: ok } = await db.rpc('api_check_password', { p_user_id: u.user_id, p_password: pwd });
    if (!ok) { await journal(client.id, route, ident, u.user_id, 'mot_de_passe_incorrect', ip); return err(401, 'identifiants_incorrects', 'Identifiant ou mot de passe incorrect.'); }

    if (route === 'authentification') {
      const r = usager(u);
      await journal(client.id, route, ident, u.user_id, r.autorise ? 'ok' : (r.motif || 'refuse'), ip);
      return out(r);
    }
    const nouveau = String(body.nouveau_mot_de_passe ?? '');
    if (nouveau.length < 8) return err(400, 'mot_de_passe_trop_court', 'Le nouveau mot de passe doit faire au moins 8 caractères.');
    if (nouveau === pwd) return err(400, 'mot_de_passe_identique', 'Le nouveau mot de passe doit être différent de l\'actuel.');
    const { error: upErr } = await db.auth.admin.updateUserById(u.user_id, { password: nouveau });
    if (upErr) { await journal(client.id, route, ident, u.user_id, 'erreur', ip); return err(500, 'erreur_interne', 'Changement impossible pour le moment.'); }
    await db.from('profiles').update({ must_change_password: false }).eq('id', u.user_id);
    await journal(client.id, route, ident, u.user_id, 'ok', ip);
    // 14/12/2026, demande Novatice : renvoyer l'usager comme /authentification,
    // pour éviter une 2e requête après le changement.
    return out({ ok: true, ...usager({ ...u, must_change_password: false }) });
  }

  return err(404, 'route_inconnue', 'Route inconnue. Voir la documentation de l\'API BliGO.');
});
