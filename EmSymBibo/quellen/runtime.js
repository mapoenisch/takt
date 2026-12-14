/* Laufzeit der Hand-Emoji-Bibliothek. Wird von build.mjs mit den SVG-Daten zu hand-emoji.js gebündelt.
 * DATA = { gestures: [...], svg: { "<id>|<tone>": "<svg…>" } } */
(function (global, DATA) {
  'use strict';

  const TONES = {
    default:        { name: 'Standard (Gelb)', swatch: '#FFCA28', mod: '' },
    light:          { name: 'Hell',            swatch: '#F9DDBD', mod: '\u{1F3FB}' },
    'medium-light': { name: 'Mittelhell',      swatch: '#E0BB95', mod: '\u{1F3FC}' },
    medium:         { name: 'Mittel',          swatch: '#BA8D68', mod: '\u{1F3FD}' },
    'medium-dark':  { name: 'Mitteldunkel',    swatch: '#A56C43', mod: '\u{1F3FE}' },
    dark:           { name: 'Dunkel',          swatch: '#70534A', mod: '\u{1F3FF}' },
  };
  const BY_ID = Object.fromEntries(DATA.gestures.map((g) => [g.id, g]));

  /* ---- Farbhilfen für eigene Hauttöne ---- */
  const hex2hsl = (h) => {
    const n = parseInt(h.slice(1), 16), r = (n >> 16 & 255) / 255, g = (n >> 8 & 255) / 255, b = (n & 255) / 255;
    const mx = Math.max(r, g, b), mn = Math.min(r, g, b), l = (mx + mn) / 2, d = mx - mn;
    let hh = 0, s = 0;
    if (d) {
      s = d / (1 - Math.abs(2 * l - 1));
      hh = mx === r ? ((g - b) / d) % 6 : mx === g ? (b - r) / d + 2 : (r - g) / d + 4;
      hh *= 60; if (hh < 0) hh += 360;
    }
    return [hh, s, l];
  };
  const hsl2hex = (h, s, l) => {
    h = ((h % 360) + 360) % 360; s = Math.min(1, Math.max(0, s)); l = Math.min(1, Math.max(0, l));
    const c = (1 - Math.abs(2 * l - 1)) * s, x = c * (1 - Math.abs((h / 60) % 2 - 1)), m = l - c / 2;
    const [r, g, b] = h < 60 ? [c, x, 0] : h < 120 ? [x, c, 0] : h < 180 ? [0, c, x] : h < 240 ? [0, x, c] : h < 300 ? [x, 0, c] : [c, 0, x];
    return '#' + [r, g, b].map((v) => Math.round((v + m) * 255).toString(16).padStart(2, '0')).join('');
  };
  // Färbt die Haut-Farben eines Emojis (Ausgangston „mittel“) auf eine Wunschfarbe um.
  // Nicht-Hautfarben (z. B. blaue Winke-Linien) bleiben unverändert.
  function recolor(svgText, target) {
    const [th, ts, tl] = hex2hsl(target);
    const [bh, bs, bl] = hex2hsl(TONES.medium.swatch);
    return svgText.replace(/#[0-9a-fA-F]{6}\b/g, (c) => {
      const [h, s, l] = hex2hsl(c);
      const skinLike = (h <= 60 || h >= 290) && s < 0.75;
      if (!skinLike) return c;
      const dh = ((h - bh + 540) % 360) - 180;
      return hsl2hex(th + dh * 0.6, s * (ts / Math.max(bs, 0.05)), l + (tl - bl));
    });
  }

  /* ---- Hautton-Filter für die KI-Zählgesten (Bild statt Vektor) ---- */
  const PALETTE = {
    // Noto-Hautfarben: [Kontur, Schatten, Grundfarbe, Licht]
    light:          ['#B26830', '#EFB682', '#F9DDBD', '#FFF1E0'],
    'medium-light': ['#8D542E', '#D19661', '#E0BB95', '#F3D9BC'],
    medium:         ['#62392B', '#9A6648', '#BA8D68', '#D2AC8A'],
    'medium-dark':  ['#422319', '#824624', '#A56C43', '#BF8A62'],
    dark:           ['#2B1A14', '#58382B', '#70534A', '#8C7168'],
  };
  const paletteFrom = (hex) => {
    const [h, s, l] = hex2hsl(hex);
    return [hsl2hex(h, s, l * 0.5), hsl2hex(h, s, l * 0.78), hex, hsl2hex(h, s * 0.9, Math.min(0.95, l + (1 - l) * 0.35))];
  };
  // Helligkeit des gelben Originals -> Farbverlauf des Zieltons (Gradient-Map)
  function toneFilter(id, pal) {
    const anchors = [[0, null], [0.46, pal[0]], [0.62, pal[1]], [0.77, pal[2]], [0.89, pal[3]], [1, null]];
    const rgb = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255);
    anchors[0][1] = rgb(pal[0]).map((v) => v * 0.45);
    anchors[5][1] = rgb(pal[3]).map((v) => Math.min(1, v + (1 - v) * 0.5));
    for (let i = 1; i < 5; i++) anchors[i][1] = rgb(anchors[i][1]);
    const tables = [[], [], []];
    for (let k = 0; k <= 32; k++) {
      const x = k / 32;
      let j = 0; while (j < anchors.length - 2 && x > anchors[j + 1][0]) j++;
      const [x0, c0] = anchors[j], [x1, c1] = anchors[j + 1], f = (x - x0) / (x1 - x0);
      for (let ch = 0; ch < 3; ch++) tables[ch].push((c0[ch] + (c1[ch] - c0[ch]) * f).toFixed(3));
    }
    const L = '.2126 .7152 .0722 0 0 ';
    return `<filter id="${id}" color-interpolation-filters="sRGB"><feColorMatrix type="matrix" values="${L}${L}${L}0 0 0 1 0"/>` +
      `<feComponentTransfer>${['R', 'G', 'B'].map((c, i) => `<feFunc${c} type="table" tableValues="${tables[i].join(' ')}"/>`).join('')}</feComponentTransfer></filter>`;
  }

  let counter = 0;
  function svg(name, opts = {}) {
    const g = BY_ID[name];
    if (!g) return '';
    const custom = opts.skin && /^#[0-9a-f]{6}$/i.test(opts.skin) ? opts.skin : null;
    const tone = g.tones ? (custom ? 'medium' : TONES[opts.tone] ? opts.tone : 'default') : null;
    let s;
    if (g.own && !DATA.svg[g.id + "|light"]) {  // nur PNG-Gesten brauchen den Farbfilter
      s = DATA.svg[g.id + '|default'];
      const pal = custom ? paletteFrom(custom) : PALETTE[tone];
      if (pal) s = s.replace('<image ', `<defs>${toneFilter('tone', pal)}</defs><image filter="url(#tone)" `);
    } else {
      s = DATA.svg[g.id + '|' + (tone || 'none')];
      if (custom && g.tones) s = recolor(s, custom);
    }
    // IDs eindeutig machen, damit mehrere Emojis auf einer Seite sich nicht stören
    const p = 'h' + (++counter).toString(36) + '_';
    s = s.replace(/\bid="([^"]+)"/g, `id="${p}$1"`).replace(/url\(#([^)]+)\)/g, `url(#${p}$1)`)
         .replace(/(xlink:)?href="#([^"]+)"/g, (m, x, id) => `${x || ''}href="#${p}${id}"`);
    const vb = /viewBox="0 0 (\d+(?:\.\d+)?) /.exec(s);
    const w = vb ? vb[1] : 32;
    s = s.replace(/<svg([^>]*?)\s(width|height)="[^"]*"/g, '<svg$1').replace(/<svg([^>]*?)\s(width|height)="[^"]*"/g, '<svg$1');
    const size = opts.size ? ` width="${opts.size}" height="${opts.size}"` : '';
    s = s.replace('<svg', opts.decorative
      ? `<svg aria-hidden="true" focusable="false"${size}`
      : `<svg role="img" aria-label="${g.name}"${size}`);
    if (opts.flip) s = s.replace(/(<svg[^>]*>)([\s\S]*)<\/svg>\s*$/, `$1<g transform="translate(${w} 0) scale(-1 1)">$2</g></svg>`);
    return s;
  }

  global.HandEmoji = { svg, gestures: DATA.gestures, tones: TONES, recolor };

  /* ---- Web Component <hand-emoji name="…" tone="…" skin="#…" flip size="…"> ---- */
  if (typeof customElements !== 'undefined' && !customElements.get('hand-emoji')) {
    const st = document.createElement('style');
    st.textContent = 'hand-emoji{display:inline-block;width:1.2em;height:1.2em;vertical-align:-0.25em;line-height:1}hand-emoji>svg{display:block;width:100%;height:100%}';
    document.head.appendChild(st);
    customElements.define('hand-emoji', class extends HTMLElement {
      static get observedAttributes() { return ['name', 'tone', 'skin', 'flip', 'size']; }
      connectedCallback() { this.render(); }
      attributeChangedCallback() { if (this.isConnected) this.render(); }
      render() {
        const size = this.getAttribute('size');
        if (size) { this.style.width = size; this.style.height = size; }
        this.innerHTML = svg(this.getAttribute('name'), {
          tone: this.getAttribute('tone') || undefined,
          skin: this.getAttribute('skin') || undefined,
          flip: this.hasAttribute('flip'),
        });
      }
    });
  }
})(typeof window !== 'undefined' ? window : globalThis, /*DATA*/);
