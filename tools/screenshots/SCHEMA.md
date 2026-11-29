# state.json schema (capture.lua -> render.js)

`capture.lua` runs the real addon code in the fake WoW API and records what each
UI part displays. `render.js` draws exactly that; it must not invent text.

Strings are raw WoW strings: they may contain `|cffRRGGBB...|r` colour escapes
and `|4singular:plural;` grammar escapes (pick by the number just before it).
Colours are `[r, g, b]` floats 0-1.

```jsonc
{
  "toc": { "title": "Completionist Q", "icon": "Interface\\Icons\\INV_Misc_Map_01", "category": "Quests" },
  "layout": {                         // numbers taken from the widgets' SetSize/SetPoint calls
    "frameW": 340, "frameH": 440,
    "inset": { "left": 4, "top": -66, "right": -6, "bottom": 30 },  // offsets from frame TOPLEFT / BOTTOMRIGHT
    "summary": { "left": 14, "top": -32 }, "statusGap": 4,
    "list": { "padTop": 2, "padBottom": 2, "spacing": 1, "rowH": 40, "boxInset": [3, -3, -20, 3] },
    "row": {
      "indexLeft": 6, "indexW": 22, "iconSize": 18,
      "titleLeft": 36, "titleTop": -7, "subGap": 3,
      "right": -8,                    // row's right padding for the sub line (Sub's TOPRIGHT)
      "moreTop": -9, "moreRight": -8, // "+N more" text: TOPRIGHT offsets from the row's TOPRIGHT
      "moreGap": 6                    // title's TOPRIGHT sits at the "+N more" TOPLEFT, this many units left of it
    },
    "buttons": { "left": 6, "bottom": 5, "gap": 4, "w": 106, "h": 22 }
  },
  "scenes": {
    "<scene-id>": {
      "caption": "One line describing the scene",
      "window": {                      // present for window scenes
        "title": "Turn-in Route",
        "summary": "5 |4stop:stops; · 7 |4quest:quests; · ~2.4k yd",
        "status": "Guiding with Shortest Path Forever",
        "emptyVisible": false, "emptyTitle": "...", "emptyBody": "...",
        "rows": [
          {
            "kind": "stop" | "unlocated",
            "index": "1", "indexVisible": true, "indexColor": [1,0.82,0],
            "iconVisible": false,         // turn-in "?" icon (atlas QuestTurnin) replaces the index on the current stop
            "currentVisible": false,      // gold 7% background + 2px gold accent bar on the left
            "title": "The Defias Brotherhood", "titleColor": [1,1,1],
            "more": "+1 more",            // GameFontDisableSmall, right-aligned on the title line; the title truncates before it. "" when none
            "sub": "Westfall  ·  31 yd",  // GameFontDisableSmall (grey)
            "alpha": 1
          }
        ],
        "buttons": [ { "text": "Stop", "enabled": true }, { "text": "Skip", "enabled": true }, { "text": "Recalculate", "enabled": true } ]
      },
      "tooltip": {                     // optional: GameTooltip owned by row `row` (1-based)
        "row": 1,
        "anchor": "ANCHOR_NONE",       // SetOwner anchor
        "point": { "point": "TOPLEFT", "relPoint": "TOPRIGHT", "x": 30, "y": 0 },  // with ANCHOR_NONE: SetPoint relative to the row
        "lines": [
          { "type": "title", "text": "...", "color": [1,1,1] },          // GameTooltip_SetTitle (GameTooltipHeaderText, larger)
          { "type": "line", "text": "...", "color": [r,g,b], "wrap": false },  // AddLine / AddNormalLine / AddDisabledLine / AddInstructionLine
          { "type": "blank" }
        ]
      },
      "menu": {                        // optional: MenuUtil context menu at the cursor over row `row`
        "row": 2,
        "items": [ { "type": "title", "text": "..." }, { "type": "button", "text": "...", "enabled": true } ]
      },
      "settings": {                    // settings scene only
        "category": "Completionist Q",
        "controls": [
          { "type": "dropdown", "label": "...", "value": "auto", "valueText": "Automatic", "options": [["auto","Automatic"], ...], "tooltip": "..." },
          { "type": "checkbox", "label": "...", "value": true, "tooltip": "..." },
          { "type": "slider", "label": "...", "min": 0.7, "max": 1.5, "step": 0.05, "value": 1, "valueText": "100%" }
        ]
      },
      "compartment": {                 // compartment scene only
        "entries": [ { "text": "Completionist Q", "icon": "Interface\\Icons\\INV_Misc_Map_01" } ],
        "tooltip": { "lines": [ ...same as tooltip.lines... ] }
      },
      "chat": { "lines": [ "raw chat line", ... ] },  // chat scene only
      "report": {                      // report scene only: /cq report
        "title": "Completionist Q report", "hint": "Copy this (Ctrl+C) ...",
        "text": "multi-line plain text, \\n separated", "width": 520, "height": 420
      }
    }
  }
}
```

Scene ids: `window-route`, `window-preview`, `window-empty`, `window-lost`, `window-skipped`,
`window-refused`, `tooltip-stop`, `menu-stop`, `settings`, `compartment`, `chat`, `report`.
