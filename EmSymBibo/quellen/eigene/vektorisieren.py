"""Wandelt die Gemini-Bilder (weißer Hintergrund) in flache SVGs mit exakten Noto-Farben um.
Aufruf (mit Pillow, numpy, vtracer):  python vektorisieren.py <eins.jpg> <zwei.jpg> <drei.jpg>
Ergebnis: zaehlen-eins.svg, zaehlen-zwei.svg, zaehlen-drei.svg in diesem Ordner (Ton „default“, Gelb)."""
import sys, os, re, numpy as np, vtracer
from PIL import Image, ImageFilter, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
# Rollen: 0 Hintergrund, 1 Kontur, 2 Schatten, 3 Grundfarbe, 4 Nagel/Licht
REF = np.array([[255, 255, 255], [190, 100, 30], [250, 167, 0], [255, 200, 38], [253, 236, 189]], float)
OUT = ['#FFFFFF', '#B55E19', '#FAA700', '#FFCA28', '#FFE7A6']
KEY = (255, 0, 255)                         # Schlüsselfarbe für Hintergrund
OUTLINE_GROW = 9                            # Konturverstärkung in px (bei 1000 px Arbeitsgröße)
SIZE, PAD = 1024, 1024 * 4 // 128          # Hand füllt wie bei Noto ~120/128 der Fläche

def convert(src, name):
    im = Image.open(src).convert('RGB').resize((1000, 1000), Image.LANCZOS)
    a = np.asarray(im, float)
    lab = np.argmin(((a[:, :, None, :] - REF[None, None]) ** 2).sum(-1), -1).astype(np.uint8)
    lab_im = Image.fromarray(lab * 50).filter(ImageFilter.ModeFilter(5))
    lab = (np.asarray(lab_im) // 50).astype(np.uint8)
    # Hintergrund = weiße Fläche, die mit dem Rand verbunden ist
    m = Image.fromarray(np.where(lab == 0, 255, 0).astype(np.uint8)).copy()  # copy: sonst wirkt floodfill nicht
    for p in [(0, 0), (999, 0), (0, 999), (999, 999)]:
        if m.getpixel(p) == 255: ImageDraw.floodfill(m, p, 128)
    bg = np.asarray(m) == 128
    lab[(lab == 0) & ~bg] = 3                 # Weiß innen -> Grundfarbe
    # Noto-Konturen sind relativ dicker: Kontur nach innen verbreitern
    ol = Image.fromarray(np.where(lab == 1, 255, 0).astype(np.uint8)).filter(ImageFilter.MaxFilter(OUTLINE_GROW))
    lab[(np.asarray(ol) > 0) & ~bg] = 1
    rows, cols = (~bg).sum(1) > 4, (~bg).sum(0) > 4
    ys, xs = np.where(rows)[0], np.where(cols)[0]
    crop = lab[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    cbg = bg[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    s = (SIZE - 2 * PAD) / max(crop.shape)
    w, h = round(crop.shape[1] * s), round(crop.shape[0] * s)
    lab = np.full((SIZE, SIZE), 0, np.uint8)
    small = np.asarray(Image.fromarray(np.where(cbg, 0, crop).astype(np.uint8)).resize((w, h), Image.NEAREST))
    x0, y0 = (SIZE - w) // 2, (SIZE - h) // 2
    lab[y0:y0 + h, x0:x0 + w] = small
    # Ebenen von unten nach oben: Silhouette (Grundfarbe), Schatten, Licht/Nagel, Kontur
    cfg = vtracer.Config.bw()
    cfg.filter_speckle, cfg.corner_threshold, cfg.path_precision = 10, 60, 1
    parts = []
    for role, mask in [(3, lab > 0), (2, lab == 2), (4, lab == 4), (1, lab == 1)]:
        if mask.sum() < 50: continue
        img = np.where(mask, 0, 255).astype(np.uint8)
        rgba = np.repeat(img[:, :, None], 4, 2); rgba[:, :, 3] = 255
        out = cfg.convert_pixels(rgba.tobytes(), SIZE, SIZE)
        for m in re.finditer(r'<path[^>]*/>', out):
            parts.append(re.sub(r'fill="#[0-9A-Fa-f]{6}"', f'fill="{OUT[role]}"', m.group(0)))
    svg = f'<svg viewBox="0 0 {SIZE} {SIZE}" xmlns="http://www.w3.org/2000/svg">' + ''.join(parts) + '</svg>'
    open(os.path.join(HERE, f'{name}.svg'), 'w').write(svg)
    print(name, len(svg) // 1024, 'KB', svg.count('<path'), 'Pfade')

for src, name in zip(sys.argv[1:4], ['zaehlen-eins', 'zaehlen-zwei', 'zaehlen-drei']):
    convert(src, name)
