# Zählgesten mit Gemini (Nano Banana) im Noto-Stil erstellen

Ziel: 3 Handgesten im Stil der Google-Noto-Emojis, **nur in Gelb**, auf **reinweißem Hintergrund**.
Hauttöne und Freistellen erledigt danach die Bibliothek bzw. Claude.

## Ablauf
1. Neuen Gemini-Chat öffnen, Bildmodell (Nano Banana) wählen.
2. Hochladen: `stilvorlage-noto.png` (dieser Ordner) + dein Foto der jeweiligen Geste.
3. Zuerst den **Stil-Block** und dann den **Gesten-Block** zusammen als einen Prompt einfügen.
4. Für die nächste Geste im **selben Chat** nur noch den nächsten Gesten-Block schicken,
   mit dem Zusatz: „Same style as before.“ So bleiben die drei Bilder einheitlich.
5. Bilder speichern als `zaehlen-eins.png`, `zaehlen-zwei.png`, `zaehlen-drei.png` hier in `ki-vorlagen/`.

---

## Stil-Block (immer zuerst)
```
Create a single emoji of a hand that matches the attached Google Noto emoji reference sheet
exactly in style. Use the first image only for style, and use my photo only for the hand pose.

Style rules (copy them strictly):
- flat 2D vector cartoon, no 3D, no gradients, no glossy highlights, no texture
- one flat warm yellow fill (#FFCA28) for the skin
- simple flat orange shadow shapes (#FAA700) along the lower and inner edges
- a bold, even, dark orange-brown outline (#B55E19) around the whole hand
- thin brown lines of the same color for finger gaps, curled finger tips and knuckles
- rounded, slightly chubby finger shapes, the same proportions as in the reference
- no face, no sleeve, no wrist cuff, no shadow on the ground, no text, no border
- centered, filling about 80 % of a square 1:1 canvas, pure white background (#FFFFFF)
```

## Geste 1: Eins (nur Daumen)
```
Pose: a right hand seen from the BACK of the hand. The hand is a fist and only the thumb
points straight up. The four curled fingers point to the left, their knuckles form a row of
rounded bumps on the left side. Wrist at the bottom right, cut off with a straight edge like
in the reference. Exactly ONE extended digit: the thumb.
```

## Geste 2: Zwei (Daumen + Zeigefinger)
```
Pose: a right hand seen from the BACK of the hand, counting "two" the German way. The index
finger points horizontally to the left, the thumb points straight up, together forming an
"L". Middle, ring and little finger are curled, their knuckles visible as rounded bumps
below the index finger. Wrist at the bottom right, cut off with a straight edge.
Exactly TWO extended digits: thumb and index finger.
```

## Geste 3: Drei (Daumen, Zeige- + Mittelfinger)
```
Pose: a right hand seen from the BACK of the hand, counting "three" the German way. Index
and middle finger point upward, slightly tilted to the upper left and spread into a V. The
thumb sticks out to the right. Ring finger and little finger are curled, their knuckles
visible as rounded bumps on the lower left. Wrist at the bottom, cut off with a straight edge.
Exactly THREE extended digits: thumb, index finger and middle finger.
```

---

## Wenn das Ergebnis nicht passt: nachschieben
- Zu 3D oder glänzend: „Make it completely flat like the reference: one flat yellow, flat orange shadows, bold brown outline, no gradients.“
- Kontur fehlt oder ist zu dünn: „Add the bold dark orange-brown outline (#B55E19) around the whole hand, as thick as in the reference.“
- Falsche Fingerzahl: „Exactly two extended digits (thumb and index finger), all other fingers curled.“
- Handfläche statt Handrücken: „Show the back of the hand with fingernails visible, not the palm.“
- Hintergrund nicht weiß: „Pure white background, nothing else.“
