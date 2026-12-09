# Screenshot previews

The WoW client can't run in CI or in a cloud session, so the images in `docs/screenshots/` are produced in two steps.

1. **Capture.** `capture.lua` runs the real addon code (all modules, plus `UI/MainFrame.lua` and `UI/Settings.lua`) against the fake WoW API in `tests/wowmock.lua`, using a sample quest log. It records what every UI part displays into `build/state.json` (see [SCHEMA.md](SCHEMA.md)):
   - the text, order, distances and colours;
   - which elements are shown and which buttons are enabled;
   - tooltip lines and menu items;
   - the settings controls and the chat output.

   Layout numbers come from the widgets' own `SetPoint`/`SetSize` calls.
2. **Render.** `render.js` draws exactly that state with Blizzard's own Mainline UI art (metal frame, inset, red buttons, tooltip, menu and settings art) and saves PNGs with Playwright.
   - `art.py` downloads the art into `.cache/` (gitignored): texture sheets from Gethe/wow-ui-textures, atlas coordinates from Ketho/BlizzardInterfaceResources.
   - Friz Quadrata is proprietary, so text uses the closest free lookalikes, loaded from Google Fonts at render time: Marcellus, with Lustria figures. Chat uses Archivo Narrow (the game uses Arial Narrow there).

Every image carries a small "Preview render" tag. Replace them with real in-game screenshots once the addon has been tested in the client.

## Regenerate

```
python3 -I tools/screenshots/art.py           # once; downloads art into tools/screenshots/.cache
python3 tools/screenshots/capture.py          # or: lua5.1 tools/screenshots/capture.lua
node tools/screenshots/render.js              # writes docs/screenshots/*.png
```

Requirements: Python 3 with Pillow and lupa (or a `lua5.1` binary), and Node with Playwright and Chromium.

## Known differences from the real client

- The art is from Dragonflight 10.0, the newest public export. Forever runs on the 12.x client.
  - The 11.x menu and dropdown art is approximated: the menu background is drawn with CSS, and the settings dropdown uses the 10.x art.
  - Metal-frame crop boxes were measured by hand (`MEASURED` in `art.py`).
- The fonts are lookalikes, and Chromium's antialiasing differs from WoW's text renderer.
- The compartment scene draws only part of the minimap ring. The settings scene shows only the addon's content area, without the category list.
