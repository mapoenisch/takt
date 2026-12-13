// Baut ../hand-emoji.js aus den Google-Noto-SVGs (quellen/noto/svg) und den eigenen Gesten.
// Aufruf: node quellen/build.mjs
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const TONES = ['default', 'light', 'medium-light', 'medium', 'medium-dark', 'dark'];

// [Gesten-Name (Unicode-Name) | eigene ID, deutscher Name, Standard-Emoji, Kategorie, Suchbegriffe]
const CATALOG = [
  ['index_pointing_up', 'Zeigefinger hoch', '☝️', 'Zeigen', 'eins hinweis achtung'],
  ['backhand_index_pointing_up', 'Zeigt nach oben', '👆', 'Zeigen', 'oben hoch'],
  ['backhand_index_pointing_down', 'Zeigt nach unten', '👇', 'Zeigen', 'unten runter'],
  ['backhand_index_pointing_left', 'Zeigt nach links', '👈', 'Zeigen', 'links'],
  ['backhand_index_pointing_right', 'Zeigt nach rechts', '👉', 'Zeigen', 'rechts'],
  ['index_pointing_at_the_viewer', 'Zeigt auf dich', '🫵', 'Zeigen', 'du dich gemeint'],
  ['middle_finger', 'Mittelfinger', '🖕', 'Zeigen', 'stinkefinger'],

  ['zaehlen-eins', 'Eins (Daumen)', '', 'Zählen', '1 eins daumen deutsch zählen handrücken', true],
  ['zaehlen-zwei', 'Zwei (Daumen + Zeigefinger)', '', 'Zählen', '2 zwei daumen zeigefinger deutsch zählen handrücken', true],
  ['zaehlen-drei', 'Drei (Daumen, Zeige- + Mittelfinger)', '', 'Zählen', '3 drei daumen deutsch zählen handrücken', true],
  ['victory_hand', 'Victory / Peace', '✌️', 'Zählen', 'zwei sieg frieden v'],

  ['raised_hand', 'Erhobene Hand', '✋', 'Offene Hand', 'stopp halt fünf'],
  ['raised_back_of_hand', 'Erhobener Handrücken', '🤚', 'Offene Hand', 'rücken'],
  ['hand_with_fingers_splayed', 'Gespreizte Hand', '🖐️', 'Offene Hand', 'fünf finger'],
  ['vulcan_salute', 'Vulkanier-Gruß', '🖖', 'Offene Hand', 'spock'],
  ['waving_hand', 'Winkende Hand', '👋', 'Offene Hand', 'hallo tschüss winken'],
  ['rightwards_hand', 'Hand nach rechts', '🫱', 'Offene Hand', 'rechts geben'],
  ['leftwards_hand', 'Hand nach links', '🫲', 'Offene Hand', 'links geben'],
  ['palm_down_hand', 'Handfläche nach unten', '🫳', 'Offene Hand', 'fallen lassen'],
  ['palm_up_hand', 'Handfläche nach oben', '🫴', 'Offene Hand', 'anbieten nehmen'],
  ['leftwards_pushing_hand', 'Hand drückt nach links', '🫷', 'Offene Hand', 'stopp schieben high five'],
  ['rightwards_pushing_hand', 'Hand drückt nach rechts', '🫸', 'Offene Hand', 'stopp schieben high five'],

  ['ok_hand', 'OK', '👌', 'Zeichen', 'okay perfekt'],
  ['pinching_hand', 'Ein kleines bisschen', '🤏', 'Zeichen', 'wenig klein'],
  ['pinched_fingers', 'Zusammengelegte Finger', '🤌', 'Zeichen', 'italienisch was'],
  ['crossed_fingers', 'Daumen drücken', '🤞', 'Zeichen', 'glück gekreuzt hoffen'],
  ['love-you_gesture', 'Ich liebe dich', '🤟', 'Zeichen', 'ily liebe'],
  ['sign_of_the_horns', 'Pommesgabel / Rock', '🤘', 'Zeichen', 'metal rock'],
  ['call_me_hand', 'Ruf mich an / Shaka', '🤙', 'Zeichen', 'telefon hang loose'],
  ['hand_with_index_finger_and_thumb_crossed', 'Fingerherz', '🫰', 'Zeichen', 'herz liebe geld'],
  ['writing_hand', 'Schreibende Hand', '✍️', 'Zeichen', 'schreiben notiz'],
  ['flexed_biceps', 'Bizeps', '💪', 'Zeichen', 'stark kraft'],

  ['thumbs_up', 'Daumen hoch', '👍', 'Faust & Daumen', 'gut like ja'],
  ['thumbs_down', 'Daumen runter', '👎', 'Faust & Daumen', 'schlecht nein'],
  ['raised_fist', 'Erhobene Faust', '✊', 'Faust & Daumen', 'faust'],
  ['oncoming_fist', 'Faustschlag', '👊', 'Faust & Daumen', 'fist bump'],
  ['left-facing_fist', 'Faust nach links', '🤛', 'Faust & Daumen', 'fist bump'],
  ['right-facing_fist', 'Faust nach rechts', '🤜', 'Faust & Daumen', 'fist bump'],

  ['raising_hands', 'Hände hoch / Hurra', '🙌', 'Zwei Hände', 'feiern jubel'],
  ['open_hands', 'Offene Hände', '👐', 'Zwei Hände', 'umarmung'],
  ['clapping_hands', 'Klatschen', '👏', 'Zwei Hände', 'applaus'],
  ['folded_hands', 'Gefaltete Hände / Danke', '🙏', 'Zwei Hände', 'danke bitte'],
  ['palms_up_together', 'Handflächen nach oben', '🤲', 'Zwei Hände', 'bitten beten'],
  ['heart_hands', 'Herzhände', '🫶', 'Zwei Hände', 'herz liebe'],
  ['handshake', 'Handschlag', '🤝', 'Zwei Hände', 'deal vereinbarung'],
];

// Gesten-ID -> Unicode-Codepoint (Dateiname in quellen/noto/svg: emoji_u<cp>[_<hautton>].svg)
const CP = {
  index_pointing_up: '261d', backhand_index_pointing_up: '1f446', backhand_index_pointing_down: '1f447',
  backhand_index_pointing_left: '1f448', backhand_index_pointing_right: '1f449', index_pointing_at_the_viewer: '1faf5',
  middle_finger: '1f595', victory_hand: '270c', raised_hand: '270b', raised_back_of_hand: '1f91a',
  hand_with_fingers_splayed: '1f590', vulcan_salute: '1f596', waving_hand: '1f44b', rightwards_hand: '1faf1',
  leftwards_hand: '1faf2', palm_down_hand: '1faf3', palm_up_hand: '1faf4', leftwards_pushing_hand: '1faf7',
  rightwards_pushing_hand: '1faf8', ok_hand: '1f44c', pinching_hand: '1f90f', pinched_fingers: '1f90c',
  crossed_fingers: '1f91e', 'love-you_gesture': '1f91f', sign_of_the_horns: '1f918', call_me_hand: '1f919',
  hand_with_index_finger_and_thumb_crossed: '1faf0', writing_hand: '270d', flexed_biceps: '1f4aa',
  thumbs_up: '1f44d', thumbs_down: '1f44e', raised_fist: '270a', oncoming_fist: '1f44a',
  'left-facing_fist': '1f91b', 'right-facing_fist': '1f91c', raising_hands: '1f64c', open_hands: '1f450',
  clapping_hands: '1f44f', folded_hands: '1f64f', palms_up_together: '1f932', heart_hands: '1faf6', handshake: '1f91d',
};
const MOD = { default: '', light: '_1f3fb', 'medium-light': '_1f3fc', medium: '_1f3fd', 'medium-dark': '_1f3fe', dark: '_1f3ff' };
// Noto-Hautfarben je Ton: [Kontur, Schatten, Grundfarbe, Licht/Nagel] (Dunkel hat bei Noto keine eigene Konturfarbe)
const SKIN = {
  default:        ['#B55E19', '#FAA700', '#FFCA28', '#FFE7A6'],
  light:          ['#B26830', '#EFB682', '#F9DDBD', '#FFF1E0'],
  'medium-light': ['#8D542E', '#D19661', '#E0BB95', '#F3D9BC'],
  medium:         ['#62392B', '#9A6648', '#BA8D68', '#D2AC8A'],
  'medium-dark':  ['#422319', '#824624', '#A56C43', '#BF8A62'],
  dark:           ['#3A231B', '#58382B', '#70534A', '#8C7168'],
};
const noto = (cp, t) => join(here, 'noto', 'svg', `emoji_u${cp}${MOD[t]}.svg`);

const round = (s) => s.replace(/-?\d+\.\d{4,}/g, (n) => {
  const v = parseFloat(n);
  return Math.abs(v) < 0.05 ? n : String(+v.toFixed(3));
});
const clean = (s) => {
  if (/<script|\son\w+=|javascript:|<foreignObject|<image/i.test(s)) throw new Error('Unsicherer SVG-Inhalt');
  let sanitized = s;
  let previous;
  do {
    previous = sanitized;
    sanitized = sanitized.replace(/<\?xml[^>]*>/, '').replace(/<!--[\s\S]*?-->/g, '');
  } while (sanitized !== previous);
  return round(sanitized.replace(/>\s+</g, '><').replace(/\s+/g, ' ').trim());
};

const gestures = [], svg = {};
for (const [file, name, emoji, cat, tags, custom] of CATALOG) {
  const id = file.replace(/_/g, '-');
  let tones = true;
  if (custom && existsSync(join(here, 'eigene', `${file}.svg`))) {
    // Vektor in Noto-Farben (aus quellen/eigene/vektorisieren.py): Hauttöne per Farbtausch wie bei Noto
    const base = clean(readFileSync(join(here, 'eigene', `${file}.svg`), 'utf8'));
    for (const t of TONES) svg[`${id}|${t}`] = base.replace(/#[0-9A-F]{6}/gi, (c) => SKIN[t][SKIN.default.indexOf(c.toUpperCase())] || c);
  } else if (custom) {
    // KI-Bild als PNG (gelb); Hauttöne entstehen zur Laufzeit per Farbfilter
    const b64 = readFileSync(join(here, 'eigene', `${file}.png`)).toString('base64');
    svg[`${id}|default`] = `<svg viewBox="0 0 128 128" xmlns="http://www.w3.org/2000/svg"><image href="data:image/png;base64,${b64}" x="0" y="0" width="128" height="128"/></svg>`;
  } else {
    const cp = CP[file];
    if (!cp) throw new Error(`Kein Codepoint für ${file}`);
    if (!existsSync(noto(cp, 'light'))) {
      tones = false;
      svg[`${id}|none`] = clean(readFileSync(noto(cp, 'default'), 'utf8'));
    } else {
      for (const t of TONES) svg[`${id}|${t}`] = clean(readFileSync(noto(cp, t), 'utf8'));
    }
  }
  gestures.push({ id, name, emoji, cat, tags, tones, own: !!custom });
}

const runtime = readFileSync(join(here, 'runtime.js'), 'utf8');
const header = `/*! Hand-Emoji-Bibliothek – erzeugt von quellen/build.mjs, nicht von Hand bearbeiten.
 * Standard-Gesten: Google Noto Emoji (Apache-2.0 / SIL OFL 1.1, © Google LLC), siehe quellen/noto/LIZENZ-Noto-Emoji.txt
 * Zählgesten „Eins/Zwei/Drei“: mit Gemini (KI) erzeugt, in Noto-Farben vektorisiert (quellen/eigene/vektorisieren.py).
 * Einbinden: <script src="hand-emoji.js"></script>  Nutzen: <hand-emoji name="thumbs-up" tone="medium"></hand-emoji> */\n`;
const out = header + runtime.replace('/*DATA*/', JSON.stringify({ gestures, svg }));
writeFileSync(join(here, '..', 'hand-emoji.js'), out);
console.log(`${gestures.length} Gesten, ${Object.keys(svg).length} SVGs, ${(out.length / 1024 / 1024).toFixed(2)} MB`);
