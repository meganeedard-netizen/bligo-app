// BliGO - thème personnalisé par médiathèque (22-23/09/2026)
//
// Chaque page usager utilise déjà les couleurs Tailwind "brand"/"mango"/
// "hibiscus" pour ses boutons et encadrés colorés (voir tailwind.config de
// chaque page, qui les résout depuis des variables CSS --color-*). Changer
// ces variables suffit donc à re-teinter toute la page sans toucher un seul
// nom de classe existant.
//
// Important (corrigé le 23/09/2026, retour de Mégane) : le texte ("ink")
// reste TOUJOURS fixe, jamais teinté - seuls les fonds/bordures/dégradés
// (mango, hibiscus, et le nouveau "brand" qui remplace bg-ink/border-ink)
// changent. Mélanger texte et fond donnait un rendu illisible/moche dès
// qu'une médiathèque choisissait une couleur vive.
//
// "mango" et "hibiscus" pointent vers LE MÊME dégradé généré à partir d'une
// seule couleur choisie par la médiathèque (ex. un dégradé de jaune) - sur
// demande explicite de Mégane, plus simple qu'un vrai dégradé à deux teintes
// pour une couleur quelconque.

function hexToHsl(hex) {
  const r = parseInt(hex.slice(1, 3), 16) / 255;
  const g = parseInt(hex.slice(3, 5), 16) / 255;
  const b = parseInt(hex.slice(5, 7), 16) / 255;
  const max = Math.max(r, g, b), min = Math.min(r, g, b);
  let h = 0, s = 0;
  const l = (max + min) / 2;
  if (max !== min) {
    const d = max - min;
    s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
    switch (max) {
      case r: h = (g - b) / d + (g < b ? 6 : 0); break;
      case g: h = (b - r) / d + 2; break;
      default: h = (r - g) / d + 4;
    }
    h /= 6;
  }
  return [h * 360, s * 100, l * 100];
}

function hslToHex(h, s, l) {
  s /= 100; l /= 100;
  const c = (1 - Math.abs(2 * l - 1)) * s;
  const x = c * (1 - Math.abs((h / 60) % 2 - 1));
  const m = l - c / 2;
  const [r, g, b] = h < 60 ? [c, x, 0] : h < 120 ? [x, c, 0] : h < 180 ? [0, c, x] : h < 240 ? [0, x, c] : h < 300 ? [x, 0, c] : [c, 0, x];
  const toHex = v => Math.round((v + m) * 255).toString(16).padStart(2, '0');
  return `#${toHex(r)}${toHex(g)}${toHex(b)}`;
}

// Calqué sur l'allure de la palette mango/hibiscus d'origine (50 très clair,
// 900 très sombre) pour que le rendu reste cohérent quelle que soit la
// couleur choisie.
const RAMP_LIGHTNESS = { 50: 95, 100: 89, 200: 78, 300: 66, 400: 56, 500: 49, 600: 40, 700: 32, 800: 25, 900: 19 };
const RAMP_STEPS = Object.keys(RAMP_LIGHTNESS);

export function generateRamp(baseHex) {
  const [h, s] = hexToHsl(baseHex);
  const sat = Math.max(s, 55); // évite une palette trop grisée si la couleur choisie est pâle
  // Le jaune (et le jaune-orange/jaune-vert voisins) paraît toujours plus
  // clair qu'une autre teinte à la même luminosité HSL - l'œil humain le
  // perçoit comme plus lumineux. Sans correction, un petit texte en
  // mango-600/700/800 (badges, liens) resterait peu lisible sur fond blanc
  // pour une médiathèque ayant choisi une couleur de cette famille
  // (23/09/2026, demande explicite de Mégane après un premier essai).
  const isYellowish = h >= 40 && h <= 100;
  const ramp = {};
  for (const step of RAMP_STEPS) {
    let lightness = RAMP_LIGHTNESS[step];
    if (isYellowish && Number(step) >= 500) lightness = Math.max(12, lightness - 14);
    ramp[step] = hslToHex(h, sat, lightness);
  }
  return ramp;
}

// ---------- Contraste RGAA (critère 3.2, 03/12/2026) ----------
// Quelle que soit la couleur choisie par la médiathèque, les teintes qui
// servent de texte sur fond clair (mango/hibiscus 600 à 900) et la couleur
// principale (fond des boutons et du menu, texte blanc dessus) sont
// assombries juste ce qu'il faut pour atteindre le contraste exigé. La teinte
// reste la même : seul le texte trop pâle change.
function luminance(hex) {
  const c = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map(v => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}
export function contrastRatio(a, b) {
  const x = luminance(a), y = luminance(b);
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}
export function ensureContrast(hex, target, bg = '#FFFFFF') {
  if (!/^#[0-9a-f]{6}$/i.test(hex || '')) return hex;
  let [h, s, l] = hexToHsl(hex);
  let out = hex;
  while (contrastRatio(out, bg) < target && l > 2) { l -= 1; out = hslToHex(h, s, l); }
  return out;
}
// 4,8 : passe aussi sur les fonds teintés très clairs (mango-50).
const TEXT_STEPS_MIN = { 600: 4.8, 700: 4.8, 800: 4.8, 900: 4.8 };
const INK_DARK = '#10302A';

const CACHE_KEY = 'bligo_theme';

// Toujours retirer explicitement la variable quand la valeur est vide (pas
// juste "ne rien faire") - sinon un ancien thème reste affiché après un
// retour aux couleurs par défaut (bouton Réinitialiser).
function setVars(brandHex, accentHex) {
  const root = document.documentElement.style;
  // Fond du menu et des boutons, texte blanc (parfois blanc légèrement
  // transparent, ou bouton du menu éclairci d'un voile blanc) : 7:1 pour
  // garder de la marge. Vérifié sur les 12 couleurs de la palette le 03/12/2026.
  if (brandHex) brandHex = ensureContrast(brandHex, 7);
  if (brandHex) root.setProperty('--color-brand', brandHex);
  else root.removeProperty('--color-brand');
  // Même couleur en « r g b » : permet les versions transparentes de Tailwind
  // (bg-brand/50, to-brand/85...), qui ne marchent pas avec un code hexadécimal
  // dans une variable (12/10/2026).
  const rgb = /^#?([0-9a-f]{6})$/i.exec(brandHex || '');
  if (rgb) {
    const n = parseInt(rgb[1], 16);
    root.setProperty('--color-brand-rgb', `${(n >> 16) & 255} ${(n >> 8) & 255} ${n & 255}`);
  } else root.removeProperty('--color-brand-rgb');

  if (accentHex) {
    const ramp = generateRamp(accentHex);
    for (const step of RAMP_STEPS) {
      const v = TEXT_STEPS_MIN[step] ? ensureContrast(ramp[step], TEXT_STEPS_MIN[step]) : ramp[step];
      root.setProperty(`--color-mango-${step}`, v);
      root.setProperty(`--color-hibiscus-${step}`, v);
    }
    // Texte posé sur un bouton de la couleur vive (bg-mango-400/500) : blanc
    // s'il est assez lisible, sinon vert très foncé.
    const fond = ramp[500];
    root.setProperty('--bligo-sur-accent', contrastRatio('#FFFFFF', fond) >= 4.5 ? '#FFFFFF' : INK_DARK);
  } else {
    for (const step of RAMP_STEPS) {
      root.removeProperty(`--color-mango-${step}`);
      root.removeProperty(`--color-hibiscus-${step}`);
    }
    root.removeProperty('--bligo-sur-accent');
  }
}

// À appeler tout de suite au chargement de chaque page, avant même de savoir
// à quelle médiathèque appartient l'usager - évite un flash des couleurs par
// défaut le temps de recharger sa commune depuis Supabase. Jamais la seule
// source de vérité, juste un raccourci depuis la dernière fois.
export function applyCachedTheme() {
  try {
    const cached = JSON.parse(localStorage.getItem(CACHE_KEY) || 'null');
    if (cached) setVars(cached.brand, cached.accent);
  } catch {}
}

// À appeler après avoir chargé la commune (theme_ink_hex, theme_accent_hex)
// - applique le vrai thème et le met en cache pour que les prochaines pages
// (qui ne rechargent pas toutes la commune) l'aient déjà.
export function applyCommuneTheme(commune) {
  const brand = commune?.theme_ink_hex || null;
  const accent = commune?.theme_accent_hex || null;
  setVars(brand, accent);
  try { localStorage.setItem(CACHE_KEY, JSON.stringify({ brand, accent })); } catch {}
}
