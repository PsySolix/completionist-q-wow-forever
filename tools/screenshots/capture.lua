-- Runs the real addon code against the fake WoW API (tests/wowmock.lua) and
-- records what every UI part displays, for render.js to draw.
--
--   lua5.1 tools/screenshots/capture.lua           (from the repo root)
--   python3 tools/screenshots/capture.py           (same, via lupa)
--
-- Output: tools/screenshots/build/state.json (schema: tools/screenshots/SCHEMA.md)

package.path = "./?.lua;" .. package.path
local W = require("tests.wowmock")

local OUT = "tools/screenshots/build/state.json"

local FILES = W.addonFiles()   -- exactly what the TOC loads

-------------------------------------------------------------------------------
-- JSON (arrays are tables wrapped with A{})
-------------------------------------------------------------------------------

local ARRAY = {}
local function A(t) return setmetatable(t or {}, ARRAY) end

local function encode(v, indent)
    indent = indent or ""
    local t = type(v)
    if t == "nil" then return "null" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
        return string.format("%.4f", v):gsub("0+$", ""):gsub("%.$", "")
    end
    if t == "string" then
        return '"' .. v:gsub('[%c"\\]', function(c)
            local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
            return map[c] or string.format("\\u%04x", c:byte())
        end) .. '"'
    end
    local inner = indent .. "  "
    local parts = {}
    if getmetatable(v) == ARRAY then
        if #v == 0 then return "[]" end
        for i = 1, #v do parts[i] = inner .. encode(v[i], inner) end
        return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    if #keys == 0 then return "{}" end
    for i, k in ipairs(keys) do parts[i] = inner .. encode(k) .. ": " .. encode(v[k], inner) end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

-------------------------------------------------------------------------------
-- Recording widgets
-------------------------------------------------------------------------------

-- Permissive object: unknown fields/methods are harmless no-ops.
local function P()
    return setmetatable({}, {
        __index = function(t, k) local v = P(); rawset(t, k, v); return v end,
        __call = function() return P() end,
    })
end

local COLORS = {
    NORMAL = { 1, 0.82, 0 }, HIGHLIGHT = { 1, 1, 1 }, GRAY = { 0.5, 0.5, 0.5 },
    GREEN = { 0.1, 1, 0.1 }, DISABLED = { 0.5, 0.5, 0.5 },
}
local FONT_COLORS = {
    GameFontNormal = COLORS.NORMAL, GameFontNormalLarge = COLORS.NORMAL,
    GameFontHighlight = COLORS.HIGHLIGHT, GameFontHighlightSmall = COLORS.HIGHLIGHT,
    GameFontDisable = COLORS.GRAY, GameFontDisableSmall = COLORS.GRAY,
}

local function colorObj(c)
    return { r = c[1], g = c[2], b = c[3], GetRGB = function() return c[1], c[2], c[3] end }
end

local function region(kind, template)
    local r = P()
    rawset(r, "kind", kind)
    rawset(r, "template", template)
    rawset(r, "shown", true)
    rawset(r, "alpha", 1)
    rawset(r, "points", {})
    rawset(r, "color", FONT_COLORS[template])
    r.SetText = function(self, t) rawset(self, "text", t) end
    r.GetText = function(self) return rawget(self, "text") end
    r.SetTextColor = function(self, red, g, b) rawset(self, "color", { red, g, b }) end
    r.Show = function(self) rawset(self, "shown", true) end
    r.Hide = function(self) rawset(self, "shown", false) end
    r.SetShown = function(self, v) rawset(self, "shown", not not v) end
    r.IsShown = function(self) return rawget(self, "shown") end
    r.SetAlpha = function(self, a) rawset(self, "alpha", a) end
    r.SetPoint = function(self, point, a, b, c, d)
        -- SetPoint(point, x, y) | SetPoint(point, rel, relPoint, x, y) | SetPoint(point, rel, x, y)
        local rec = { point = point }
        if type(a) == "number" then rec.x, rec.y = a, b
        elseif type(b) == "string" then rec.rel, rec.relPoint, rec.x, rec.y = a, b, c, d
        else rec.rel, rec.x, rec.y = a, b, c end
        rawget(self, "points")[point] = rec
    end
    r.SetSize = function(self, w, h) rawset(self, "w", w); rawset(self, "h", h) end
    r.SetWidth = function(self, w) rawset(self, "w", w) end
    r.SetHeight = function(self, h) rawset(self, "h", h) end
    r.GetWidth = function(self) return rawget(self, "w") or 200 end
    r.GetScale = function() return 1 end
    r.SetAtlas = function(self, a) rawset(self, "atlas", a) end
    r.SetTexture = function(self, t) rawset(self, "texture", t) end
    return r
end

local allFrames = {}

local function frameWidget(kind, name, template)
    local f = region(kind, template)
    rawset(f, "name", name)
    rawset(f, "scripts", {})
    rawset(f, "enabled", true)
    f.SetScript = function(self, k, fn) rawget(self, "scripts")[k] = fn end
    f.Show = function(self)
        if not rawget(self, "shown") then
            rawset(self, "shown", true)
            local fn = rawget(self, "scripts").OnShow
            if fn then fn(self) end
        end
    end
    f.Hide = function(self)
        if rawget(self, "shown") then
            rawset(self, "shown", false)
            local fn = rawget(self, "scripts").OnHide
            if fn then fn(self) end
        end
    end
    f.SetShown = function(self, v) if v then self:Show() else self:Hide() end end
    f.GetName = function(self) return rawget(self, "name") end
    f.SetEnabled = function(self, v) rawset(self, "enabled", not not v) end
    f.CreateFontString = function(_, _, _, tmpl) return region("FontString", tmpl) end
    f.CreateTexture = function() return region("Texture") end
    if template == "InputScrollFrameTemplate" then
        rawset(f, "EditBox", frameWidget("EditBox"))
        rawset(f, "CharCount", frameWidget("FontString"))
    end
    if template == "ButtonFrameTemplate" then
        rawset(f, "Inset", frameWidget("Frame", nil, "InsetFrameTemplate"))
        f.SetTitle = function(self, t) rawset(self, "title", t) end
    end
    if name then _G[name] = f end   -- named frames become globals, as in the client
    allFrames[#allFrames + 1] = f
    return f
end

-------------------------------------------------------------------------------
-- UI API fakes that record
-------------------------------------------------------------------------------

local rec = {}   -- per-scene recordings

local function installUI()
    local baseCreateFrame = CreateFrame
    _G.CreateFrame = function(kind, name, parent, template)
        if not parent then return baseCreateFrame(kind) end   -- the core's event frame
        local f = frameWidget(kind, name, template)
        if template == "WowScrollBoxList" then
            rec.scrollBox = f
            f.SetDataProvider = function(_, items)
                rec.rows = {}
                for i, data in ipairs(items) do
                    local row = rec.pool[i]
                    if not row then
                        row = frameWidget("Button")
                        rawset(row, "built", false)   -- permissive mocks would report it as set
                        rec.pool[i] = row
                    end
                    rec.initializer(row, data)
                    rec.rows[i] = row
                end
            end
            f.ForEachFrame = function(_, fn) for _, row in ipairs(rec.rows) do fn(row) end end
        end
        return f
    end
    _G.UIParent = frameWidget("Frame", "UIParent")
    _G.UISpecialFrames = {}
    _G.ButtonFrameTemplate_HidePortrait = function() end
    _G.CreateScrollBoxListLinearView = function(top, bottom, left, right, spacing)
        rec.view = { padTop = top, padBottom = bottom, padLeft = left, padRight = right, spacing = spacing }
        local v = P()
        v.SetElementExtent = function(_, h) rec.view.rowH = h end
        v.SetElementInitializer = function(_, _, fn) rec.initializer = fn end
        return v
    end
    _G.ScrollUtil = P()
    _G.ScrollBoxConstants = { RetainScrollPosition = true }
    _G.CreateDataProvider = function(items) return items end

    -- GameTooltip: record lines since the last SetOwner.
    local tt = P()
    tt.SetOwner = function(_, owner, anchor) rec.tooltip = { owner = owner, anchor = anchor, lines = A() } end
    tt.SetPoint = function(_, point, rel, relPoint, x, y)
        rec.tooltip.point = { point = point, relPoint = relPoint, x = x or 0, y = y or 0, relIsOwner = rel == rec.tooltip.owner }
    end
    tt.ClearAllPoints = function() end
    tt.AddLine = function(_, text, r, g, b, wrap)
        table.insert(rec.tooltip.lines, { type = "line", text = text, color = A { r or 1, g or 0.82, b or 0 }, wrap = wrap or false })
    end
    tt.Show = function() end
    _G.GameTooltip = tt
    local function line(color)
        return function(_, text, wrap)
            table.insert(rec.tooltip.lines, { type = "line", text = text, color = A(color), wrap = wrap or false })
        end
    end
    _G.GameTooltip_SetTitle = function(_, text)
        table.insert(rec.tooltip.lines, { type = "title", text = text, color = A(COLORS.HIGHLIGHT) })
    end
    _G.GameTooltip_AddNormalLine = line(COLORS.NORMAL)
    _G.GameTooltip_AddInstructionLine = line(COLORS.GREEN)
    _G.GameTooltip_AddDisabledLine = line(COLORS.DISABLED)
    _G.GameTooltip_AddBlankLineToTooltip = function() table.insert(rec.tooltip.lines, { type = "blank" }) end
    _G.GameTooltip_Hide = function() end

    _G.MenuUtil = {
        CreateContextMenu = function(owner, gen)
            local items = A()
            rec.menu = { owner = owner, items = items }
            local root = {}
            function root:CreateTitle(text) items[#items + 1] = { type = "title", text = text } end
            function root:CreateButton(text)
                local item = { type = "button", text = text, enabled = true }
                items[#items + 1] = item
                return { SetEnabled = function(_, v) item.enabled = not not v end }
            end
            gen(owner, root)
        end,
    }

    _G.NORMAL_FONT_COLOR, _G.HIGHLIGHT_FONT_COLOR = colorObj(COLORS.NORMAL), colorObj(COLORS.HIGHLIGHT)
    _G.GRAY_FONT_COLOR = colorObj(COLORS.GRAY)
    -- Blizzard's quest difficulty colours, for a level 18 character.
    _G.GetQuestDifficultyColor = function(level)
        local d = level - 18
        if d >= 5 then return colorObj({ 1, 0.1, 0.1 })
        elseif d >= 3 then return colorObj({ 1, 0.5, 0.25 })
        elseif d >= -2 then return colorObj({ 1, 0.82, 0 })
        elseif d >= -7 then return colorObj({ 0.25, 0.75, 0.25 })
        end
        return colorObj({ 0.5, 0.5, 0.5 })
    end
    _G.C_Texture = { GetAtlasInfo = function() return {} end }
    _G.SOUNDKIT.IG_QUEST_LOG_OPEN, _G.SOUNDKIT.IG_QUEST_LOG_CLOSE = 1, 2
    _G.OpenWorldMap = function() end
    _G.MinimalSliderWithSteppersMixin = { Label = { Right = "Right" } }

    -- Settings: record controls in order.
    rec.settings = A()
    local S = {}
    S.VarType = { Boolean = "boolean", Number = "number", String = "string" }
    function S.RegisterVerticalLayoutCategory(name)
        rec.settingsCategory = name
        return { GetID = function() return 1 end }
    end
    function S.RegisterAddOnSetting(_, variable, key, tbl, varType, name, default)
        return {
            variable = variable, key = key, tbl = tbl, varType = varType, name = name, default = default,
            SetValueChangedCallback = function() end,
            GetValue = function(self) return self.tbl[self.key] end,
        }
    end
    function S.RegisterProxySetting(_, variable, varType, name, default, getValue)
        return {
            variable = variable, varType = varType, name = name, default = default,
            SetValueChangedCallback = function() end,
            GetValue = function() return getValue() end,
        }
    end
    function S.CreateControlTextContainer()
        local data = A()
        return {
            Add = function(_, value, label) data[#data + 1] = A { value, label } end,
            GetData = function() return data end,
        }
    end
    function S.CreateDropdown(_, setting, optionsFn, tooltip)
        local options = optionsFn()
        local valueText
        for _, o in ipairs(options) do if o[1] == setting:GetValue() then valueText = o[2] end end
        rec.settings[#rec.settings + 1] = {
            type = "dropdown", label = setting.name, value = setting:GetValue(), valueText = valueText,
            options = options, tooltip = tooltip,
        }
    end
    function S.CreateCheckbox(_, setting, tooltip)
        rec.settings[#rec.settings + 1] = { type = "checkbox", label = setting.name, value = setting:GetValue(), tooltip = tooltip }
    end
    function S.CreateSliderOptions(min, max, step)
        local o = { min = min, max = max, step = step }
        function o:SetLabelFormatter(_, fn) self.formatter = fn end
        return o
    end
    function S.CreateSlider(_, setting, options, tooltip)
        local v = setting:GetValue()
        rec.settings[#rec.settings + 1] = {
            type = "slider", label = setting.name, min = options.min, max = options.max, step = options.step,
            value = v, valueText = options.formatter and options.formatter(v) or tostring(v), tooltip = tooltip,
        }
    end
    function S.RegisterAddOnCategory() end
    function S.OpenToCategory() end
    _G.Settings = S
end

-------------------------------------------------------------------------------
-- Scenario: a level 18 character in Westfall (Eastern Kingdoms = continent 0)
-------------------------------------------------------------------------------

local WESTFALL, ELWYNN, STORMWIND, REDRIDGE = 1436, 1429, 1453, 1433

local function world()
    -- World yards: x east, y south. Sizes roughly match the real zones.
    W.maps[WESTFALL] = { continent = 0, ox = 0, oy = 1200, w = 3500, h = 2330, name = "Westfall" }
    W.maps[ELWYNN] = { continent = 0, ox = 3000, oy = 0, w = 3470, h = 2310, name = "Elwynn Forest" }
    W.maps[STORMWIND] = { continent = 0, ox = 2600, oy = -900, w = 1737, h = 1158, name = "Stormwind City" }
    W.maps[REDRIDGE] = { continent = 0, ox = 6600, oy = 500, w = 2170, h = 1450, name = "Redridge Mountains" }
end

-- questID, title, level, ready, turn-in map, x, y (nil map = no known location)
local QUESTS = {
    { 65, "The Defias Brotherhood", 18, true, WESTFALL, 0.5672, 0.4752 },
    { 153, "Red Leather Bandanas", 15, true, WESTFALL, 0.5675, 0.4748 },
    { 36, "Westfall Stew", 12, true, WESTFALL, 0.5651, 0.3112 },
    { 151, "Poor Old Blanchy", 10, true, WESTFALL, 0.5970, 0.1940 },
    { 47, "Gold Dust Exchange", 7, true, ELWYNN, 0.4210, 0.6730 },
    { 399, "Humble Beginnings", 17, true, STORMWIND, 0.6420, 0.2060 },
    { 244, "Encroaching Gnolls", 20, true, REDRIDGE, 0.3070, 0.4420 },
    { 98, "The Legend of Stalvan", 20, true, nil },
    { 22, "Goretusk Liver Pie", 12, false, WESTFALL, 0.5750, 0.3010 },
}

local spf

local function installSPF()
    spf = { version = 2, minor = 15, subs = {}, current = nil, ended = nil }
    function spf.NavigateRoute() spf.current, spf.ended = 1, nil; return true end
    function spf.Cancel() spf.current, spf.ended = nil, "cancelled"; return true end
    function spf.CurrentStop() return spf.current end
    function spf.Ended() return spf.ended end
    function spf.Subscribe(cb) spf.subs[#spf.subs + 1] = cb; return function() end end
    _G.ShortestPathForever = { API = spf }
end

local function setup(opts)
    opts = opts or {}
    W.reset(); W.install()
    world()
    rec = { pool = {}, rows = {} }
    allFrames = {}
    _G.ShortestPathForever, _G.TomTom = nil, nil
    _G.CompletionistQDB, _G.CompletionistQCharDB = nil, nil
    installSPF()
    installUI()
    local ns = W.loadAddon(FILES)
    W.fire("ADDON_LOADED", "CompletionistQ")
    W.player = { mapID = WESTFALL, x = 0.5500, y = 0.4790 }
    if not opts.empty then
        for _, q in ipairs(QUESTS) do
            W.log[#W.log + 1] = { questID = q[1], title = q[2], level = q[3], ready = q[4] }
            if q[5] then
                W.questMap[q[1]] = q[5]
                W.pois[q[5]] = W.pois[q[5]] or {}
                table.insert(W.pois[q[5]], { questID = q[1], x = q[6], y = q[7], isQuestStart = false })
            end
        end
    end
    return ns
end

local function stopByQuest(ns, questID)
    for _, s in ipairs(ns.Navigator.route) do
        for _, e in ipairs(s.entries) do if e.questID == questID then return s end end
    end
end

-------------------------------------------------------------------------------
-- Snapshots
-------------------------------------------------------------------------------

local function rgb(c) return A { c[1], c[2], c[3] } end

local function snapshotWindow()
    local f = _G.CompletionistQFrame
    assert(f and f:IsShown(), "window not shown")
    local rows = A()
    for _, row in ipairs(rec.rows) do
        local data = row.data
        rows[#rows + 1] = {
            kind = data.kind,
            index = tostring(row.Index:GetText() or ""),
            indexVisible = row.Index:IsShown(),
            indexColor = rgb(row.Index.color or COLORS.NORMAL),
            iconVisible = row.Icon:IsShown(),
            currentVisible = row.Current:IsShown(),
            title = row.Title:GetText(),
            more = row.More:GetText() or "",
            titleColor = rgb(row.Title.color or COLORS.HIGHLIGHT),
            sub = row.Sub:GetText(),
            alpha = row.alpha,
        }
    end
    -- Empty state texts live on the Empty frame's font strings; find them by template.
    return {
        title = f.title,
        summary = f.Summary:GetText(),
        status = f.Status:GetText(),
        emptyVisible = f.Empty:IsShown(),
        emptyTitle = rec.emptyTitle, emptyBody = rec.emptyBody,
        rows = rows,
        buttons = A {
            { text = f.StartButton:GetText(), enabled = f.StartButton.enabled },
            { text = f.SkipButton:GetText(), enabled = f.SkipButton.enabled },
            { text = f.RecalcButton:GetText(), enabled = f.RecalcButton.enabled },
        },
    }
end

local function rowIndexOf(owner)
    for i, row in ipairs(rec.rows) do if row == owner then return i end end
end

local function snapshotTooltip()
    local pt = rec.tooltip.point
    return {
        row = rowIndexOf(rec.tooltip.owner), anchor = rec.tooltip.anchor, lines = rec.tooltip.lines,
        point = pt and { point = pt.point, relPoint = pt.relPoint, x = pt.x, y = pt.y } or nil,
    }
end

local function layout()
    local f = _G.CompletionistQFrame
    local inset = f.Inset.points
    local box = rec.scrollBox.points
    local row = rec.rows[1]
    local b = f.StartButton
    return {
        frameW = f.w, frameH = f.h,
        inset = { left = inset.TOPLEFT.x, top = inset.TOPLEFT.y, right = inset.BOTTOMRIGHT.x, bottom = inset.BOTTOMRIGHT.y },
        summary = { left = f.Summary.points.TOPLEFT.x, top = f.Summary.points.TOPLEFT.y },
        statusGap = -f.Status.points.TOPLEFT.y,
        list = {
            padTop = rec.view.padTop, padBottom = rec.view.padBottom, spacing = rec.view.spacing, rowH = rec.view.rowH,
            boxInset = A { box.TOPLEFT.x, box.TOPLEFT.y, box.BOTTOMRIGHT.x, box.BOTTOMRIGHT.y },
        },
        row = {
            indexLeft = row.Index.points.LEFT.x, indexW = row.Index.w, iconSize = row.Icon.w,
            titleLeft = row.Title.points.TOPLEFT.x, titleTop = row.Title.points.TOPLEFT.y,
            subGap = -row.Sub.points.TOPLEFT.y,
            right = row.Sub.points.TOPRIGHT.x,                 -- row's right padding for the sub line
            moreTop = row.More.points.TOPRIGHT.y, moreRight = row.More.points.TOPRIGHT.x,
            moreGap = -row.Title.points.TOPRIGHT.x,            -- gap between the title and the "+N more" text
        },
        buttons = {
            left = b.points.BOTTOMLEFT.x, bottom = b.points.BOTTOMLEFT.y,
            gap = f.SkipButton.points.LEFT.x, w = b.w, h = b.h,
        },
    }
end

-- The empty-state strings are set once at creation; read them from the locale.
local function emptyTexts(ns)
    rec.emptyTitle, rec.emptyBody = ns.L.EMPTY_TITLE, ns.L.EMPTY_BODY
end

-------------------------------------------------------------------------------
-- Scenes
-------------------------------------------------------------------------------

local state = { scenes = {} }

local function readToc()
    local toc = { }
    for line in io.lines("CompletionistQ.toc") do
        local k, v = line:match("^## ([%w%-]+):%s*(.-)%s*$")
        if k == "Title" then toc.title = v
        elseif k == "IconTexture" then toc.icon = v
        elseif k == "Category" then toc.category = v end
    end
    return toc
end
state.toc = readToc()

-- Route in progress, one stop skipped, one quest without a location.
do
    local ns = setup()
    ns.UI:Show()
    ns.Navigator:Start()
    ns.Navigator:Skip(stopByQuest(ns, 244))
    emptyTexts(ns)
    state.layout = layout()
    state.scenes["window-route"] = {
        caption = "Route in progress: current stop highlighted, two quests at one NPC, a skipped stop, and a quest with no known location.",
        window = snapshotWindow(),
    }

    -- Tooltip over the current (shared) stop.
    local row1 = rec.rows[1]
    row1.scripts.OnEnter(row1)
    state.scenes["tooltip-stop"] = {
        caption = "Hovering a stop: every quest handed in there, with level colours, the location and where it came from.",
        window = snapshotWindow(),
        tooltip = snapshotTooltip(),
    }

    -- Context menu on a later stop.
    local row3 = rec.rows[3]
    row3.scripts.OnClick(row3, "RightButton")
    state.scenes["menu-stop"] = {
        caption = "Right-click a stop: go there next, skip it, or show it on the map.",
        window = snapshotWindow(),
        menu = { row = 3, items = rec.menu.items },
    }
end

-- Before starting: a preview of the planned order.
do
    local ns = setup()
    ns.UI:Show()
    emptyTexts(ns)
    state.scenes["window-preview"] = {
        caption = "Before starting: the planned order, ready to go.",
        window = snapshotWindow(),
    }
end

-- Nothing to turn in.
do
    local ns = setup({ empty = true })
    ns.UI:Show()
    emptyTexts(ns)
    state.scenes["window-empty"] = {
        caption = "Nothing ready to turn in.",
        window = snapshotWindow(),
    }
end

-- Guidance cleared from Shortest Path Forever's own tracker.
do
    local ns = setup()
    ns.UI:Show()
    ns.Navigator:Start()
    spf.current, spf.ended = nil, "cleared"
    for _, cb in ipairs(spf.subs) do cb({ ended = true }) end
    emptyTexts(ns)
    state.scenes["window-lost"] = {
        caption = "Guidance was cleared in Shortest Path Forever: the route is kept and Start resumes it.",
        window = snapshotWindow(),
    }
end

-- Every remaining stop skipped.
do
    local ns = setup()
    ns.UI:Show()
    ns.Navigator:Start()
    while ns.Navigator:Current() do ns.Navigator:Skip() end
    emptyTexts(ns)
    state.scenes["window-skipped"] = {
        caption = "Everything left is skipped: the window says so, and Recalculate (or Start) brings the stops back.",
        window = snapshotWindow(),
    }
end

-- Shortest Path Forever refuses the route.
do
    local ns = setup()
    ns.UI:Show()
    spf.NavigateRoute = function() return false end
    ns.Navigator:Start()
    emptyTexts(ns)
    state.scenes["window-refused"] = {
        caption = "Shortest Path Forever did not accept the route (for example, Journeys are switched off in its settings).",
        window = snapshotWindow(),
    }
end

-- /cq report: the bug-report window.
do
    local ns = setup()
    ns.Navigator:Start()
    ns.UI:ShowReport()
    local f = _G.CompletionistQReportFrame
    assert(f and f:IsShown(), "report window not shown")
    state.scenes["report"] = {
        caption = "/cq report: a selectable snapshot to paste into a bug report. No character name.",
        report = {
            title = f.title, hint = f.Hint:GetText(), text = f.Box:GetText(),
            width = f.w, height = f.h,
        },
    }
end

-- Settings panel.
do
    local ns = setup()
    state.scenes["settings"] = {
        caption = "Options > AddOns > Completionist Q.",
        settings = { category = rec.settingsCategory, controls = rec.settings },
    }
    local _ = ns
end

-- Minimap addon compartment entry and tooltip.
do
    setup()
    CompletionistQ_OnAddonCompartmentEnter("CompletionistQ", frameWidget("Button"))
    state.scenes["compartment"] = {
        caption = "Minimap addon drawer: ready count at a glance; click to toggle, right-click for settings.",
        compartment = {
            entries = A { { text = state.toc.title, icon = state.toc.icon } },
            tooltip = { lines = rec.tooltip.lines },
        },
    }
end

-- Chat output: /cq ready, then a route start and the first turn-ins.
do
    local ns = setup()
    SlashCmdList.COMPLETIONISTQ("ready")
    ns.Navigator:Start()
    for _, id in ipairs({ 65, 153 }) do
        for i, e in ipairs(W.log) do if e.questID == id then table.remove(W.log, i); break end end
        W.fire("QUEST_TURNED_IN", id)
    end
    local lines = A()
    for _, l in ipairs(W.chat) do lines[#lines + 1] = l end
    state.scenes["chat"] = {
        caption = "Chat: /cq ready lists each quest with its turn-in location and source; the route announces each next stop.",
        chat = { lines = lines },
    }
end

os.execute("mkdir -p tools/screenshots/build")
local fh = assert(io.open(OUT, "w"))
fh:write(encode(state), "\n")
fh:close()
print("wrote " .. OUT)
