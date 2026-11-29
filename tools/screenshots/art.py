#!/usr/bin/env python3
"""Fetch Blizzard UI art for the screenshot renderer and crop atlas members.

    python3 -I tools/screenshots/art.py            (from the repo root)

Downloads texture sheets (PNG exports of the game files, from
github.com/Gethe/wow-ui-textures) and Ketho's AtlasInfo.lua into
tools/screenshots/.cache/, then crops every atlas member render.js needs into
.cache/atlas/<name>.png and writes .cache/atlas/manifest.json.

Everything downloaded is treated as untrusted data: it stays in .cache, is
never executed, and AtlasInfo.lua is parsed with a regular expression.
Re-running is cheap: files already in the cache are not downloaded again
(pass --refresh to force).

Notes on sources
- wow-ui-textures' newest export is its "ptr" branch, build 10.0.0 (45454):
  Dragonflight art. Its "live" branch is 9.2.7 (45114). The 11.x/12.x sheets
  (new menu and dropdown art "commondropdown", the "small" scrollbar thumb)
  are in neither, so render.js uses the 10.x equivalents cropped here (the
  character-create dropdown + steppers that 10.x Settings used, the regular
  minimal scrollbar thumb) or draws the 11.x menu background with CSS.
- Atlas coordinates must come from the same build as the sheet, so each sheet
  is paired with Ketho's AtlasInfo.lua at a pinned commit: 10.0.0 (46366) for
  ptr sheets, 9.2.7 (45114) for live sheets. (The current 12.x AtlasInfo.lua
  describes repacked sheets that are not available.) Every crop is checked
  against the member's stated pixel size, and a mismatch is reported and skipped.
- The metal frame sheets in the 45454 export were repacked again before 46366,
  so those members use pixel boxes measured on the exported sheets (MEASURED).
"""

import json
import os
import re
import sys
import urllib.request

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, ".cache")
SHEETS = os.path.join(CACHE, "sheets")
ATLAS = os.path.join(CACHE, "atlas")

TEX_BASE = "https://raw.githubusercontent.com/Gethe/wow-ui-textures/{branch}/{path}"
BRANCHES = ("ptr", "live")
ATLASINFO_URL = "https://raw.githubusercontent.com/Ketho/BlizzardInterfaceResources/{commit}/Resources/AtlasInfo.lua"
# Texture branch -> AtlasInfo.lua commit of the matching build.
ATLASINFO_COMMITS = {
    "ptr": "3c46b31f4305fee347026a12b7e151b1006e9d0c",   # 10.0.0 (46366)
    "live": "9c3abc8386adf5120525aedfa21a48775f8f7f8f",  # 9.2.7 (45114)
}
# Sheets whose ptr export does not match any available AtlasInfo; use live.
LIVE_ONLY = {"interface/minimap/objecticonsatlas"}

# AtlasInfo file key -> candidate paths in wow-ui-textures (casing varies by branch).
SHEET_PATHS = {
    "interface/framegeneral/uiframemetal2x": ["FrameGeneral/UIFrameMetal2x.PNG"],
    "interface/framegeneral/uiframemetalhorizontal2x": ["FrameGeneral/UIFrameMetalHorizontal2x.PNG"],
    "interface/framegeneral/uiframemetalvertical2x": ["FrameGeneral/UIFrameMetalVertical2x.PNG"],
    "interface/framegeneral/uiframehorizontal": ["FrameGeneral/UIFrameHorizontal.PNG"],
    "interface/framegeneral/uiframevertical": ["FrameGeneral/UIFrameVertical.PNG"],
    "interface/framegeneral/uiframebackground": ["FrameGeneral/UIFrameBackground.PNG"],
    "interface/buttons/redbutton2x": ["BUTTONS/redbutton2x.PNG", "Buttons/RedButton2x.PNG"],
    "interface/tooltips/uiframetooltip": ["Tooltips/UIFrameTooltip.PNG"],
    "interface/tooltips/uiframetooltipvertical": ["Tooltips/UIFrameTooltipVertical.PNG"],
    "interface/tooltips/uiframetooltipbackground": ["Tooltips/UIFrameTooltipBackground.PNG"],
    "interface/minimap/objecticonsatlas": ["MINIMAP/ObjectIconsAtlas.PNG"],
    "interface/buttons/minimalscrollbarproportional": ["Buttons/MinimalScrollbarProportional.PNG"],
    "interface/buttons/minimalscrollbarvertical": ["Buttons/MinimalScrollbarVertical.PNG"],
    "interface/optionsframe/options": ["OPTIONSFRAME/Options.PNG"],
    "interface/common/minimalcheckbox": ["COMMON/MinimalCheckbox.PNG"],
    "interface/buttons/minimalsliderbar": ["BUTTONS/MinimalSliderBar.PNG"],
    "interface/hud/uiminimap2x": ["HUD/UIMinimap2x.PNG"],
    "interface/glues/charactercreate/charactercreate": ["GLUES/CHARACTERCREATE/CharacterCreate.PNG",
                                                         "Glues/CHARACTERCREATE/CharacterCreate.PNG"],
}

# Plain textures used directly (not atlases): output name -> candidate paths.
PLAIN = {
    "UI-Background-Rock": ["FrameGeneral/UI-Background-Rock.PNG"],
    "UI-Background-Marble": ["FrameGeneral/UI-Background-Marble.PNG"],
    "UI-Panel-Button-Up": ["BUTTONS/UI-Panel-Button-Up.PNG", "Buttons/UI-Panel-Button-Up.PNG"],
    "UI-Panel-Button-Down": ["BUTTONS/UI-Panel-Button-Down.PNG", "Buttons/UI-Panel-Button-Down.PNG"],
    "UI-Panel-Button-Disabled": ["BUTTONS/UI-Panel-Button-Disabled.PNG", "Buttons/UI-Panel-Button-Disabled.PNG"],
    "UI-Panel-Button-Highlight": ["BUTTONS/UI-Panel-Button-Highlight.PNG", "Buttons/UI-Panel-Button-Highlight.PNG"],
    "INV_Misc_Map_01": ["ICONS/INV_Misc_Map_01.PNG"],
    "UI-QuestTitleHighlight": ["QUESTFRAME/UI-QuestTitleHighlight.PNG"],
    "Cursor-Point": ["CURSOR/Point.PNG"],
}
# InputScrollFrameTemplate border (InputBoxTemplates.xml: Interface\Common\Common-Input-Border-*)
for _part in ("TL", "T", "TR", "L", "M", "R", "BL", "B", "BR"):
    PLAIN["Common-Input-Border-" + _part] = ["COMMON/Common-Input-Border-%s.PNG" % _part]

# Atlas members to crop: (atlas name, AtlasInfo file key). Names are as the
# templates use them; the file key picks the 2x sheet where there is one.
ATLASES = [
    # ButtonFrameTemplateNoPortrait nine-slice (NineSliceLayouts.lua)
    ("UI-Frame-Metal-CornerTopLeft", "interface/framegeneral/uiframemetal2x"),
    ("UI-Frame-Metal-CornerTopRight", "interface/framegeneral/uiframemetal2x"),
    ("UI-Frame-Metal-CornerBottomLeft", "interface/framegeneral/uiframemetal2x"),
    ("UI-Frame-Metal-CornerBottomRight", "interface/framegeneral/uiframemetal2x"),
    ("_UI-Frame-Metal-EdgeTop", "interface/framegeneral/uiframemetalhorizontal2x"),
    ("_UI-Frame-Metal-EdgeBottom", "interface/framegeneral/uiframemetalhorizontal2x"),
    ("!UI-Frame-Metal-EdgeLeft", "interface/framegeneral/uiframemetalvertical2x"),
    ("!UI-Frame-Metal-EdgeRight", "interface/framegeneral/uiframemetalvertical2x"),
    ("_UI-Frame-TopTileStreaks", "interface/framegeneral/uiframehorizontal"),
    # InsetFrameTemplate nine-slice
    # (The 6x6 inner corners live on "uiframe", which the export does not have
    # under that name; render.js joins the edges instead.)
    ("_UI-Frame-InnerTopTile", "interface/framegeneral/uiframehorizontal"),
    ("_UI-Frame-InnerBotTile", "interface/framegeneral/uiframehorizontal"),
    ("!UI-Frame-InnerLeftTile", "interface/framegeneral/uiframevertical"),
    ("!UI-Frame-InnerRightTile", "interface/framegeneral/uiframevertical"),
    # FlatPanelBackgroundTemplate (settings panel)
    ("UIFrameBackground-NineSlice-CornerBottomLeft", "interface/framegeneral/uiframebackground"),
    ("UIFrameBackground-NineSlice-CornerBottomRight", "interface/framegeneral/uiframebackground"),
    # UIPanelCloseButton
    ("RedButton-Exit", "interface/buttons/redbutton2x"),
    ("RedButton-Exit-Disabled", "interface/buttons/redbutton2x"),
    # TooltipDefaultLayout
    ("Tooltip-NineSlice-CornerTopLeft", "interface/tooltips/uiframetooltip"),
    ("Tooltip-NineSlice-CornerTopRight", "interface/tooltips/uiframetooltip"),
    ("Tooltip-NineSlice-CornerBottomLeft", "interface/tooltips/uiframetooltip"),
    ("Tooltip-NineSlice-CornerBottomRight", "interface/tooltips/uiframetooltip"),
    ("_Tooltip-NineSlice-EdgeTop", "interface/tooltips/uiframetooltip"),
    ("_Tooltip-NineSlice-EdgeBottom", "interface/tooltips/uiframetooltip"),
    ("!Tooltip-NineSlice-EdgeLeft", "interface/tooltips/uiframetooltipvertical"),
    ("!Tooltip-NineSlice-EdgeRight", "interface/tooltips/uiframetooltipvertical"),
    ("Tooltip-NineSlice-Center", "interface/tooltips/uiframetooltipbackground"),
    # Row turn-in icon
    ("QuestTurnin", "interface/minimap/objecticonsatlas"),
    # MinimalScrollBar (thumb: 10.x "minimal-scrollbar-thumb-*" stands in for 11.x "small-thumb")
    ("minimal-scrollbar-track-top", "interface/buttons/minimalscrollbarproportional"),
    ("minimal-scrollbar-track-bottom", "interface/buttons/minimalscrollbarproportional"),
    ("!minimal-scrollbar-track-middle", "interface/buttons/minimalscrollbarvertical"),
    ("minimal-scrollbar-thumb-top", "interface/buttons/minimalscrollbarproportional"),
    ("minimal-scrollbar-thumb-middle", "interface/buttons/minimalscrollbarvertical"),
    ("minimal-scrollbar-thumb-bottom", "interface/buttons/minimalscrollbarproportional"),
    ("minimal-scrollbar-arrow-top", "interface/buttons/minimalscrollbarproportional"),
    ("minimal-scrollbar-arrow-bottom", "interface/buttons/minimalscrollbarproportional"),
    # Settings panel
    ("Options_HorizontalDivider", "interface/optionsframe/options"),
    ("Options_InnerFrame", "interface/optionsframe/options"),
    ("checkbox-minimal", "interface/common/minimalcheckbox"),
    ("checkmark-minimal", "interface/common/minimalcheckbox"),
    ("Minimal_SliderBar_Left", "interface/buttons/minimalsliderbar"),
    ("Minimal_SliderBar_Right", "interface/buttons/minimalsliderbar"),
    ("_Minimal_SliderBar_Middle", "interface/buttons/minimalsliderbar"),
    ("Minimal_SliderBar_Button", "interface/buttons/minimalsliderbar"),
    ("Minimal_SliderBar_Button_Left", "interface/buttons/minimalsliderbar"),
    ("Minimal_SliderBar_Button_Right", "interface/buttons/minimalsliderbar"),
    # 10.x settings dropdown + steppers (stand-ins for 11.x common-dropdown-c-*)
    ("charactercreate-customize-dropdownbox", "interface/glues/charactercreate/charactercreate"),
    ("charactercreate-customize-backbutton", "interface/glues/charactercreate/charactercreate"),
    ("charactercreate-customize-backbutton-disabled", "interface/glues/charactercreate/charactercreate"),
    ("charactercreate-customize-nextbutton", "interface/glues/charactercreate/charactercreate"),
    ("charactercreate-customize-nextbutton-disabled", "interface/glues/charactercreate/charactercreate"),
    # Minimap addon compartment context
    ("UI-HUD-Minimap-Button", "interface/hud/uiminimap2x"),
    ("UI-HUD-Minimap-Frame", "interface/hud/uiminimap2x"),
]

# The metal frame sheets in the 10.0.0 export predate the layout AtlasInfo
# describes (Blizzard repacked them before release), so these members are
# cropped from pixel boxes measured on the exported sheets: each box keeps the
# atlas member's logical size (2x sheet: 2 px per UI unit) and is aligned so the
# border line and title bar continue seamlessly across corners and edges.
MEASURED = {
    "UI-Frame-Metal-CornerTopLeft": ("interface/framegeneral/uiframemetal2x", (306, 2, 456, 152)),
    "UI-Frame-Metal-CornerTopRight": ("interface/framegeneral/uiframemetal2x", (0, 154, 150, 304)),
    "UI-Frame-Metal-CornerBottomLeft": ("interface/framegeneral/uiframemetal2x", (19, 88, 83, 152)),
    "UI-Frame-Metal-CornerBottomRight": ("interface/framegeneral/uiframemetal2x", (238, 88, 302, 152)),
    "_UI-Frame-Metal-EdgeTop": ("interface/framegeneral/uiframemetalhorizontal2x", (0, 154, 64, 304)),
    "_UI-Frame-Metal-EdgeBottom": ("interface/framegeneral/uiframemetalhorizontal2x", (0, 88, 64, 152)),
    "!UI-Frame-Metal-EdgeLeft": ("interface/framegeneral/uiframemetalvertical2x", (19, 0, 83, 32)),
    "!UI-Frame-Metal-EdgeRight": ("interface/framegeneral/uiframemetalvertical2x", (152, 0, 302, 32)),
}

# Plain-texture sub-rectangles (texcoords from the XML templates).
PLAIN_CROPS = [
    # UIPanelButtonNoTooltipTemplate (SecureUIPanelTemplates.xml)
    ("panelbutton-up-left", "UI-Panel-Button-Up", (0, 0.09375, 0, 0.6875)),
    ("panelbutton-up-middle", "UI-Panel-Button-Up", (0.09375, 0.53125, 0, 0.6875)),
    ("panelbutton-up-right", "UI-Panel-Button-Up", (0.53125, 0.625, 0, 0.6875)),
    ("panelbutton-disabled-left", "UI-Panel-Button-Disabled", (0, 0.09375, 0, 0.6875)),
    ("panelbutton-disabled-middle", "UI-Panel-Button-Disabled", (0.09375, 0.53125, 0, 0.6875)),
    ("panelbutton-disabled-right", "UI-Panel-Button-Disabled", (0.53125, 0.625, 0, 0.6875)),
    ("panelbutton-down-left", "UI-Panel-Button-Down", (0, 0.09375, 0, 0.6875)),
    ("panelbutton-down-middle", "UI-Panel-Button-Down", (0.09375, 0.53125, 0, 0.6875)),
    ("panelbutton-down-right", "UI-Panel-Button-Down", (0.53125, 0.625, 0, 0.6875)),
    ("panelbutton-highlight", "UI-Panel-Button-Highlight", (0, 0.625, 0, 0.6875)),
]

ENTRY_RE = re.compile(r'^\t\["([^"]+)"\] = \{')
MEMBER_RE = re.compile(
    r'^\t\t\["([^"]+)"\] = \{\s*(\d+),\s*(\d+),\s*([0-9.]+),\s*([0-9.]+),\s*([0-9.]+),\s*([0-9.]+),\s*(true|false),\s*(true|false)\s*\}')


def fetch(url, dest, refresh=False):
    if os.path.exists(dest) and os.path.getsize(dest) > 0 and not refresh:
        return True
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    try:
        with urllib.request.urlopen(url, timeout=60) as r:
            data = r.read()
    except Exception:
        return False
    tmp = dest + ".part"
    with open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, dest)
    return True


def fetch_texture(candidates, dest, refresh, branches=BRANCHES):
    """Returns the branch the file came from, or None. Remembers it beside the file."""
    marker = dest + ".branch"
    if not refresh and os.path.exists(dest) and os.path.exists(marker):
        with open(marker) as f:
            return f.read().strip()
    for branch in branches:
        for path in candidates:
            if fetch(TEX_BASE.format(branch=branch, path=path), dest, True):
                with open(marker, "w") as f:
                    f.write(branch)
                return branch
    return None


def safe_name(key):
    return re.sub(r"[^A-Za-z0-9._-]", "_", key)


def parse_atlasinfo(path):
    """{lower(atlas): {fileKey: (w, h, l, r, t, b, tileH, tileV)}} without executing Lua."""
    out = {}
    current = None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = ENTRY_RE.match(line)
            if m:
                current = m.group(1)
                continue
            m = MEMBER_RE.match(line)
            if m and current:
                name = m.group(1)
                w, h = int(m.group(2)), int(m.group(3))
                l, r, t, b = (float(m.group(i)) for i in range(4, 8))
                out.setdefault(name.lower(), {})[current] = (w, h, l, r, t, b, m.group(8) == "true", m.group(9) == "true")
    return out


def main():
    refresh = "--refresh" in sys.argv
    os.makedirs(ATLAS, exist_ok=True)

    atlases = {}
    for branch, commit in ATLASINFO_COMMITS.items():
        info_path = os.path.join(CACHE, f"AtlasInfo-{branch}.lua")
        if not fetch(ATLASINFO_URL.format(commit=commit), info_path, refresh):
            sys.exit("could not download AtlasInfo.lua for " + branch)
        atlases[branch] = parse_atlasinfo(info_path)

    sheets, sheet_branch = {}, {}
    for key, cands in SHEET_PATHS.items():
        dest = os.path.join(SHEETS, safe_name(key) + ".png")
        branch = fetch_texture(cands, dest, refresh, ("live",) if key in LIVE_ONLY else BRANCHES)
        if branch:
            sheets[key], sheet_branch[key] = dest, branch
        else:
            print("missing sheet:", key)
    plain = {}
    for name, cands in PLAIN.items():
        dest = os.path.join(SHEETS, name + ".png")
        if fetch_texture(cands, dest, refresh):
            plain[name] = dest
        else:
            print("missing texture:", name)

    manifest = {}
    opened = {}

    def img(path):
        if path not in opened:
            opened[path] = Image.open(path).convert("RGBA")
        return opened[path]

    for name, key in ATLASES:
        if name in MEASURED and key in sheets:
            mkey, box = MEASURED[name]
            crop = img(sheets[mkey]).crop(box)
            out = safe_name(name) + ".png"
            crop.save(os.path.join(ATLAS, out))
            entry = atlases["ptr"].get(name.lower(), {}).get(key)
            manifest[name] = {"file": out, "pw": crop.size[0], "ph": crop.size[1],
                              "w": crop.size[0] / 2, "h": crop.size[1] / 2,
                              "tileH": bool(entry and entry[6]), "tileV": bool(entry and entry[7])}
            continue
        if key not in sheets:
            print("skip atlas (no sheet):", name)
            continue
        entry = atlases[sheet_branch[key]].get(name.lower(), {}).get(key)
        if entry is None:
            print("skip atlas (not in AtlasInfo):", name)
            continue
        w, h, l, r, t, b, th, tv = entry
        im = img(sheets[key])
        W, H = im.size
        box = (round(l * W), round(t * H), round(r * W), round(b * H))
        pw, ph = box[2] - box[0], box[3] - box[1]
        # Sanity: the crop must match the member's stated pixel size (within a
        # pixel), otherwise this export of the sheet has a different layout.
        if abs(pw - w) > 1 or abs(ph - h) > 1:
            print(f"skip atlas (layout mismatch {pw}x{ph} vs {w}x{h} in {W}x{H}):", name)
            continue
        crop = im.crop(box)
        out = safe_name(name) + ".png"
        crop.save(os.path.join(ATLAS, out))
        scale = 2 if "2x" in key else 1
        # AtlasInfo sizes are in sheet pixels; "2x" sheets hold 2 px per UI unit.
        manifest[name] = {"file": out, "pw": pw, "ph": ph, "w": w / scale, "h": h / scale,
                          "tileH": th, "tileV": tv}

    for name, src, (l, r, t, b) in PLAIN_CROPS:
        if src not in plain:
            continue
        im = img(plain[src])
        W, H = im.size
        box = (round(l * W), round(t * H), round(r * W), round(b * H))
        crop = im.crop(box)
        out = name + ".png"
        crop.save(os.path.join(ATLAS, out))
        manifest[name] = {"file": out, "pw": crop.size[0], "ph": crop.size[1],
                          "w": crop.size[0], "h": crop.size[1], "tileH": False, "tileV": False}

    for name, path in plain.items():
        out = name + ".png"
        im = img(path)
        im.save(os.path.join(ATLAS, out))
        manifest[name] = {"file": out, "pw": im.size[0], "ph": im.size[1],
                          "w": im.size[0], "h": im.size[1], "tileH": False, "tileV": False}

    with open(os.path.join(ATLAS, "manifest.json"), "w") as f:
        json.dump(manifest, f, indent=1, sort_keys=True)
    print(f"{len(manifest)} images in {ATLAS}")


if __name__ == "__main__":
    main()
