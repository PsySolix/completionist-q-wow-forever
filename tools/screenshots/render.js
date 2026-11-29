#!/usr/bin/env node
// Draws the UI state recorded by capture.lua with Blizzard's own Mainline art
// and saves one PNG per scene to docs/screenshots/<scene-id>.png.
//
//   python3 -I tools/screenshots/art.py                 (once: fetch + crop art)
//   node tools/screenshots/render.js [state.json]       (default: build/state.json,
//                                                         else example-state.json)
//
// Scale: 1 WoW UI unit = 1 CSS px, rendered at deviceScaleFactor 2.
// Geometry comes from state.layout (the addon's own SetPoint/SetSize values)
// and from Blizzard's templates (offsets quoted next to each use). Text comes
// only from the state file.

'use strict';

const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const HERE = __dirname;
const ROOT = path.resolve(HERE, '..', '..');
const ATLAS_DIR = path.join(HERE, '.cache', 'atlas');
const PAGES_DIR = path.join(HERE, '.cache', 'pages');
const OUT_DIR = path.join(ROOT, 'docs', 'screenshots');
const MARGIN = 30;            // backdrop around the UI, in CSS px
const ORIGIN = { x: 520, y: 260 }; // where the main window's TOPLEFT sits on the stage

// ---------------------------------------------------------------------------
// Inputs
// ---------------------------------------------------------------------------

function pickStatePath() {
  if (process.argv[2]) return path.resolve(process.argv[2]);
  const built = path.join(HERE, 'build', 'state.json');
  return fs.existsSync(built) ? built : path.join(HERE, 'example-state.json');
}

const manifestPath = path.join(ATLAS_DIR, 'manifest.json');
if (!fs.existsSync(manifestPath)) {
  console.error('Art cache missing. Run: python3 -I tools/screenshots/art.py');
  process.exit(1);
}
const ART = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));

function art(name) {
  const a = ART[name];
  if (!a) throw new Error('missing art: ' + name + ' (re-run art.py)');
  return a;
}
function url(name) { return 'file://' + path.join(ATLAS_DIR, art(name).file).split(path.sep).join('/'); }

// ---------------------------------------------------------------------------
// HTML helpers
// ---------------------------------------------------------------------------

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const px = (n) => (Math.round(n * 1000) / 1000) + 'px';
const rgb = (c, a) => {
  const [r, g, b] = (c || [1, 1, 1]).map((v) => Math.round(Math.max(0, Math.min(1, v)) * 255));
  return a === undefined ? `rgb(${r},${g},${b})` : `rgba(${r},${g},${b},${a})`;
};

// Converts a raw WoW string to HTML: |cffRRGGBB..|r colours, |4singular:plural;
// (chosen by the last number before it), |n and \n newlines, || for a pipe.
function wowText(raw) {
  const s = String(raw == null ? '' : raw);
  let out = '';
  let plain = '';          // text emitted so far, for |4 number lookup
  let open = 0;
  let i = 0;
  while (i < s.length) {
    const ch = s[i];
    if (ch === '|' && i + 1 < s.length) {
      const n = s[i + 1];
      if (n === '|') { out += '|'; plain += '|'; i += 2; continue; }
      if ((n === 'c' || n === 'C') && /^[0-9a-fA-F]{8}$/.test(s.substr(i + 2, 8))) {
        const hex = s.substr(i + 4, 6);
        out += `<span style="color:#${hex}">`;
        open++; i += 10; continue;
      }
      if (n === 'r' || n === 'R') {
        if (open > 0) { out += '</span>'; open--; }
        i += 2; continue;
      }
      if (n === 'n') { out += '<br>'; plain += '\n'; i += 2; continue; }
      if (n === '4') {
        const end = s.indexOf(';', i + 2);
        if (end > 0) {
          const [one, many] = s.slice(i + 2, end).split(':');
          const nums = plain.match(/(\d+(?:[.,]\d+)?)(?!.*\d)/s);
          const count = nums ? parseFloat(nums[1].replace(',', '.')) : 0;
          const word = count === 1 ? one : (many !== undefined ? many : one);
          out += esc(word); plain += word;
          i = end + 1; continue;
        }
      }
    }
    if (ch === '\n') { out += '<br>'; plain += '\n'; i++; continue; }
    out += esc(ch); plain += ch; i++;
  }
  while (open-- > 0) out += '</span>';
  return out;
}

// A texture div. opts: {x, y, w, h, tile: 'x'|'y'|'xy', tileW, tileH, style, cls}
function tex(name, x, y, w, h, opts = {}) {
  const a = art(name);
  let bg = `background-image:url('${url(name)}');`;
  let cls = 'tex';
  if (opts.tile === 'x') { cls += ' tile-x'; bg += `background-size:${px(opts.tileW || a.w)} ${px(h)};`; }
  else if (opts.tile === 'y') { cls += ' tile-y'; bg += `background-size:${px(w)} ${px(opts.tileH || a.h)};`; }
  else if (opts.tile === 'xy') { cls += ' tile'; bg += `background-size:${px(opts.tileW || a.w)} ${px(opts.tileH || a.h)};`; }
  if (opts.cls) cls += ' ' + opts.cls;
  return `<div class="${cls}" style="left:${px(x)};top:${px(y)};width:${px(w)};height:${px(h)};${bg}${opts.style || ''}"></div>`;
}

// NineSlice (Blizzard_SharedXML/NineSlice.lua): corners at the container's
// corners plus layout offsets (WoW y is up, so CSS top = -y), at atlas size;
// edges span between corners at their atlas thickness, tiled where the atlas
// says so. layout: {TL:[atlas,x,y], TR, BL, BR, T, B, L, R}
function nineSlice(L, x, y, w, h) {
  const a = (k) => art(L[k][0]);
  const tl = { w: a('TL').w, h: a('TL').h, x: x + (L.TL[1] || 0), y: y - (L.TL[2] || 0) };
  const tr = { w: a('TR').w, h: a('TR').h };
  tr.x = x + w + (L.TR[1] || 0) - tr.w; tr.y = y - (L.TR[2] || 0);
  const bl = { w: a('BL').w, h: a('BL').h };
  bl.x = x + (L.BL[1] || 0); bl.y = y + h - (L.BL[2] || 0) - bl.h;
  const br = { w: a('BR').w, h: a('BR').h };
  br.x = x + w + (L.BR[1] || 0) - br.w; br.y = y + h - (L.BR[2] || 0) - br.h;
  const t = a('T'), b = a('B'), l = a('L'), r = a('R');
  let html = '';
  // TopEdge: TOPLEFT at TL.TOPRIGHT, TOPRIGHT at TR.TOPLEFT
  html += tex(L.T[0], tl.x + tl.w, tl.y, tr.x - (tl.x + tl.w), t.h, t.tileH ? { tile: 'x' } : {});
  // BottomEdge: BOTTOMLEFT at BL.BOTTOMRIGHT, BOTTOMRIGHT at BR.BOTTOMLEFT
  html += tex(L.B[0], bl.x + bl.w, bl.y + bl.h - b.h, br.x - (bl.x + bl.w), b.h, b.tileH ? { tile: 'x' } : {});
  // LeftEdge: TOPLEFT at TL.BOTTOMLEFT, BOTTOMLEFT at BL.TOPLEFT
  html += tex(L.L[0], tl.x, tl.y + tl.h, l.w, bl.y - (tl.y + tl.h), l.tileV ? { tile: 'y' } : {});
  // RightEdge: TOPRIGHT at TR.BOTTOMRIGHT, BOTTOMRIGHT at BR.TOPRIGHT
  html += tex(L.R[0], tr.x + tr.w - r.w, tr.y + tr.h, r.w, br.y - (tr.y + tr.h), r.tileV ? { tile: 'y' } : {});
  html += tex(L.TL[0], tl.x, tl.y, tl.w, tl.h);
  html += tex(L.TR[0], tr.x, tr.y, tr.w, tr.h);
  html += tex(L.BL[0], bl.x, bl.y, bl.w, bl.h);
  html += tex(L.BR[0], br.x, br.y, br.w, br.h);
  return html;
}

// NineSliceLayouts.lua. The left pieces are offset by LEFT_RAIL_SHIFT: the
// layout's x -8 was made for the final 10.0 corner art, whose left rail sits
// further in; on the 10.0 beta art available here the rail would land 3 units
// outside the frame and leave a gap before the Bg (x 7) and Inset (x 9) that
// HidePortrait uses. Shifted, the rail meets them as on the right side.
const LEFT_RAIL_SHIFT = 5;
const LAYOUT_BUTTONFRAME_NOPORTRAIT = {
  TL: ['UI-Frame-Metal-CornerTopLeft', -8 + LEFT_RAIL_SHIFT, 16], TR: ['UI-Frame-Metal-CornerTopRight', 4, 16],
  BL: ['UI-Frame-Metal-CornerBottomLeft', -8 + LEFT_RAIL_SHIFT, -3], BR: ['UI-Frame-Metal-CornerBottomRight', 4, -3],
  T: ['_UI-Frame-Metal-EdgeTop'], B: ['_UI-Frame-Metal-EdgeBottom'],
  L: ['!UI-Frame-Metal-EdgeLeft'], R: ['!UI-Frame-Metal-EdgeRight'],
};
// InsetFrameTemplate edges. Its 6x6 corner atlases are not in the texture
// export, so the 3px edges are run into each other instead (the bottom
// corners sit 1px low in the layout, so the bottom edge does too).
function insetBorder(x, y, w, h) {
  return tex('_UI-Frame-InnerTopTile', x, y, w, 3, { tile: 'x' }) +
    tex('!UI-Frame-InnerLeftTile', x, y + 3, 3, h - 2, { tile: 'y' }) +
    tex('!UI-Frame-InnerRightTile', x + w - 3, y + 3, 3, h - 2, { tile: 'y' }) +
    tex('_UI-Frame-InnerBotTile', x, y + h - 2, w, 3, { tile: 'x' });
}
const LAYOUT_TOOLTIP = {
  TL: ['Tooltip-NineSlice-CornerTopLeft'], TR: ['Tooltip-NineSlice-CornerTopRight'],
  BL: ['Tooltip-NineSlice-CornerBottomLeft'], BR: ['Tooltip-NineSlice-CornerBottomRight'],
  T: ['_Tooltip-NineSlice-EdgeTop'], B: ['_Tooltip-NineSlice-EdgeBottom'],
  L: ['!Tooltip-NineSlice-EdgeLeft'], R: ['!Tooltip-NineSlice-EdgeRight'],
};

// A FontString. font: 'f12'|'f10'|... ; justify: 'left'|'center'|'right'
function fontString(text, x, y, opts = {}) {
  const font = opts.font || 'f12';
  const style = [`left:${px(x)}`, `top:${px(y)}`];
  if (opts.w !== undefined) style.push(`width:${px(opts.w)}`);
  if (opts.h !== undefined) style.push(`height:${px(opts.h)}`);
  if (opts.color) style.push(`color:${opts.color}`);
  if (opts.justify) style.push(`text-align:${opts.justify}`);
  if (opts.style) style.push(opts.style);
  const shadow = opts.shadow === false ? '' : ' shadow';
  const ell = opts.ellipsis ? ' ellipsis' : '';
  return `<div class="fs ${font}${shadow}${ell}" style="${style.join(';')}">${wowText(text)}</div>`;
}

// UIPanelButtonTemplate (SecureUIPanelTemplates.xml): 12px end caps from
// UI-Panel-Button-Up/-Disabled, GameFontNormal / GameFontDisable label.
function panelButton(btn, x, y, w, h) {
  const state = btn.enabled === false ? 'disabled' : 'up';
  let html = `<div class="abs" style="left:${px(x)};top:${px(y)};width:${px(w)};height:${px(h)}">`;
  html += tex(`panelbutton-${state}-left`, 0, 0, 12, h);
  html += tex(`panelbutton-${state}-middle`, 12, 0, w - 24, h);
  html += tex(`panelbutton-${state}-right`, w - 12, 0, 12, h);
  const color = btn.enabled === false ? 'rgb(128,128,128)' : 'rgb(255,209,0)';
  html += fontString(btn.text, 0, (h - 12) / 2, { w, justify: 'center', color });
  html += '</div>';
  return html;
}

// ---------------------------------------------------------------------------
// Main window (UI/MainFrame.lua)
// ---------------------------------------------------------------------------

function windowGeometry(L, win, fx, fy) {
  const W = L.frameW, H = L.frameH;
  const inset = { x: fx + L.inset.left, y: fy - L.inset.top };
  inset.w = fx + W + L.inset.right - inset.x;
  inset.h = fy + H - L.inset.bottom - inset.y;
  const bi = L.list.boxInset; // scrollBox TOPLEFT (x,y) / BOTTOMRIGHT (x,y) inside the inset
  const box = { x: inset.x + bi[0], y: inset.y - bi[1] };
  box.w = inset.x + inset.w + bi[2] - box.x;
  box.h = inset.y + inset.h - bi[3] - box.y;
  const rows = (win.rows || []).map((r, i) => ({
    x: box.x, y: box.y + L.list.padTop + i * (L.list.rowH + L.list.spacing), w: box.w, h: L.list.rowH, row: r,
  }));
  return { W, H, inset, box, rows };
}

function renderWindow(state, scene, fx, fy, opts = {}) {
  const L = state.layout;
  const win = scene.window;
  const g = windowGeometry(L, win, fx, fy);
  const { W, H, inset, box } = g;
  let html = `<div class="ui" id="window">`;

  html += frameBackground(fx, fy, W, H);

  // Inset (InsetFrameTemplate: UI-Background-Marble tiled + inner nine-slice)
  html += tex('UI-Background-Marble', inset.x, inset.y, inset.w, inset.h, { tile: 'xy', tileW: 256, tileH: 256 });
  html += insetBorder(inset.x, inset.y, inset.w, inset.h);

  // Header: Summary (GameFontNormal, TOPLEFT 14,-32, RIGHT -14), Status
  // (GameFontDisableSmall, below Summary with statusGap).
  const sx = fx + L.summary.left, sy = fy - L.summary.top, sw = W - L.summary.left * 2;
  // A FontString sizes to its text, so an empty Summary has no height and
  // Status moves up to it.
  const sumH = win.summary ? 12 : 0;
  html += fontString(win.summary || '', sx, sy, { w: sw, h: sumH, color: 'rgb(255,209,0)' });
  html += fontString(win.status || '', sx, sy + sumH + L.statusGap, { font: 'f10', w: sw, color: 'rgb(127,127,127)', ellipsis: true });

  // Rows (WowScrollBoxList, CreateScrollBoxListLinearView(padTop, padBottom, 0, 0, spacing))
  const R = L.row;
  html += `<div class="abs" style="left:${px(box.x)};top:${px(box.y)};width:${px(box.w)};height:${px(box.h)};overflow:hidden">`;
  g.rows.forEach((rg, i) => {
    const r = rg.row;
    const ry = rg.y - box.y;
    const hovered = opts.hoverRow === i + 1;
    html += `<div class="abs" style="left:0;top:${px(ry)};width:${px(box.w)};height:${px(rg.h)};opacity:${r.alpha == null ? 1 : r.alpha}">`;
    if (r.currentVisible) {
      html += `<div class="abs" style="left:0;top:0;width:100%;height:100%;background:rgba(255,209,0,0.07)"></div>`;
      html += `<div class="abs" style="left:0;top:3px;width:2px;height:${px(rg.h - 6)};background:rgba(255,209,0,0.9)"></div>`;
    }
    if (hovered) html += `<div class="abs" style="left:0;top:0;width:100%;height:100%;background:rgba(255,255,255,0.06)"></div>`;
    if (r.indexVisible !== false) {
      html += fontString(r.index || '', R.indexLeft, (rg.h - 12) / 2, { w: R.indexW, justify: 'center', color: rgb(r.indexColor || [1, 0.82, 0]) });
    }
    if (r.iconVisible) {
      const cx = R.indexLeft + R.indexW / 2, cy = rg.h / 2;
      html += tex('QuestTurnin', cx - R.iconSize / 2, cy - R.iconSize / 2, R.iconSize, R.iconSize);
    }
    // Title (TOPLEFT titleLeft,titleTop) ends moreGap left of "+N more"
    // (GameFontDisableSmall, TOPRIGHT moreRight,moreTop), so the title is the
    // one that truncates. An empty "+N more" has no width; the gap remains.
    const ty = -R.titleTop;
    const moreRight = R.moreRight !== undefined ? R.moreRight : R.right;
    const moreTop = R.moreTop !== undefined ? R.moreTop : R.titleTop;
    html += `<div class="abs" style="left:${px(R.titleLeft)};top:${px(ty)};right:${px(-moreRight)};height:12px;display:flex;align-items:flex-start">`;
    html += `<div class="fs f12 shadow ellipsis" style="position:relative;flex:0 1 auto;min-width:0;color:${rgb(r.titleColor || [1, 1, 1])}">${wowText(r.title || '')}</div>`;
    html += `<div style="flex:1 1 0"></div>`;
    html += `<div class="fs f10 shadow" style="position:relative;flex:none;margin-left:${px(R.moreGap || 0)};margin-top:${px(R.titleTop - moreTop)};color:rgb(127,127,127)">${wowText(r.more || '')}</div>`;
    html += '</div>';
    const subW = box.w + R.right - R.titleLeft;
    html += fontString(r.sub || '', R.titleLeft, ty + 12 + R.subGap, { font: 'f10', w: subW, color: 'rgb(127,127,127)', ellipsis: true });
    html += '</div>';
  });
  html += '</div>';

  // MinimalScrollBar, shown only when the rows overflow
  // (ScrollUtil.AddManagedScrollBarVisibilityBehavior).
  const n = g.rows.length;
  const extent = n ? L.list.padTop + n * L.list.rowH + (n - 1) * L.list.spacing + L.list.padBottom : 0;
  if (extent > box.h) {
    // TOPLEFT scrollBox.TOPRIGHT +6,-2 / BOTTOMLEFT +6,+2
    html += minimalScrollBar(box.x + box.w + 6, box.y + 2, box.h - 4, box.h, extent);
  }

  // Empty state: GameFontNormalLarge CENTER (0, 18) of the inset; body
  // GameFontDisable TOP at the title's BOTTOM -8, centred.
  if (win.emptyVisible) {
    const cy = inset.y + inset.h / 2 - 18;
    html += fontString(win.emptyTitle || '', inset.x, cy - 8, { font: 'f16', w: inset.w, justify: 'center', color: 'rgb(255,209,0)' });
    html += fontString(win.emptyBody || '', inset.x, cy + 8 + 8, { w: inset.w, justify: 'center', color: 'rgb(128,128,128)', style: 'line-height:14px' });
  }

  // Footer buttons
  const B = L.buttons;
  (win.buttons || []).forEach((b, i) => {
    html += panelButton(b, fx + B.left + i * (B.w + B.gap), fy + H - B.bottom - B.h, B.w, B.h);
  });

  html += frameChrome(win.title, fx, fy, W, H);
  html += '</div>';
  return { html, geom: g };
}

// ButtonFrameTemplate with HidePortrait: background layers.
function frameBackground(fx, fy, W, H) {
  // ButtonFrameBaseTemplate Bg (UI-Background-Rock, BOTTOMRIGHT -2,2) and
  // TopTileStreaks (TOPRIGHT -2,-21). HidePortrait puts their left edge at x 7;
  // they start at x 2 here so the rock runs under the (shifted) left rail
  // instead of leaving a sliver of backdrop beside it.
  const BGX = 2;
  return tex('UI-Background-Rock', fx + BGX, fy + 21, W - 2 - BGX, H - 23, { tile: 'xy', tileW: 512, tileH: 512 }) +
    tex('_UI-Frame-TopTileStreaks', fx + BGX, fy + 21, W - 2 - BGX, art('_UI-Frame-TopTileStreaks').h, { tile: 'x' });
}

// ButtonFrameTemplate with HidePortrait: border, title and close button.
function frameChrome(title, fx, fy, W, H) {
  // Nine-slice border sits above the content (frameLevel 500)
  let html = nineSlice(LAYOUT_BUTTONFRAME_NOPORTRAIT, fx, fy, W, H);
  // Title: TitleContainer spans the full width once the portrait is hidden;
  // TitleText TOP -5 within it (container at -1).
  html += fontString(title || '', fx, fy + 6, { w: W, justify: 'center', color: 'rgb(255,209,0)', ellipsis: true });
  // Close button (UIPanelCloseButtonDefaultAnchors: 24x24 at TOPRIGHT +1, 0)
  html += tex('RedButton-Exit', fx + W + 1 - 24, fy, 24, 24);
  return html;
}

// MinimalScrollBar, scrolled to the top. x, y, h: the bar's frame (8 wide).
function minimalScrollBar(bx, by, bh, visible, extent) {
  let html = '';
  const ax = bx + 4 - art('minimal-scrollbar-arrow-top').w / 2;
  html += tex('minimal-scrollbar-arrow-top', ax, by, art('minimal-scrollbar-arrow-top').w, art('minimal-scrollbar-arrow-top').h);
  html += tex('minimal-scrollbar-arrow-bottom', ax, by + bh - 11, art('minimal-scrollbar-arrow-bottom').w, 11);
  const ty0 = by + 19, th = bh - 38; // Track TOP -19 / BOTTOM 19
  html += tex('minimal-scrollbar-track-top', bx, ty0, 8, 8);
  html += tex('!minimal-scrollbar-track-middle', bx, ty0 + 8, 8, th - 16, { tile: 'y', tileH: 1 });
  html += tex('minimal-scrollbar-track-bottom', bx, ty0 + th - 8, 8, 8);
  // Thumb: Begin / End at atlas size, Middle between.
  const tTop = art('minimal-scrollbar-thumb-top').h, tBot = art('minimal-scrollbar-thumb-bottom').h;
  const thumbH = Math.min(th, Math.max(23, th * visible / extent, tTop + tBot));
  // The 10.0 End piece fades in from transparent over its top, so Middle
  // (cropped from the top of its tall texture, as OnSizeChanged does) is
  // laid over it down to the rounded cap.
  html += tex('minimal-scrollbar-thumb-bottom', bx, ty0 + thumbH - tBot, 8, tBot);
  html += tex('minimal-scrollbar-thumb-middle', bx, ty0 + tTop, 8, thumbH - tTop - 8,
    { style: `background-size:8px ${art('minimal-scrollbar-thumb-middle').h}px;background-position:0 0` });
  html += tex('minimal-scrollbar-thumb-top', bx, ty0, 8, tTop);
  return html;
}

// ---------------------------------------------------------------------------
// GameTooltip
// ---------------------------------------------------------------------------

// anchor: {point: 'BOTTOMLEFT'|'BOTTOMRIGHT'|'TOPLEFT'|'TOPRIGHT', x, y}
function renderTooltip(lines, anchor, id = 'tooltip') {
  let body = '';
  for (const ln of lines || []) {
    if (ln.type === 'blank') { body += `<div class="tt-line tt-text">&nbsp;</div>`; continue; }
    const cls = ln.type === 'title' ? 'tt-title' : 'tt-text';
    const wrap = ln.wrap ? ' tt-wrap' : '';
    body += `<div class="tt-line ${cls}${wrap}" style="color:${rgb(ln.color || [1, 1, 1])}">${wowText(ln.text)}</div>`;
  }
  return `<div class="tooltip ui" id="${id}" data-anchor="${anchor.point}" data-ax="${anchor.x}" data-ay="${anchor.y}">` +
    `<div class="tt-bg"></div><div class="tt-frame"></div>${body}</div>`;
}

// ---------------------------------------------------------------------------
// Context menu (MenuUtil / MenuStyle1Mixin) and cursor
// ---------------------------------------------------------------------------

function renderMenu(items, anchor, id = 'menu', iconFor = null) {
  let body = '';
  for (const it of items || []) {
    if (it.type === 'title') {
      body += `<div class="menu-item" style="color:rgb(255,209,0)">${wowText(it.text)}</div>`;
    } else if (it.type === 'divider') {
      body += `<div class="menu-item" style="height:13px"></div>`;
    } else {
      const color = it.enabled === false ? 'rgb(127,127,127)' : '#fff';
      const hl = it.highlight ? `<div class="abs" style="left:0;top:0;right:0;bottom:0;background-image:url('${url('UI-QuestTitleHighlight')}');background-size:100% 100%;mix-blend-mode:screen"></div>` : '';
      const icon = it.icon ? `<span style="display:inline-block;width:16px;height:16px;vertical-align:-3px;margin-left:4px;background:url('${url(it.icon)}') center/100% 100% no-repeat"></span>` : '';
      body += `<div class="menu-item"${it.id ? ` id="${it.id}"` : ''} style="color:${color}">${hl}<span style="position:relative">${wowText(it.text)}</span>${icon}</div>`;
    }
  }
  return `<div class="menu ui" id="${id}" data-anchor="${anchor.point}" data-ax="${anchor.x}" data-ay="${anchor.y}">` +
    `<div class="menu-bg"></div>${body}</div>`;
}

// ---------------------------------------------------------------------------
// Settings panel (Blizzard_Settings_Shared, vertical layout category)
// ---------------------------------------------------------------------------

function renderSettings(settings, sx, sy) {
  // SettingsPanel: Container = TOPLEFT CategoryList.TOPRIGHT +16 (panel x 233,
  // y 76) .. RIGHT -22 of a 920-wide panel => 665 wide.
  const CW = 665;
  const header = 50;
  const ctrl = settings.controls || [];
  // ScrollBox: TOPLEFT Header.BOTTOMLEFT -15,-2; view pads 10/10, left 25, spacing 9; rows 26 tall.
  const boxX = -15, boxY = header + 2, padTop = 10, padLeft = 25, spacing = 9, rowH = 26;
  const boxW = CW + 15 - 20;
  const elemX = boxX + padLeft, elemW = boxW - padLeft;
  const contentBottom = boxY + padTop + ctrl.length * rowH + Math.max(0, ctrl.length - 1) * spacing + padTop;
  const CH = Math.max(contentBottom + 8, 200);
  const panelX = sx - 233, panelY = sy - 76; // panel origin, for the inner-frame art

  let html = `<div class="ui" id="settings" style="position:absolute;left:${px(sx)};top:${px(sy)};width:${px(CW)};height:${px(CH)};overflow:hidden">`;
  // FlatPanelBackgroundTemplate (PANEL_BACKGROUND_COLOR) and Options_InnerFrame (TOPLEFT 17,-64 of the panel)
  html += `<div class="abs" style="left:0;top:0;width:100%;height:100%;background:rgba(14,14,15,0.94)"></div>`;
  const inner = art('Options_InnerFrame');
  html += tex('Options_InnerFrame', panelX + 17 - sx, panelY + 64 - sy, inner.w, inner.h);

  // Header: Title GameFontHighlightHuge at 7,-22; Options_HorizontalDivider TOP y -50.
  html += fontString(settings.category || '', 7, 22, { font: 'f20', color: '#fff' });
  const div = art('Options_HorizontalDivider');
  html += tex('Options_HorizontalDivider', (CW - div.w) / 2, header, div.w, div.h);

  ctrl.forEach((c, i) => {
    const ey = boxY + padTop + i * (rowH + spacing);
    const cx = elemX + elemW / 2; // element CENTER
    const midY = ey + rowH / 2;
    // Label: GameFontNormal, LEFT 37, RIGHT at CENTER -85
    html += fontString(c.label || '', elemX + 37, midY - 6, { w: cx - 85 - (elemX + 37), color: 'rgb(255,209,0)', ellipsis: true });

    if (c.type === 'checkbox') {
      // SettingsCheckboxTemplate 30x29, LEFT at CENTER -80
      html += tex('checkbox-minimal', cx - 80, midY - 14.5, 30, 29);
      if (c.value) html += tex('checkmark-minimal', cx - 80, midY - 14.5, 30, 29);
    } else if (c.type === 'slider') {
      // MinimalSliderWithSteppersTemplate 250x40, LEFT at CENTER -80, +3
      const fx = cx - 80, fy = midY - 3 - 20;
      const sl = { x: fx + 19, w: 250 - 38, cy: fy + 20 };
      html += tex('Minimal_SliderBar_Left', sl.x, sl.cy - 8.5, 11, 17);
      html += tex('_Minimal_SliderBar_Middle', sl.x + 11, sl.cy - 8.5, sl.w - 22, 17, { tile: 'x', tileW: 1 });
      html += tex('Minimal_SliderBar_Right', sl.x + sl.w - 11, sl.cy - 8.5, 11, 17);
      const frac = (c.max > c.min) ? Math.max(0, Math.min(1, (c.value - c.min) / (c.max - c.min))) : 0;
      const thumbX = sl.x + frac * (sl.w - 20);
      html += tex('Minimal_SliderBar_Button', thumbX, sl.cy - 9.5, 20, 19);
      html += tex('Minimal_SliderBar_Button_Left', sl.x - 4 - 11, sl.cy - 9.5, 11, 19);
      html += tex('Minimal_SliderBar_Button_Right', sl.x + sl.w + 4, sl.cy - 9, 9, 18);
      if (c.valueText !== undefined) {
        // Label.Right: RightText LEFT at Slider.RIGHT +25, GameFontNormal
        html += fontString(c.valueText, sl.x + sl.w + 25, sl.cy - 6, { color: 'rgb(255,209,0)' });
      }
    } else if (c.type === 'dropdown') {
      // SettingsDropdownWithButtonsTemplate (223x38) LEFT at CENTER -48, +3;
      // Dropdown 220x25 centred; Decrement RIGHT at Dropdown.LEFT -5, Increment LEFT at Dropdown.RIGHT +4.
      const ctlX = cx - 48, ctlY = midY - 3 - 19;
      const dd = { x: ctlX + 1.5, y: ctlY + 6.5, w: 220, h: 25 };
      // Background anchored -7,7 / 7,-7 (WowStyle2DropdownTemplate). The 10.x
      // character-create dropdown box stands in for common-dropdown-c-button.
      html += `<div class="abs" style="left:${px(dd.x - 7)};top:${px(dd.y - 7)};width:${px(dd.w + 14)};height:${px(dd.h + 14)};` +
        `border-style:solid;border-width:12px 18px;border-image:url('${url('charactercreate-customize-dropdownbox')}') 24 36 fill / 12px 18px stretch"></div>`;
      const opts = c.options || [];
      const idx = opts.findIndex((o) => o[0] === c.value);
      html += fontString(c.valueText || '', dd.x + 13, dd.y + dd.h / 2 - 6, { w: dd.w - 26, justify: 'center', color: 'rgb(255,209,0)', ellipsis: true });
      const canBack = idx > 0, canNext = idx >= 0 && idx < opts.length - 1;
      const bs = 30; // stepper art drawn at 30x30 around the 26x25 button
      const decX = dd.x - 5 - 26, incX = dd.x + dd.w + 4;
      html += tex(canBack ? 'charactercreate-customize-backbutton' : 'charactercreate-customize-backbutton-disabled', decX + 13 - bs / 2, dd.y + 12.5 - bs / 2, bs, bs);
      html += tex(canNext ? 'charactercreate-customize-nextbutton' : 'charactercreate-customize-nextbutton-disabled', incX + 13 - bs / 2, dd.y + 12.5 - bs / 2, bs, bs);
    }
  });
  html += '</div>';
  return html;
}

// ---------------------------------------------------------------------------
// Minimap addon compartment (Blizzard_Minimap/Mainline/AddonCompartment.*)
// ---------------------------------------------------------------------------

function renderCompartment(comp, ox, oy) {
  // Context: the top-right part of the minimap ring (MinimapCompassTexture
  // "ui-hud-minimap-frame", 215x226 around the 198x198 map), faded out toward
  // the screen. The map itself is left dark: no game world is drawn.
  const ringW = 215, ringH = 226;
  const ringX = ox - ringW, ringY = oy + 30;   // MinimapContainer sits 30 below the cluster top
  const clip = { x: ringX + 70, y: ringY - 4, w: ringW - 70 + 6, h: 150 };
  let html = `<div class="ui" id="minimap" style="position:absolute;left:${px(clip.x)};top:${px(clip.y)};width:${px(clip.w)};height:${px(clip.h)};overflow:hidden;` +
    `-webkit-mask-image:linear-gradient(to left, #000 45%, transparent 100%), linear-gradient(to top, transparent 0%, #000 55%);-webkit-mask-composite:source-in">`;
  const rx = ringX - clip.x, ry = ringY - clip.y;
  html += `<div class="abs" style="left:${px(rx + (ringW - 198) / 2)};top:${px(ry + (ringH - 198) / 2)};width:198px;height:198px;border-radius:50%;background:#0b0c0d"></div>`;
  html += tex('UI-HUD-Minimap-Frame', rx, ry, ringW, ringH);
  html += '</div>';
  // AddonCompartmentFrame: 16x16 button in the cluster's top-right corner
  // (below the calendar, which is not drawn), StateTexture at atlas size,
  // count text GameFontHighlightSmall.
  const bx = ringX + ringW - 14, by = oy + 8;
  const b = art('UI-HUD-Minimap-Button');
  html += `<div class="ui" id="compartment-button">${tex('UI-HUD-Minimap-Button', bx + 8 - b.w / 2, by + 8 - b.h / 2, b.w, b.h)}` +
    fontString(String((comp.entries || []).length), bx + 1, by + 3, { font: 'f10', w: 16, justify: 'center', color: '#fff' }) + '</div>';
  // Menu: menuPoint TOPRIGHT at the button's BOTTOMLEFT; entries are buttons
  // with the addon icon (16x16) to the right of the name. The hovered entry
  // shows the menu highlight.
  const items = (comp.entries || []).map((e, i) => ({
    type: 'button', text: e.text, enabled: true, icon: e.icon ? iconArt(e.icon) : null,
    id: 'compartment-entry-' + (i + 1), highlight: i === 0,
  }));
  html += renderMenu(items, { point: 'TOPRIGHT', x: bx, y: by + 16 }, 'menu');
  return html;
}

function iconArt(texPath) {
  const base = String(texPath).split(/[\\/]/).pop();
  return ART[base] ? base : null;
}

// ---------------------------------------------------------------------------
// Chat frame
// ---------------------------------------------------------------------------

function renderChat(chat, x, y) {
  const lines = chat.lines || [];
  const W = 430;                                   // default ChatFrame1 width
  const lineH = 16;
  const H = Math.max(120, lines.length * lineH + 10);
  let html = `<div class="ui" id="chat" style="position:absolute;left:${px(x)};top:${px(y)};width:${px(W)};height:${px(H)}">`;
  // Background: ChatFrameBackground tinted DEFAULT_CHATFRAME_COLOR (black) at
  // DEFAULT_CHATFRAME_ALPHA 0.25, inset -2/+3 around the message area.
  html += `<div class="abs" style="left:-3px;top:-3px;right:-3px;bottom:-3px;background:rgba(0,0,0,0.25)"></div>`;
  html += `<div class="abs" style="left:2px;bottom:4px;width:${px(W - 4)}">`;
  for (const ln of lines) html += `<div class="chat-line">${wowText(ln)}</div>`;
  html += '</div></div>';
  return html;
}

// ---------------------------------------------------------------------------
// /cq report window (UI/ReportFrame.lua)
// ---------------------------------------------------------------------------

// measured.reportExtent: the EditBox text height, measured on a first pass, so
// the scroll bar can be sized (and hidden when the text fits).
function renderReport(rep, measured) {
  const W = rep.width || 520, H = rep.height || 420;
  const fx = Math.round(800 - W / 2), fy = Math.round(550 - H / 2); // centred on the stage
  let html = `<div class="ui" id="report">`;
  html += frameBackground(fx, fy, W, H);
  // Inset: TOPLEFT 9,-58 / BOTTOMRIGHT -6,6
  const inset = { x: fx + 9, y: fy + 58, w: W - 15, h: H - 64 };
  html += tex('UI-Background-Marble', inset.x, inset.y, inset.w, inset.h, { tile: 'xy', tileW: 256, tileH: 256 });
  html += insetBorder(inset.x, inset.y, inset.w, inset.h);
  // Hint: GameFontHighlight, TOPLEFT 14,-32, RIGHT -14, wraps.
  html += fontString(rep.hint || '', fx + 14, fy + 32, { w: W - 28, color: '#fff', style: 'white-space:pre-wrap;line-height:13px' });

  // InputScrollFrameTemplate at TOPLEFT 10,-10 / BOTTOMRIGHT -26,10 of the inset.
  const sf = { x: inset.x + 10, y: inset.y + 10, w: inset.w - 36, h: inset.h - 20 };
  // Common-Input-Border-*: 8x8 corners at -5,+5 outside the scroll frame,
  // edges between them, M in the middle.
  const b = { x: sf.x - 5, y: sf.y - 5, w: sf.w + 10, h: sf.h + 10 };
  html += tex('Common-Input-Border-M', b.x + 8, b.y + 8, b.w - 16, b.h - 16);
  html += tex('Common-Input-Border-T', b.x + 8, b.y, b.w - 16, 8);
  html += tex('Common-Input-Border-B', b.x + 8, b.y + b.h - 8, b.w - 16, 8);
  html += tex('Common-Input-Border-L', b.x, b.y + 8, 8, b.h - 16);
  html += tex('Common-Input-Border-R', b.x + b.w - 8, b.y + 8, 8, b.h - 16);
  html += tex('Common-Input-Border-TL', b.x, b.y, 8, 8);
  html += tex('Common-Input-Border-TR', b.x + b.w - 8, b.y, 8, 8);
  html += tex('Common-Input-Border-BL', b.x, b.y + b.h - 8, 8, 8);
  html += tex('Common-Input-Border-BR', b.x + b.w - 8, b.y + b.h - 8, 8, 8);

  // EditBox (ChatFontNormal), width = scroll frame width - 18 (the template's
  // InputScrollFrame_OnLoad / the addon's OnShow), scrolled to the top, with all
  // text highlighted (HighlightText on show).
  const lines = String(rep.text || '').split('\n');
  const body = lines.map((ln) => ln.length ? `<span class="sel">${wowText(ln)}</span>` : '').join('\n');
  html += `<div class="abs" style="left:${px(sf.x)};top:${px(sf.y)};width:${px(sf.w)};height:${px(sf.h)};overflow:hidden">` +
    `<div class="editbox" id="report-text" style="width:${px(sf.w - 18)}">${body}</div></div>`;

  // ScrollFrameTemplate's MinimalScrollBar: TOPLEFT at TOPRIGHT -10,-1, BOTTOMLEFT
  // at BOTTOMRIGHT -10,-3; hidden while the text fits.
  const extent = measured && measured.reportExtent;
  if (extent && extent > sf.h) {
    html += minimalScrollBar(sf.x + sf.w - 10, sf.y + 1, sf.h + 2, sf.h, extent);
  }
  html += frameChrome(rep.title, fx, fy, W, H);
  html += '</div>';
  return html;
}

// ---------------------------------------------------------------------------
// Scenes
// ---------------------------------------------------------------------------

function sceneHTML(id, state, scene, measured = {}) {
  let html = '';
  const fx = ORIGIN.x, fy = ORIGIN.y;
  if (scene.window) {
    const hoverRow = scene.tooltip && scene.tooltip.row ? scene.tooltip.row : null;
    const w = renderWindow(state, scene, fx, fy, { hoverRow });
    html += w.html;
    if (scene.tooltip) {
      const rg = w.geom.rows[(scene.tooltip.row || 1) - 1] || w.geom.rows[0];
      const pt = scene.tooltip.point;
      if (pt && rg) {
        // ANCHOR_NONE + SetPoint(point, row, relPoint, x, y). WoW y grows upwards.
        const rx = rg.x + (/RIGHT/.test(pt.relPoint) ? rg.w : /LEFT/.test(pt.relPoint) ? 0 : rg.w / 2);
        const ry = rg.y + (/BOTTOM/.test(pt.relPoint) ? rg.h : /TOP/.test(pt.relPoint) ? 0 : rg.h / 2);
        html += renderTooltip(scene.tooltip.lines, { point: pt.point, x: rx + pt.x, y: ry - pt.y });
      } else {
        // ANCHOR_RIGHT: tooltip BOTTOMLEFT at the owner's TOPRIGHT.
        const ax = rg ? rg.x + rg.w : fx + w.geom.W, ay = rg ? rg.y : fy;
        html += renderTooltip(scene.tooltip.lines, { point: 'BOTTOMLEFT', x: ax, y: ay });
      }
    }
    if (scene.menu) {
      const rg = w.geom.rows[(scene.menu.row || 1) - 1] || w.geom.rows[0];
      // Context menu TOPLEFT at the point that was right-clicked on the row.
      // The cursor is drawn hovering the first enabled entry (highlighted).
      const cx = rg.x + Math.round(rg.w * 0.42), cy = rg.y + Math.round(rg.h * 0.55);
      const items = (scene.menu.items || []).map((it) => Object.assign({}, it));
      const first = items.findIndex((it) => it.type === 'button' && it.enabled !== false);
      if (first >= 0) { items[first].highlight = true; items[first].id = 'menu-hover'; }
      html += renderMenu(items, { point: 'TOPLEFT', x: cx, y: cy });
      html += `<div class="ui" id="cursor-holder" data-cursor-on="menu-hover" data-frac="0.72"></div>`;
    }
  } else if (scene.settings) {
    html += renderSettings(scene.settings, fx - 120, fy);
  } else if (scene.compartment) {
    html += renderCompartment(scene.compartment, fx + 340, fy);
    if (scene.compartment.tooltip) {
      // ANCHOR_LEFT on the menu entry: tooltip BOTTOMRIGHT at the entry's TOPLEFT.
      html += renderTooltip(scene.compartment.tooltip.lines, { point: 'BOTTOMRIGHT', x: 0, y: 0 });
      html += `<div class="ui" id="cursor-holder" data-cursor-on="compartment-entry-1" data-frac="0.93"></div>`;
      html += `<div id="tt-ref" data-ref="compartment-entry-1"></div>`;
    }
  } else if (scene.chat) {
    html += renderChat(scene.chat, fx - 60, fy);
  } else if (scene.report) {
    html += renderReport(scene.report, measured);
  }
  const fontsCss = 'file://' + path.join(HERE, 'style.css').split(path.sep).join('/');
  return `<!doctype html><html><head><meta charset="utf-8"><title>${esc(id)}</title>` +
    `<link rel="stylesheet" href="${fontsCss}"></head><body><div id="stage"><div id="backdrop"></div>${html}` +
    `<div id="tag">Preview render</div></div><script>window.__SCENE__=${JSON.stringify(id)};</script></body></html>`;
}

// Runs in the page: resolves anchors, tooltip wrap widths and the crop rect.
function pageLayout(margin) {
  // Tooltip: wrapped lines may widen the tooltip up to a limit, otherwise
  // they wrap at the width of the other lines.
  for (const tt of document.querySelectorAll('.tooltip')) {
    const wraps = [...tt.querySelectorAll('.tt-wrap')];
    if (!wraps.length) continue;
    wraps.forEach((w) => { w.style.whiteSpace = 'nowrap'; w.style.display = 'none'; });
    const base = tt.getBoundingClientRect().width - 20;
    wraps.forEach((w) => { w.style.display = ''; });
    const natural = Math.max(...wraps.map((w) => w.scrollWidth));
    const width = Math.max(base, Math.min(natural, 250));
    wraps.forEach((w) => { w.style.whiteSpace = 'normal'; w.style.width = width + 'px'; });
  }
  // Nine-slice frames for tooltips are built from template children here,
  // now that their size is known.
  for (const tt of document.querySelectorAll('.tooltip')) {
    const r = tt.getBoundingClientRect();
    tt.querySelector('.tt-frame').innerHTML = window.__TT_FRAME__(r.width, r.height);
  }
  // Anchors
  for (const el of document.querySelectorAll('[data-anchor]')) {
    const ax = parseFloat(el.dataset.ax), ay = parseFloat(el.dataset.ay);
    const r = el.getBoundingClientRect();
    const p = el.dataset.anchor;
    el.style.left = (p.endsWith('RIGHT') ? ax - r.width : ax) + 'px';
    el.style.top = (p.startsWith('BOTTOM') ? ay - r.height : ay) + 'px';
  }
  // Crop rect: union of every UI element, plus a margin.
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const el of document.querySelectorAll('.ui, .ui *')) {
    let r = el.getBoundingClientRect();
    let a = { l: r.left, t: r.top, r: r.right, b: r.bottom };
    // Clip to ancestors that hide overflow.
    for (let p = el.parentElement; p && p !== document.body; p = p.parentElement) {
      if (getComputedStyle(p).overflow === 'hidden') {
        const q = p.getBoundingClientRect();
        a = { l: Math.max(a.l, q.left), t: Math.max(a.t, q.top), r: Math.min(a.r, q.right), b: Math.min(a.b, q.bottom) };
      }
    }
    if (a.r - a.l <= 0 || a.b - a.t <= 0) continue;
    x0 = Math.min(x0, a.l); y0 = Math.min(y0, a.t); x1 = Math.max(x1, a.r); y1 = Math.max(y1, a.b);
  }
  x0 = Math.floor(x0 - margin); y0 = Math.floor(y0 - margin);
  x1 = Math.ceil(x1 + margin); y1 = Math.ceil(y1 + margin);
  const bd = document.getElementById('backdrop');
  Object.assign(bd.style, { left: x0 + 'px', top: y0 + 'px', width: (x1 - x0) + 'px', height: (y1 - y0) + 'px' });
  const tag = document.getElementById('tag');
  const tr = tag.getBoundingClientRect();
  tag.style.left = (x1 - 10 - tr.width) + 'px';
  tag.style.top = (y1 - 9 - tr.height) + 'px';
  return { x: x0, y: y0, width: x1 - x0, height: y1 - y0 };
}

async function main() {
  const statePath = pickStatePath();
  const state = JSON.parse(fs.readFileSync(statePath, 'utf8'));
  fs.mkdirSync(PAGES_DIR, { recursive: true });
  fs.mkdirSync(OUT_DIR, { recursive: true });

  // Tooltip nine-slice pieces, assembled in the page once the size is known.
  const ttPieces = {};
  for (const k of Object.keys(LAYOUT_TOOLTIP)) {
    const n = LAYOUT_TOOLTIP[k][0];
    ttPieces[k] = { url: url(n), w: art(n).w, h: art(n).h };
  }

  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 2, viewport: { width: 1600, height: 1100 } });
  const ids = Object.keys(state.scenes || {});
  for (const id of ids) {
    const scene = state.scenes[id];
    const file = path.join(PAGES_DIR, id + '.html');
    const load = async (measured) => {
      fs.writeFileSync(file, sceneHTML(id, state, scene, measured));
      await page.goto('file://' + file);
      await page.evaluate(async () => {
        await document.fonts.ready;
        await Promise.all([document.fonts.load('12px Marcellus'), document.fonts.load('12px Lustria', '0123456789'),
          document.fonts.load('14px "Archivo Narrow"')]);
      });
    };
    await load({});
    // Text whose height decides a scroll bar (the report's EditBox): measure it
    // with the real fonts, then build the page again with the bar.
    const reportExtent = await page.evaluate(() => {
      const el = document.getElementById('report-text');
      return el ? el.getBoundingClientRect().height : null;
    });
    if (reportExtent) await load({ reportExtent });
    await page.evaluate((P) => {
      window.__TT_FRAME__ = function (w, h) {
        const d = (k, x, y, ww, hh, rep) => `<div style="position:absolute;left:${x}px;top:${y}px;width:${ww}px;height:${hh}px;` +
          `background:url('${P[k].url}') ${rep || 'no-repeat'};background-size:${rep === 'repeat-x' ? P[k].w + 'px ' + hh + 'px' : rep === 'repeat-y' ? ww + 'px ' + P[k].h + 'px' : '100% 100%'}"></div>`;
        const c = P.TL.w;
        return d('T', c, 0, w - 2 * c, P.T.h, 'repeat-x') + d('B', c, h - P.B.h, w - 2 * c, P.B.h, 'repeat-x') +
          d('L', 0, c, P.L.w, h - 2 * c, 'repeat-y') + d('R', w - P.R.w, c, P.R.w, h - 2 * c, 'repeat-y') +
          d('TL', 0, 0, c, c) + d('TR', w - c, 0, c, c) + d('BL', 0, h - c, c, c) + d('BR', w - c, h - c, c, c);
      };
    }, ttPieces);
    let clip = await page.evaluate(pageLayout, MARGIN);
    // Things anchored to a menu entry (the compartment tooltip, ANCHOR_LEFT:
    // BOTTOMRIGHT at the entry's TOPLEFT; the cursor) depend on where the menu
    // landed, so place them and lay out again.
    const placed = await page.evaluate((cursorUrl) => {
      let changed = false;
      const ref = document.querySelector('#tt-ref');
      const tt = document.querySelector('#tooltip');
      if (ref && tt) {
        const r = document.getElementById(ref.dataset.ref).getBoundingClientRect();
        tt.dataset.ax = r.left; tt.dataset.ay = r.top; changed = true;
      }
      const holder = document.querySelector('#cursor-holder');
      if (holder) {
        const r = document.getElementById(holder.dataset.cursorOn).getBoundingClientRect();
        const x = Math.round(r.left + r.width * parseFloat(holder.dataset.frac || '0.5')), y = Math.round(r.top + 9);
        holder.innerHTML = `<div class="tex" style="left:${x}px;top:${y}px;width:32px;height:32px;background-image:url('${cursorUrl}');z-index:50"></div>`;
        changed = true;
      }
      return changed;
    }, url('Cursor-Point'));
    if (placed) clip = await page.evaluate(pageLayout, MARGIN);
    const out = path.join(OUT_DIR, id + '.png');
    await page.screenshot({ path: out, clip });
    console.log('wrote', path.relative(ROOT, out), `${clip.width}x${clip.height}`);
  }
  await browser.close();
  console.log(`rendered ${ids.length} scenes from ${path.relative(ROOT, statePath)}`);
}

main().catch((e) => { console.error(e); process.exit(1); });
