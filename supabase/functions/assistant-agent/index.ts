// BliGO - assistant IA des agents (07/12/2026)
//
// L'agent pose une question (sur le logiciel ou sur son métier) depuis le
// panneau « Assistant » du logiciel ; la réponse revient en texte brut, mot
// à mot (streaming), pour s'afficher au fur et à mesure.
//
// Coût maîtrisé (demande de Mégane : les grands réseaux pourraient faire
// grimper la facture) : plafond par agent et par jour, par médiathèque et
// par mois (communes.ia_assistant_limite_mois), et pour tout BliGO par mois.
// Les questions ne sont pas enregistrées, seulement les compteurs.
//
// Clé : secret ANTHROPIC_API_KEY (le même que lire-photo-livre).

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import Anthropic from 'npm:@anthropic-ai/sdk@1.3.0';
import { CONSIGNES, GUIDE } from './guide.ts';

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SUPABASE_ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY')!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const ANTHROPIC_API_KEY = Deno.env.get('ANTHROPIC_API_KEY');

// Modèle léger (choix de Mégane pour le coût, comme pour les photos).
// Pour passer au modèle intermédiaire : 'claude-sonnet-5-5' (environ 10 fois
// plus cher par question, plus sûr sur les questions métier pointues).
const MODEL = 'claude-haiku-5-5';

const PLAFOND_AGENT_JOUR = 40;
const PLAFOND_COMMUNE_MOIS_DEFAUT = 300;
const PLAFOND_GLOBAL_MOIS = Number(Deno.env.get('ASSISTANT_PLAFOND_GLOBAL_MOIS') || 5000);

const MAX_MESSAGES = 10;        // historique envoyé (5 échanges)
const MAX_CARACTERES = 2000;    // par message
const MAX_TOKENS_REPONSE = 1500;
const DEBUG = false;  // true : affiche l erreur technique dans la réponse (tests)

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Expose-Headers': 'x-assistant-restant',
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
}

function debutDuMois() {
  const now = new Date();
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1)).toISOString();
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ ok: false, message: 'Méthode non supportée' }, 405);

  const callerClient = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  });
  const { data: { user: caller }, error: authError } = await callerClient.auth.getUser();
  if (authError || !caller) return json({ ok: false, message: 'Non authentifié' }, 401);

  const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
  const { data: profile } = await admin.from('profiles').select('role, commune_id').eq('id', caller.id).maybeSingle();
  if (!['agent', 'super_admin'].includes(profile?.role)) return json({ ok: false, message: 'Réservé aux agents' }, 403);

  if (!ANTHROPIC_API_KEY) return json({ ok: false, code: 'pas_de_cle', message: "L'assistant n'est pas encore activé." });

  let body: { messages?: { role?: string; content?: string }[]; ecran?: string; direction?: boolean };
  try {
    body = await req.json();
  } catch {
    return json({ ok: false, message: 'Corps de requête invalide' }, 400);
  }

  // Historique : rôles alternés, textes coupés, se termine par l'agent.
  const messages = (Array.isArray(body.messages) ? body.messages : [])
    .filter(m => (m.role === 'user' || m.role === 'assistant') && typeof m.content === 'string' && m.content.trim())
    .slice(-MAX_MESSAGES)
    .map(m => ({ role: m.role as 'user' | 'assistant', content: m.content!.slice(0, MAX_CARACTERES) }));
  while (messages.length && messages[0].role !== 'user') messages.shift();
  if (!messages.length || messages[messages.length - 1].role !== 'user') {
    return json({ ok: false, message: 'Question manquante' }, 400);
  }

  // Plafonds (le super-admin n'est pas limité).
  let restant: number | null = null;
  if (profile?.role === 'agent') {
    const depuis24h = new Date(Date.now() - 24 * 3600 * 1000).toISOString();
    const [{ data: commune }, jour, mois, global] = await Promise.all([
      admin.from('communes').select('ia_assistant_limite_mois').eq('id', profile.commune_id).maybeSingle(),
      admin.from('ia_assistant_usage').select('id', { count: 'exact', head: true }).eq('user_id', caller.id).gte('created_at', depuis24h),
      admin.from('ia_assistant_usage').select('id', { count: 'exact', head: true }).eq('commune_id', profile.commune_id).gte('created_at', debutDuMois()),
      admin.from('ia_assistant_usage').select('id', { count: 'exact', head: true }).gte('created_at', debutDuMois()),
    ]);
    const limiteCommune = commune?.ia_assistant_limite_mois ?? PLAFOND_COMMUNE_MOIS_DEFAUT;
    if (limiteCommune <= 0) {
      return json({ ok: false, code: 'desactive', message: "L'assistant n'est pas activé pour ta médiathèque." });
    }
    if ((global.count ?? 0) >= PLAFOND_GLOBAL_MOIS) {
      return json({ ok: false, code: 'limite_atteinte', message: "L'assistant est en pause jusqu'au 1er du mois prochain." });
    }
    if ((mois.count ?? 0) >= limiteCommune) {
      return json({ ok: false, code: 'limite_atteinte', message: `Ta médiathèque a posé ses ${limiteCommune} questions du mois. L'assistant revient le 1er du mois prochain.` });
    }
    if ((jour.count ?? 0) >= PLAFOND_AGENT_JOUR) {
      return json({ ok: false, code: 'limite_atteinte', message: `Tu as posé tes ${PLAFOND_AGENT_JOUR} questions des dernières 24 heures. Réessaie demain.` });
    }
    restant = Math.min(limiteCommune - (mois.count ?? 0), PLAFOND_AGENT_JOUR - (jour.count ?? 0)) - 1;
  }

  // Compté dès maintenant, pour que des questions envoyées en rafale ne
  // passent pas toutes sous le plafond.
  const { data: ligne } = await admin.from('ia_assistant_usage')
    .insert({ commune_id: profile?.commune_id ?? null, user_id: caller.id, model: MODEL })
    .select('id').single();

  // Contexte de l'écran : ajouté à la dernière question, pas aux consignes,
  // pour garder les consignes et le guide en cache d'une question à l'autre.
  const ecran = String(body.ecran || '').slice(0, 80);
  const contexte = `[Écran ouvert : ${ecran || 'inconnu'} · ${body.direction ? 'agent de direction' : 'agent'}]\n\n`;
  messages[messages.length - 1] = { role: 'user', content: contexte + messages[messages.length - 1].content };

  const client = new Anthropic({ apiKey: ANTHROPIC_API_KEY });
  const encoder = new TextEncoder();

  const flux = new ReadableStream({
    async start(controller) {
      try {
        const stream = client.messages.stream({
          model: MODEL,
          max_tokens: MAX_TOKENS_REPONSE,
          output_config: { effort: 'low' },
          system: [
            { type: 'text', text: CONSIGNES },
            { type: 'text', text: GUIDE, cache_control: { type: 'ephemeral' } },
          ],
          messages,
        });
        for await (const event of stream) {
          if (event.type === 'content_block_delta' && event.delta.type === 'text_delta') {
            controller.enqueue(encoder.encode(event.delta.text));
          }
        }
        const final = await stream.finalMessage();
        if (final.stop_reason === 'refusal') {
          controller.enqueue(encoder.encode("Je ne peux pas répondre à cette question."));
        } else if (final.stop_reason === 'max_tokens') {
          controller.enqueue(encoder.encode('…\n\n(Réponse coupée : demande-moi la suite.)'));
        }
        if (ligne?.id) {
          await admin.from('ia_assistant_usage').update({
            input_tokens: final.usage.input_tokens,
            cache_read_tokens: final.usage.cache_read_input_tokens ?? 0,
            cache_write_tokens: final.usage.cache_creation_input_tokens ?? 0,
            output_tokens: final.usage.output_tokens,
          }).eq('id', ligne.id);
        }
      } catch (e) {
        console.error('assistant-agent', e);
        // Question sans réponse : elle ne compte pas dans les plafonds.
        if (ligne?.id) await admin.from('ia_assistant_usage').delete().eq('id', ligne.id);
        controller.enqueue(encoder.encode("\n\nL'assistant n'a pas pu répondre. Réessaie dans un instant." + (DEBUG ? ' ' + String((e as Error)?.message || e) : '')));
      } finally {
        controller.close();
      }
    },
  });

  const headers: Record<string, string> = { ...corsHeaders, 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-cache' };
  if (restant !== null) headers['x-assistant-restant'] = String(Math.max(0, restant));
  return new Response(flux, { headers });
});
