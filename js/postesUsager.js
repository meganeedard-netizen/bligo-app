// BliGO - Appli usager : mot de passe provisoire et chartes (01/12/2026).
// 1. Mot de passe provisoire (date de naissance donnée au comptoir) : l'usager
//    choisit le sien avant de continuer. Le même sert aux ordinateurs de la
//    médiathèque (Neos), avec son numéro de carte (3 lettres + 6 chiffres).
// 2. Charte informatique / règlement intérieur exigés par sa médiathèque et pas
//    encore acceptés : affichés une fois, à accepter.
// Ne bloque jamais l'appli en cas d'erreur réseau ou de SQL pas encore passé.

const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

function overlay(inner) {
  const el = document.createElement('div');
  el.className = 'fixed inset-0 z-[60] bg-black/50 flex items-center justify-center p-4';
  el.style.paddingTop = 'calc(1rem + env(safe-area-inset-top))';
  el.style.paddingBottom = 'calc(1rem + env(safe-area-inset-bottom))';
  el.innerHTML = `<div class="bg-white w-full max-w-md rounded-2xl p-5 flex flex-col gap-3 max-h-full overflow-y-auto overscroll-contain">${inner}</div>`;
  document.body.appendChild(el);
  return el;
}

function askNewPassword(supabase, pcLogin) {
  return new Promise(resolve => {
    const el = overlay(`
      <p class="text-base font-bold text-ink">Choisis ton mot de passe</p>
      <p class="text-sm text-ink/70">Ton mot de passe actuel est provisoire (ta date de naissance). Choisis le tien : il servira dans l'appli et sur les ordinateurs de la médiathèque${pcLogin ? `, avec ton numéro de carte <b>${esc(pcLogin)}</b>` : ''}.</p>
      <input type="password" id="pu-pwd" minlength="8" autocomplete="new-password" placeholder="Nouveau mot de passe (8 caractères minimum)" class="w-full bg-[#EEEDF2] rounded-xl px-4 py-3 text-base">
      <input type="password" id="pu-pwd2" minlength="8" autocomplete="new-password" placeholder="Confirmation" class="w-full bg-[#EEEDF2] rounded-xl px-4 py-3 text-base">
      <p id="pu-msg" class="text-xs text-center min-h-[16px] text-red-600"></p>
      <button type="button" id="pu-ok" class="w-full bg-brand text-white rounded-xl py-3 text-sm font-semibold">Enregistrer</button>`);
    el.querySelector('#pu-ok').onclick = async () => {
      const p1 = el.querySelector('#pu-pwd').value, p2 = el.querySelector('#pu-pwd2').value;
      const msg = el.querySelector('#pu-msg');
      if (p1.length < 8) { msg.textContent = '8 caractères minimum.'; return; }
      if (p1 !== p2) { msg.textContent = 'Les deux mots de passe ne correspondent pas.'; return; }
      msg.className = 'text-xs text-center min-h-[16px] text-ink/50'; msg.textContent = 'Enregistrement…';
      const { error } = await supabase.auth.updateUser({ password: p1 });
      if (error) {
        msg.className = 'text-xs text-center min-h-[16px] text-red-600';
        msg.textContent = /different from the old/i.test(error.message) ? 'Choisis un mot de passe différent de ta date de naissance.' : 'Ça n\'a pas marché, réessaie.';
        return;
      }
      await supabase.rpc('clear_must_change_password');
      el.remove(); resolve();
    };
  });
}

// Date de naissance manquante (compte créé avant le 03/12/2026) : demandée
// une fois. « Plus tard » : redemandée dans 7 jours.
const CLE_PLUS_TARD = 'bligo_naissance_plus_tard';
function askBirthDate(supabase) {
  try { if (Date.now() - Number(localStorage.getItem(CLE_PLUS_TARD) || 0) < 7 * 864e5) return Promise.resolve(); } catch (_) {}
  return new Promise(resolve => {
    const el = overlay(`
      <p class="text-base font-bold text-ink">Ta date de naissance</p>
      <input type="date" id="pu-birth" min="1900-01-01" max="${new Date().toISOString().slice(0, 10)}" class="w-full bg-[#EEEDF2] rounded-xl px-4 py-3 text-base">
      <p id="pu-msg" class="text-xs text-center min-h-[16px] text-red-600"></p>
      <button type="button" id="pu-ok" class="w-full bg-brand text-white rounded-xl py-3 text-sm font-semibold">Enregistrer</button>
      <button type="button" id="pu-later" class="w-full text-sm font-semibold text-ink/50 py-1">Plus tard</button>`);
    el.querySelector('#pu-later').onclick = () => { try { localStorage.setItem(CLE_PLUS_TARD, String(Date.now())); } catch (_) {} el.remove(); resolve(); };
    el.querySelector('#pu-ok').onclick = async () => {
      const v = el.querySelector('#pu-birth').value;
      const msg = el.querySelector('#pu-msg');
      if (!v) { msg.textContent = 'Indique ta date de naissance.'; return; }
      const { error } = await supabase.rpc('set_my_birth_date', { p_birth_date: v });
      if (error) { msg.textContent = 'Ça n\'a pas marché, réessaie.'; return; }
      el.remove(); resolve();
    };
  });
}

function askDocuments(supabase, docs) {
  return new Promise(resolve => {
    const blocks = docs.map(d => `
      <div class="border border-mango-100 rounded-xl p-3">
        <p class="text-sm font-bold text-ink mb-1">${esc(d.title)}</p>
        <div class="text-xs text-ink/70 whitespace-pre-line max-h-48 overflow-y-auto overscroll-contain">${esc(d.text)}</div>
        <label class="flex items-start gap-2 text-sm text-ink mt-2"><input type="checkbox" data-doc="${d.key}" class="mt-0.5 accent-[#F7901E]"> J'ai lu et j'accepte</label>
      </div>`).join('');
    const el = overlay(`
      <p class="text-base font-bold text-ink">Avant de continuer</p>
      <p class="text-sm text-ink/70">Ta médiathèque te demande d'accepter :</p>
      ${blocks}
      <p id="pu-msg" class="text-xs text-center min-h-[16px] text-red-600"></p>
      <button type="button" id="pu-ok" class="w-full bg-brand text-white rounded-xl py-3 text-sm font-semibold">Valider</button>`);
    el.querySelector('#pu-ok').onclick = async () => {
      const checked = k => !!el.querySelector(`[data-doc="${k}"]`)?.checked;
      if (docs.some(d => !checked(d.key))) { el.querySelector('#pu-msg').textContent = 'Coche chaque case pour continuer.'; return; }
      const { error } = await supabase.rpc('accept_my_documents', { p_charte: checked('charte'), p_reglement: checked('reglement') });
      if (error) { el.querySelector('#pu-msg').textContent = 'Ça n\'a pas marché, réessaie.'; return; }
      el.remove(); resolve();
    };
  });
}

export async function checkPostesUsager(supabase, userId) {
  try {
    const { data: p, error } = await supabase.from('profiles')
      .select('pc_login, birth_date, role, must_change_password, charte_informatique_at, reglement_at, communes ( charte_informatique, reglement_interieur, require_charte_informatique, require_reglement )')
      .eq('id', userId).single();
    if (error || !p) return;
    if (p.must_change_password) await askNewPassword(supabase, p.pc_login);
    if (!p.birth_date && p.role === 'usager') await askBirthDate(supabase);
    const c = p.communes || {};
    const docs = [];
    if (c.require_charte_informatique && c.charte_informatique && !p.charte_informatique_at) docs.push({ key: 'charte', title: 'Charte informatique', text: c.charte_informatique });
    if (c.require_reglement && c.reglement_interieur && !p.reglement_at) docs.push({ key: 'reglement', title: 'Règlement intérieur', text: c.reglement_interieur });
    if (docs.length) await askDocuments(supabase, docs);
  } catch (_) { /* jamais bloquant */ }
}
