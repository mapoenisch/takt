# Zählgesten mit Bild-KI erstellen

Ziel: 3 Handgesten im Stil der Fluent-Emojis, **nur in Gelb**. Die 6 Hauttöne erzeuge ich danach selbst.

## Was du hochlädst
1. `stilvorlage-fluent.png` (dieser Ordner): zeigt den Stil
2. das passende Foto deiner Hand als Vorlage für die Haltung

## Weg A: Recraft (empfohlen, liefert direkt SVG)
recraft.ai → **Vector illustration** → Stil **Icon** bzw. „Vector art“, Format quadratisch (1:1)
→ Stilvorlage über **Style → Create style** hochladen → Prompt einfügen → **Export als SVG**.

## Weg B: ChatGPT (liefert PNG)
Beide Bilder hochladen, Prompt einfügen. Danach **PNG mit transparentem Hintergrund** herunterladen
(falls nötig nachfragen: „Bitte mit transparentem Hintergrund, 1024×1024“).

---

## Prompt 1: Eins (Daumen hoch, Handrücken)
```
Emoji icon of a right hand seen from the BACK of the hand, making a fist with only the thumb
pointing straight up. The four curled fingers point to the left, so their knuckles form a
row of rounded bumps on the left side. Wrist at the bottom right.
Style exactly like the attached Microsoft Fluent emoji reference: soft 3D look, warm yellow
skin (#FFC83D) with smooth orange-to-light-yellow gradients, soft inner shadows, glossy
highlights, no outlines, no face, no sleeve. Centered, square 1:1, transparent background,
no text.
```

## Prompt 2: Zwei (Daumen + Zeigefinger, Handrücken)
```
Emoji icon of a right hand seen from the BACK of the hand, counting "two" the German way:
the index finger points horizontally to the left, the thumb points straight up, forming an
"L". Middle, ring and little finger are curled into the palm, their knuckles visible as
rounded bumps below the index finger. Wrist at the bottom right.
Style exactly like the attached Microsoft Fluent emoji reference: soft 3D look, warm yellow
skin (#FFC83D) with smooth orange-to-light-yellow gradients, soft inner shadows, glossy
highlights, no outlines, no face, no sleeve. Centered, square 1:1, transparent background,
no text.
```

## Prompt 3: Drei (Daumen, Zeige- + Mittelfinger, Handrücken)
```
Emoji icon of a right hand seen from the BACK of the hand, counting "three" the German way:
index finger and middle finger extended upward and slightly tilted to the upper left,
spread apart in a V; the thumb sticks out to the right; ring finger and little finger are
curled, their knuckles visible as rounded bumps on the lower left. Wrist at the bottom.
Style exactly like the attached Microsoft Fluent emoji reference: soft 3D look, warm yellow
skin (#FFC83D) with smooth orange-to-light-yellow gradients, soft inner shadows, glossy
highlights, no outlines, no face, no sleeve. Centered, square 1:1, transparent background,
no text.
```

## Wenn das Ergebnis nicht passt, nachschieben
- Falsche Fingerzahl: „Exactly one/two/three extended digits, all others curled.“
- Handfläche statt Handrücken: „Show the back of the hand with fingernails visible, not the palm.“
- Zu realistisch: „Simpler, rounder emoji shapes like the reference, less detail.“

## Danach
Speichere die Dateien als `zaehlen-eins`, `zaehlen-zwei`, `zaehlen-drei` (.svg oder .png)
in diesen Ordner `ki-vorlagen/` und sag Bescheid. Ich baue daraus die 6 Hauttöne und
ersetze die alten Zählgesten in der Bibliothek.
