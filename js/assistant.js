// BliGO - assistant IA des agents (07/12/2026)
//
// Bouton « Assistant » en haut du logiciel : panneau de discussion,
// réponse affichée au fur et à mesure (Edge Function assistant-agent).
// La conversation reste dans l'onglet (sessionStorage) et disparaît à la
// fermeture du logiciel : poste partagé, rien n'est gardé ailleurs.

import { supabase } from './supabaseClient.js?v=20261023';
import { SUPABASE_URL, SUPABASE_ANON_KEY } from './config.js?v=20261016d';

const CLE = 'bligo_assistant_conversation';
const SUGGESTIONS = [
  'Comment faire une cotation ?',
  'À quoi sert une notice chapeau ?',
  'Comment prolonger un prêt ?',
];

let conversation = [];
try { conversation = JSON.parse(sessionStorage.getItem(CLE) || '[]'); } catch (e) { conversation = []; }
let enCours = false;

const style = document.createElement('style');
style.textContent = `
#bligo-assistant { position: fixed; right: 16px; top: 64px; z-index: 56;
  width: min(420px, calc(100vw - 24px)); height: min(640px, calc(100vh - 80px)); display: none; flex-direction: column;
  background: #fff; border-radius: 18px; box-shadow: 0 12px 40px rgb(0 0 0 / .25); overflow: hidden; color: #1f2a28; }
#bligo-assistant.ouvert { display: flex; }
#bligo-assistant header { display: flex; align-items: center; gap: 8px; padding: 14px 16px;
  background: rgb(var(--color-brand-rgb, 27 75 67)); color: #fff; }
#bligo-assistant header p { margin: 0; flex: 1; font-weight: 700; font-size: 15px; }
#bligo-assistant header button { background: transparent; border: 0; color: #fff; cursor: pointer; font-size: 12px;
  font-family: inherit; padding: 6px 8px; border-radius: 8px; }
#bligo-assistant header button:hover { background: rgb(255 255 255 / .12); }
#bligo-assistant .ba-fil { flex: 1; overflow-y: auto; padding: 16px; display: flex; flex-direction: column; gap: 12px;
  overscroll-behavior: contain; }
#bligo-assistant .ba-msg { max-width: 88%; padding: 10px 13px; border-radius: 14px; font-size: 14px; line-height: 1.5;
  overflow-wrap: anywhere; }
#bligo-assistant .ba-msg p { margin: 0 0 8px; } #bligo-assistant .ba-msg p:last-child { margin-bottom: 0; }
#bligo-assistant .ba-msg ul, #bligo-assistant .ba-msg ol { margin: 0 0 8px; padding-left: 20px; }
#bligo-assistant .ba-msg li { margin-bottom: 3px; }
#bligo-assistant .ba-agent { align-self: flex-end; background: rgb(var(--color-brand-rgb, 27 75 67)); color: #fff; border-bottom-right-radius: 4px; }
#bligo-assistant .ba-ia { align-self: flex-start; background: #F4F1EA; border-bottom-left-radius: 4px; }
#bligo-assistant .ba-erreur { align-self: stretch; background: #FDECEA; color: #8A1C12; font-size: 13px; }
#bligo-assistant .ba-accueil { font-size: 14px; color: #4a5654; line-height: 1.5; }
#bligo-assistant .ba-suggestions { display: flex; flex-direction: column; gap: 8px; margin-top: 12px; }
#bligo-assistant .ba-suggestions button { text-align: left; background: #fff; border: 1px solid #E5DED0; border-radius: 12px;
  padding: 9px 12px; font: 500 13px/1.3 inherit; font-family: inherit; color: #1f2a28; cursor: pointer; }
#bligo-assistant .ba-suggestions button:hover { border-color: #A9550D; }
#bligo-assistant form { display: flex; gap: 8px; padding: 10px 12px 4px; border-top: 1px solid #EEE8DC; }
#bligo-assistant textarea { flex: 1; resize: none; border: 1px solid #E5DED0; border-radius: 12px; padding: 9px 11px;
  font: 14px/1.4 inherit; font-family: inherit; max-height: 120px; color: #1f2a28; }
#bligo-assistant textarea:focus { outline: 2px solid rgb(var(--color-brand-rgb, 27 75 67)); outline-offset: 0; }
#bligo-assistant form button { border: 0; border-radius: 12px; padding: 0 14px; cursor: pointer; font: 600 14px inherit;
  font-family: inherit; background: rgb(var(--color-brand-rgb, 27 75 67)); color: #fff; }
#bligo-assistant form button:disabled { opacity: .5; cursor: default; }
#bligo-assistant .ba-pied { font-size: 11px; color: #6b7573; padding: 4px 14px 10px; }
html.native-app #bligo-assistant { right: 0; top: 0; width: 100vw; height: 100dvh; border-radius: 0;
  padding-top: env(safe-area-inset-top); padding-bottom: env(safe-area-inset-bottom); }
html.native-app #bligo-assistant textarea { font-size: 16px !important; }
@media print { #bligo-assistant { display: none !important; } }
`;
document.head.appendChild(style);

// Bouton « Assistant » dans l'en-tête du logiciel (admin.html), affiché
// une fois le compte agent vérifié.
const bouton = document.getElementById('assistant-ouvrir');

const panneau = document.createElement('section');
panneau.id = 'bligo-assistant';
panneau.setAttribute('role', 'dialog');
panneau.setAttribute('aria-label', 'Assistant BliGO');
panneau.innerHTML = `
  <header>
    <p>Assistant BliGO</p>
    <button type="button" data-action="nouvelle">Nouvelle question</button>
    <button type="button" data-action="fermer" aria-label="Fermer l'assistant" style="font-size:20px;line-height:1">×</button>
  </header>
  <div class="ba-fil" aria-live="polite"></div>
  <form>
    <textarea rows="1" maxlength="2000" placeholder="Pose ta question…" aria-label="Ta question"></textarea>
    <button type="submit">Envoyer</button>
  </form>
  <p class="ba-pied">L'assistant peut se tromper : vérifie les points importants. N'y écris pas de données d'usagers.</p>`;

document.body.append(panneau);
const fil = panneau.querySelector('.ba-fil');
const champ = panneau.querySelector('textarea');
const envoyer = panneau.querySelector('form button');

function echapper(t) {
  return t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

// Mise en forme légère : paragraphes, listes, gras.
function miseEnForme(texte) {
  const lignes = echapper(texte).split('\n');
  let html = '', liste = null;
  const fermer = () => { if (liste) { html += `</${liste}>`; liste = null; } };
  for (const brute of lignes) {
    const l = brute.trim().replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>');
    let m;
    if ((m = l.match(/^[-*•]\s+(.*)/))) {
      if (liste !== 'ul') { fermer(); html += '<ul>'; liste = 'ul'; }
      html += `<li>${m[1]}</li>`;
    } else if ((m = l.match(/^\d+[.)]\s+(.*)/))) {
      if (liste !== 'ol') { fermer(); html += '<ol>'; liste = 'ol'; }
      html += `<li>${m[1]}</li>`;
    } else if (!l) {
      fermer();
    } else {
      fermer();
      html += `<p>${l.replace(/^#+\s*/, '')}</p>`;
    }
  }
  fermer();
  return html;
}

function bulle(role, texte, classe) {
  const div = document.createElement('div');
  div.className = 'ba-msg ' + (classe || (role === 'user' ? 'ba-agent' : 'ba-ia'));
  if (role === 'user') div.textContent = texte; else div.innerHTML = miseEnForme(texte);
  fil.appendChild(div);
  fil.scrollTop = fil.scrollHeight;
  return div;
}

function afficher() {
  fil.innerHTML = '';
  if (!conversation.length) {
    fil.innerHTML = `<div class="ba-accueil">Pose-moi tes questions sur BliGO ou sur ton métier : catalogage, cotation, désherbage, prêts, statistiques…
      <div class="ba-suggestions">${SUGGESTIONS.map(s => `<button type="button">${echapper(s)}</button>`).join('')}</div></div>`;
    fil.querySelectorAll('.ba-suggestions button').forEach(b => b.addEventListener('click', () => poser(b.textContent)));
    return;
  }
  conversation.forEach(m => bulle(m.role, m.content));
}

function sauver() {
  try { sessionStorage.setItem(CLE, JSON.stringify(conversation.slice(-20))); } catch (e) { /* stockage plein : tant pis */ }
}

function ecranOuvert() {
  const ecran = [...document.querySelectorAll('.agent-screen')].find(el => !el.classList.contains('hidden'));
  if (!ecran) return '';
  const id = ecran.id.replace(/^screen-/, '');
  const nav = document.querySelector(`.agent-nav-btn[data-screen="${id}"]`);
  return (nav?.textContent || ecran.querySelector('h2')?.textContent || id).replace(/\s+/g, ' ').trim();
}

async function poser(question) {
  question = String(question || '').trim();
  if (!question || enCours) return;
  enCours = true; envoyer.disabled = true;
  if (!conversation.length) fil.innerHTML = '';
  conversation.push({ role: 'user', content: question });
  sauver();
  bulle('user', question);
  champ.value = ''; champ.style.height = '';
  const reponse = bulle('assistant', '…');
  let texte = '';
  try {
    const { data: { session } } = await supabase.auth.getSession();
    const res = await fetch(`${SUPABASE_URL}/functions/v1/assistant-agent`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${session?.access_token || ''}`,
      },
      body: JSON.stringify({
        messages: conversation,
        ecran: ecranOuvert(),
        direction: !!document.querySelector('[data-direction-only]:not(.hidden)'),
      }),
    });
    if (!res.ok || (res.headers.get('content-type') || '').includes('application/json')) {
      const info = await res.json().catch(() => ({}));
      throw new Error(info.message || "L'assistant n'a pas pu répondre.");
    }
    const lecteur = res.body.getReader();
    const decodeur = new TextDecoder();
    for (;;) {
      const { value, done } = await lecteur.read();
      if (done) break;
      texte += decodeur.decode(value, { stream: true });
      reponse.innerHTML = miseEnForme(texte);
      fil.scrollTop = fil.scrollHeight;
    }
    texte = texte.trim() || "Je n'ai pas de réponse, reformule ta question.";
    const restant = Number(res.headers.get('x-assistant-restant'));
    if (res.headers.has('x-assistant-restant') && restant <= 10) {
      texte += `\n\n(${restant} question${restant > 1 ? 's' : ''} restante${restant > 1 ? 's' : ''} pour l'instant)`;
    }
    reponse.innerHTML = miseEnForme(texte);
    conversation.push({ role: 'assistant', content: texte });
  } catch (e) {
    reponse.remove();
    conversation.pop();  // la question sans réponse n'est pas gardée
    bulle('assistant', e.message || "L'assistant n'a pas pu répondre. Réessaie dans un instant.", 'ba-erreur');
  } finally {
    sauver();
    enCours = false; envoyer.disabled = false;
    champ.focus();
  }
}

function ouvrir() {
  panneau.classList.add('ouvert');
  afficher();
  setTimeout(() => champ.focus(), 50);
}
function fermer() {
  panneau.classList.remove('ouvert');
  bouton?.focus();
}

bouton?.addEventListener('click', () => (panneau.classList.contains('ouvert') ? fermer() : ouvrir()));
panneau.querySelector('[data-action="fermer"]').addEventListener('click', fermer);
panneau.querySelector('[data-action="nouvelle"]').addEventListener('click', () => {
  if (enCours) return;
  conversation = []; sauver(); afficher(); champ.focus();
});
panneau.querySelector('form').addEventListener('submit', e => { e.preventDefault(); poser(champ.value); });
champ.addEventListener('keydown', e => {
  if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); poser(champ.value); }
  if (e.key === 'Escape') fermer();
});
champ.addEventListener('input', () => { champ.style.height = ''; champ.style.height = Math.min(champ.scrollHeight, 120) + 'px'; });
