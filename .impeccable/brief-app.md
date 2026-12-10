## Scope

Whole Takt macOS app (Operate mode). First surface: Heute. Same world carries Kalender, Vorschläge, Dateien, Einstellungen.
Audience: one person, German desk workflow, morning review plus quick capture. Constraints: native SwiftUI/AppKit controls, SF fonts, light and dark appearance, colour never the only signal.

## Direction contract

THESIS: Each day is a tear-off calendar sheet with a huge day number, torn off in the evening. Refuses the sidebar-list-inspector planner every Mac app ships.

OWN-WORLD: Cobalt cardboard backing (#1F3FA8) carries the sidebar and the ground around sheets; thin cool paper sheets (#F3F2EE) with black print (#16171A); Sunday/holiday and overdue red (#D2261E) with text; grey printed hour rules; dotted perforation at every sheet top; stacked sheet edges behind the current sheet. Condensed SF only for day numbers, SF Pro for everything else.

STORY: Marc opens Takt, sees today's sheet: day number, weekday, KW, the day's appointments and tasks printed on it, proposals waiting one sheet at a time. In the evening he tears the sheet off and tomorrow's sheet is on top.

FIRST VIEWPORT: Cobalt backing rail on the left with white navigation. Centre: one sheet, perforation strip, day number ~150pt condensed left, weekday/month/KW beside it, ruled content below. Right on cobalt: tomorrow's sheet edge with its number, then the top proposal as a small sheet. Primary action "Aufgabe" in the toolbar; "Tag abreißen" at the sheet foot.

FORM: Abreißkalender, position 4 of 7 on the grounded list; seed:227cf40d49d1bfd3. Raises: fixed scale across sheets (botanical folio), printed hour grid (Crouwel), one proposal per sheet (vertical feed), one type family in fixed steps (Emigre). Capacity raise dropped at user's request.

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance

## Signature interaction

"Tag abreißen": the sheet lifts at the perforation, rotates a few degrees and falls away (≈350 ms), tomorrow's sheet is revealed. Reduce Motion: crossfade. Reversible via "Zurück zu heute".
