// BliGO : bouton « Scanner à la douchette » à côté de chaque bouton caméra (03/12/2026).
// Une douchette USB se comporte comme un clavier : elle tape le code puis « Entrée »
// dans le champ qui a le focus. Le bouton ferme la caméra, met le curseur dans le
// bon champ et affiche « Scan en cours » tant que la douchette peut écrire.
// Si on clique ailleurs, l'indicateur passe en pause (un clic le relance).
(function () {
  // Bouton caméra → champ où la douchette doit écrire.
  const CIBLES = [
    { btn: 'counter-card-camera-btn', champ: '#counter-card-input', quoi: "la carte de l'usager" },
    { btn: 'counter-book-camera-btn', champ: '#counter-book-input', quoi: 'les livres' },
    { btn: 'loan-camera-btn', champ: '#loan-barcode-input', quoi: 'les livres rendus' },
    { btn: 'inv-camera-btn', champ: '#inv-barcode-input', quoi: 'les livres' },
    { btn: 'weed-camera-btn', champ: '#weed-barcode-input', quoi: 'les livres' },
    { btn: 'camera-toggle-btn', champ: '#scan-input', quoi: "l'ISBN" },
    { btn: 'donor-session-start-btn', champ: '#inscrit-scan-search', quoi: 'la carte', entree: v => window.startDonorSession?.(v) },
    { btn: 'pickup-camera-btn', champ: '#pickup-subscriber-input', quoi: "la carte de l'usager" },
    { btn: 'transfer-send-camera-btn', champ: '#transfer-send-barcode-input', quoi: 'le livre qui part' },
    { btn: 'transfer-receive-camera-btn', champ: '#transfer-receive-barcode-input', quoi: 'le livre qui arrive' },
    { btn: 'equip-camera-btn', champ: '.equip-code-input', quoi: 'les exemplaires' },
    { btn: 'checkin-camera-btn', champ: '#checkin-subscriber-input', quoi: 'les cartes' },
  ];

  const ICONE = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 7V5a2 2 0 0 1 2-2h2M17 3h2a2 2 0 0 1 2 2v2M21 17v2a2 2 0 0 1-2 2h-2M7 21H5a2 2 0 0 1-2-2v-2"/><path d="M7 8v8M10 8v8M13 8v8M17 8v8"/></svg>';

  const style = document.createElement('style');
  style.textContent = `
    .douchette-btn { width:100%; display:flex; align-items:center; justify-content:center; gap:8px; margin-bottom:8px;
      border:2px solid #083133; background:#fff; color:#083133; border-radius:8px; padding:10px 12px; font-size:14px; font-weight:700;
      cursor:pointer; touch-action:manipulation; transition:background .15s, border-color .15s, color .15s; }
    .douchette-btn:hover { background:#F3F7F7; }
    .douchette-btn.actif { border-color:#16A34A; background:#F0FDF4; color:#166534; cursor:default; }
    .douchette-btn.pause { border-color:#D97706; background:#FFFBEB; color:#92400E; }
    .douchette-btn.lu { border-color:#16A34A; background:#16A34A; color:#fff; }
    .douchette-point { width:10px; height:10px; border-radius:50%; background:#16A34A; flex-shrink:0; animation:douchette-pulse 1.1s ease-in-out infinite; }
    .douchette-btn.pause .douchette-point { background:#D97706; animation:none; }
    .douchette-btn.lu .douchette-point { background:#fff; animation:none; }
    .douchette-stop { margin-left:auto; font-size:12px; font-weight:600; text-decoration:underline; text-underline-offset:2px; opacity:.75; }
    .douchette-stop:hover { opacity:1; }
    .douchette-champ-actif { outline:3px solid #16A34A !important; outline-offset:1px; }
    @keyframes douchette-pulse { 0%,100% { opacity:1; transform:scale(1); } 50% { opacity:.35; transform:scale(.7); } }
  `;
  document.head.appendChild(style);

  let courant = null;   // { cible, bouton } du scan douchette en cours
  let etatLu = null;    // minuteur de l'affichage « Code lu »
  let pauseT = null;

  const champDe = (cible) => {
    const tous = [...document.querySelectorAll(cible.champ)].filter(el => el.offsetParent !== null);
    return tous.find(el => !el.value) || tous[0] || document.querySelector(cible.champ);
  };
  const estDansCible = (el, cible) => !!(el && el.matches && el.matches(cible.champ));

  function afficher(bouton, cible, etat, texte) {
    bouton.classList.remove('actif', 'pause', 'lu');
    if (etat === 'repos') {
      bouton.innerHTML = `${ICONE}<span>Scanner à la douchette</span>`;
      bouton.title = 'Branche la douchette en USB puis clique ici';
      return;
    }
    bouton.classList.add(etat);
    const msg = texte || (etat === 'actif'
      ? `Scan en cours : vise ${cible.quoi} avec la douchette`
      : 'Douchette en pause : clique ici pour reprendre');
    bouton.innerHTML = `<span class="douchette-point"></span><span style="text-align:left">${msg}</span>`
      + (etat === 'lu' ? '' : '<span class="douchette-stop" data-stop="1">Arrêter</span>');
  }

  function arreter() {
    if (!courant) return;
    const { bouton, cible } = courant;
    document.querySelectorAll('.douchette-champ-actif').forEach(el => el.classList.remove('douchette-champ-actif'));
    courant = null;
    clearTimeout(etatLu); clearTimeout(pauseT);
    if (document.body.contains(bouton)) afficher(bouton, cible, 'repos');
  }

  function demarrer(cible, bouton) {
    if (courant && courant.bouton !== bouton) arreter();
    try { window.stopCamera?.(); } catch {}
    try { window.unlockAudio?.(); } catch {}
    const champ = champDe(cible);
    if (!champ) {
      afficher(bouton, cible, 'pause', 'Champ de saisie introuvable sur cet écran');
      return;
    }
    courant = { cible, bouton };
    champ.focus();
    champ.select?.();
    marquerChamp();
    afficher(bouton, cible, 'actif');
  }

  function marquerChamp() {
    document.querySelectorAll('.douchette-champ-actif').forEach(el => el.classList.remove('douchette-champ-actif'));
    if (courant && estDansCible(document.activeElement, courant.cible)) document.activeElement.classList.add('douchette-champ-actif');
  }

  // Le focus quitte le champ : pause (après un court délai, le temps que le
  // logiciel déplace éventuellement le curseur vers le champ suivant).
  document.addEventListener('focusin', (e) => {
    if (!courant) return;
    clearTimeout(pauseT);
    if (estDansCible(e.target, courant.cible)) {
      marquerChamp();
      if (!courant.bouton.classList.contains('lu')) afficher(courant.bouton, courant.cible, 'actif');
    }
  });
  document.addEventListener('focusout', (e) => {
    if (!courant || !estDansCible(e.target, courant.cible)) return;
    clearTimeout(pauseT);
    pauseT = setTimeout(() => {
      if (!courant) return;
      const a = document.activeElement;
      // Le logiciel a rendu la main (focus perdu dans le vide) : on remet le curseur.
      if (!a || a === document.body) { const c = champDe(courant.cible); if (c && c.offsetParent !== null) { c.focus(); if (document.activeElement === c) return; } }
      if (estDansCible(a, courant.cible)) return;
      marquerChamp();
      if (!document.body.contains(courant.bouton)) { courant = null; return; }
      afficher(courant.bouton, courant.cible, 'pause');
    }, 350);
  });

  // Douchette réglée en clavier américain (QWERTY) sur un ordinateur en français
  // (AZERTY) : « 9782072700486 » arrive en « çè!é)é... », A/Q et Z/W inversés.
  // On remet le code d'aplomb avant que le logiciel le lise (03/12/2026).
  // Ne touche qu'à une saisie très rapide (douchette, pas un humain) qui contient
  // ces caractères impossibles dans un code-barres : un titre tapé à la main
  // comme « L'été » n'est jamais modifié.
  const QWERTY_VERS_AZERTY = {
    '&': '1', 'é': '2', '"': '3', "'": '4', '(': '5', '§': '6', 'è': '7', '!': '8', 'ç': '9', 'à': '0',
    '-': '6', '_': '8', ')': '-', 'a': 'q', 'q': 'a', 'z': 'w', 'w': 'z', 'A': 'Q', 'Q': 'A', 'Z': 'W', 'W': 'Z',
    ',': 'm', '?': 'M', 'm': ';', ':': '.', '=': '/',
  };
  const frappes = new WeakMap();
  document.addEventListener('input', (e) => {
    const el = e.target;
    if (!el || el.tagName !== 'INPUT' || !e.isTrusted) return;
    const t = el.value.length <= 1 ? [] : (frappes.get(el) || []);
    t.push(performance.now());
    frappes.set(el, t.slice(-40));
  }, true);
  document.addEventListener('keydown', (e) => {
    const el = e.target;
    if (!el || el.tagName !== 'INPUT' || e.key !== 'Enter') return;
    const t = frappes.get(el) || [];
    frappes.delete(el);
    const v = (el.value || '').trim();
    if (v.length < 4 || /\s/.test(v) || !/[&é"'(§è!çà]/.test(v) || t.length < 4) return;
    const ecarts = t.slice(1).map((x, i) => x - t[i]).sort((a, b) => a - b);
    if (ecarts[Math.floor(ecarts.length / 2)] > 35) return; // frappe humaine
    el.value = [...v].map(c => QWERTY_VERS_AZERTY[c] ?? c).join('');
    el.dispatchEvent(new Event('input', { bubbles: true }));
    if (!window.__douchetteQwertySignale) {
      window.__douchetteQwertySignale = true;
      console.info('BliGO : douchette en clavier QWERTY détectée, code corrigé automatiquement.');
    }
  }, true);

  // Code reçu (la douchette envoie « Entrée » à la fin) : confirmation visible.
  document.addEventListener('keydown', (e) => {
    if (!courant || e.key !== 'Enter' || !estDansCible(e.target, courant.cible)) return;
    const code = (e.target.value || '').trim();
    if (!code) return;
    const { bouton, cible } = courant;
    if (cible.entree) { e.preventDefault(); cible.entree(code); }
    afficher(bouton, cible, 'lu', `Code lu : ${code.replace(/[<>&"]/g, '')}`);
    clearTimeout(etatLu);
    etatLu = setTimeout(() => {
      if (!courant || courant.bouton !== bouton) return;
      const a = document.activeElement;
      if (!a || a === document.body) { const c = champDe(cible); c?.focus(); }
      afficher(bouton, cible, estDansCible(document.activeElement, cible) ? 'actif' : 'pause');
      marquerChamp();
    }, 1300);
  }, true);

  // La caméra s'ouvre : on arrête la douchette (un seul mode de scan à la fois).
  document.addEventListener('click', (e) => {
    const camera = e.target.closest?.('button');
    if (courant && camera && CIBLES.some(c => c.btn === camera.id)) arreter();
  }, true);

  function ajouterBoutons() {
    CIBLES.forEach((cible) => {
      const camera = document.getElementById(cible.btn);
      if (!camera || camera.dataset.douchette) return;
      camera.dataset.douchette = '1';
      const bouton = document.createElement('button');
      bouton.type = 'button';
      bouton.className = 'douchette-btn';
      afficher(bouton, cible, 'repos');
      bouton.addEventListener('mousedown', e => e.preventDefault()); // garde le focus dans le champ
      bouton.addEventListener('click', (e) => {
        e.preventDefault();
        if (e.target.closest('[data-stop]')) { arreter(); return; }
        demarrer(cible, bouton);
      });
      camera.insertAdjacentElement('afterend', bouton);
    });
  }

  let prevu = false;
  const planifier = () => { if (prevu) return; prevu = true; requestAnimationFrame(() => { prevu = false; ajouterBoutons(); }); };
  const lancer = () => { ajouterBoutons(); new MutationObserver(planifier).observe(document.body, { childList: true, subtree: true }); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', lancer); else lancer();

  window.arreterDouchette = arreter;
})();
