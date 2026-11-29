-- Smoke test for the UI code: builds the windows, renders rows, opens tooltips,
-- menus and settings. Widgets are STRICT fakes: reading a CamelCase member the fake
-- does not define is an error, so a misspelled method (SetTxet) fails here instead of
-- passing vacuously. Real existence of each method is checked separately against
-- Blizzard's source (tools/verify_api.py, tests/test_api_manifest.lua). Layout and
-- looks still need the client.
local T = require("tests.lib")
local W = require("tests.wowmock")

-------------------------------------------------------------------------------
-- Strict widget fake
-------------------------------------------------------------------------------

local methods = {}

local function newWidget(name, template)
    local w = { _scripts = {}, _hooks = {}, _points = {}, _scale = 1, _shown = false, _name = name }
    return setmetatable(w, {
        __index = function(_, key)
            local m = methods[key]
            if m then return m end
            -- Our own fields (lowercase) may legitimately be unset; Blizzard-style
            -- CamelCase members must be known.
            if type(key) == "string" and key:match("^%u") then
                error(("unknown widget member '%s'"):format(key), 2)
            end
            return nil
        end,
    })
end

local noop = function() end
for _, n in ipairs({
    "ClearAllPoints", "SetFrameStrata", "SetToplevel", "SetClampedToScreen", "SetMovable", "EnableMouse",
    "RegisterForDrag", "SetUserPlaced", "StartMoving", "StopMovingOrSizing", "SetJustifyH", "SetWordWrap",
    "SetColorTexture", "SetAllPoints", "SetAtlas", "RegisterForClicks", "SetFontObject",
    "SetAutoFocus", "SetFocus", "HighlightText", "SetCursorPosition", "SetTitle",
    "SetFrameLevel", "SetHighlightTexture", "LockHighlight", "UnlockHighlight",
}) do methods[n] = noop end

function methods.SetPoint(self, point, a, b, c, d)
    local rec = { point = point }
    if type(a) == "number" then rec.x, rec.y = a, b
    elseif type(b) == "string" then rec.rel, rec.relPoint, rec.x, rec.y = a, b, c, d
    else rec.rel, rec.x, rec.y = a, b, c end
    self._points[point] = rec
end
function methods.SetSize(self, w, h) self._w, self._h = w, h end
function methods.SetWidth(self, w) self._w = w end
function methods.SetHeight(self, h) self._h = h end
function methods.GetWidth(self) return self._w or 200 end
function methods.GetHeight(self) return self._h or 200 end
function methods.SetTexture(self, t) self._texture = t end
function methods.SetTexCoord(self, ...) self._texCoord = { ... } end
function methods.AddMaskTexture(self, mask) self._mask = mask end
function methods.GetEffectiveScale(self) return self._scale end
function methods.GetCenter(self) return self._cx, self._cy end
function methods.SetText(self, t) self._text = t end
function methods.GetText(self) return self._text end
function methods.SetTextColor(self, r, g, b) self._color = { r, g, b } end
function methods.SetAlpha(self, a) self._alpha = a end
function methods.SetEnabled(self, v) self._enabled = not not v end
function methods.SetScript(self, k, fn) self._scripts[k] = fn end
function methods.GetScript(self, k) return self._scripts[k] end
function methods.HookScript(self, k, fn)
    self._hooks[k] = self._hooks[k] or {}
    table.insert(self._hooks[k], fn)
end
function methods.IsShown(self) return self._shown end
function methods.Show(self)
    if not self._shown then
        self._shown = true
        if self._scripts.OnShow then self._scripts.OnShow(self) end
    end
end
function methods.Hide(self)
    if self._shown then
        self._shown = false
        if self._scripts.OnHide then self._scripts.OnHide(self) end
    end
end
function methods.SetShown(self, v) if v then self:Show() else self:Hide() end end
function methods.GetName(self) return self._name end
function methods.SetScale(self, s) self._scale = s end
function methods.GetScale(self) return self._scale end
-- Anchored TOPLEFT to UIParent's BOTTOMLEFT, the offsets are the frame's own units (as in the client).
function methods.GetLeft(self)
    local p = self._points.TOPLEFT
    return p and p.rel == _G.UIParent and p.x or 700
end
function methods.GetTop(self)
    local p = self._points.TOPLEFT
    return p and p.rel == _G.UIParent and p.y or 500
end
function methods.CreateFontString() return newWidget() end
function methods.CreateTexture() return newWidget() end
function methods.CreateMaskTexture() return newWidget() end

-- Fire a hooked or set script, the way the client runs them.
local function runScript(w, name, ...)
    if w._scripts[name] then w._scripts[name](w, ...) end
    for _, fn in ipairs(w._hooks[name] or {}) do fn(w, ...) end
end

-------------------------------------------------------------------------------
-- Environment
-------------------------------------------------------------------------------

local pool, rows, initializer, lastItems, tooltipLines, tooltipAnchor, proxies

local function strictTable(name, members)
    return setmetatable(members, {
        __index = function(_, k) error(("unknown member %s.%s"):format(name, tostring(k)), 2) end,
    })
end

local function color() return { r = 1, g = 1, b = 1, GetRGB = function() return 1, 1, 1 end } end

local function installUI()
    local baseCreateFrame = CreateFrame
    _G.UIParent = newWidget("UIParent")
    _G.CreateFrame = function(_, name, parent, template)
        if not parent then return baseCreateFrame() end   -- the core's event frame
        local w = newWidget(name, template)
        w._parent = parent
        if name then _G[name] = w end
        if template == "ButtonFrameTemplate" then w.Inset = newWidget() end
        if template == "InputScrollFrameTemplate" then
            w.EditBox, w.CharCount = newWidget(), newWidget()
        end
        if template == "WowScrollBoxList" then
            w.SetDataProvider = function(_, items)
                lastItems = items
                rows = {}
                for i, data in ipairs(items) do
                    pool[i] = pool[i] or newWidget()   -- pooled frames are reused
                    initializer(pool[i], data)
                    rows[i] = pool[i]
                end
            end
            w.ForEachFrame = function(_, fn) for _, r in ipairs(rows) do fn(r) end end
        end
        return w
    end
    _G.UISpecialFrames = {}
    _G.ButtonFrameTemplate_HidePortrait = noop
    _G.CreateScrollBoxListLinearView = function()
        local v = newWidget()
        v.SetElementExtent = noop
        v.SetElementInitializer = function(_, _, fn) initializer = fn end
        return v
    end
    _G.ScrollUtil = strictTable("ScrollUtil", {
        InitScrollBoxListWithScrollBar = noop, AddManagedScrollBarVisibilityBehavior = noop,
    })
    _G.ScrollBoxConstants = strictTable("ScrollBoxConstants", { RetainScrollPosition = true })
    _G.CreateDataProvider = function(items) return items end

    _G.GameTooltip = strictTable("GameTooltip", {
        SetOwner = function(_, owner, anchor) tooltipLines, tooltipAnchor = {}, { owner = owner, anchor = anchor } end,
        SetPoint = noop,
        AddLine = function(_, text) tooltipLines[#tooltipLines + 1] = text end,
        Show = noop,
    })
    for _, fn in ipairs({ "GameTooltip_SetTitle", "GameTooltip_AddNormalLine", "GameTooltip_AddInstructionLine",
        "GameTooltip_AddDisabledLine", "GameTooltip_AddBlankLineToTooltip", "GameTooltip_Hide" }) do
        _G[fn] = function(_, text) if text then tooltipLines[#tooltipLines + 1] = text end end
    end

    _G.MenuUtil = strictTable("MenuUtil", {
        CreateContextMenu = function(owner, gen)
            local menu = { titles = {}, buttons = {} }
            _G.lastMenu = menu
            gen(owner, strictTable("menu", {
                CreateTitle = function(_, text) menu.titles[#menu.titles + 1] = text end,
                CreateButton = function(_, text, fn)
                    menu.buttons[#menu.buttons + 1] = { text = text, fn = fn }
                    return strictTable("button", { SetEnabled = noop })
                end,
            }))
        end,
    })

    _G.NORMAL_FONT_COLOR, _G.HIGHLIGHT_FONT_COLOR, _G.GRAY_FONT_COLOR = color(), color(), color()
    _G.GetQuestDifficultyColor = function() return color() end
    _G.C_Texture = { GetAtlasInfo = function() return {} end }
    _G.SOUNDKIT.IG_QUEST_LOG_OPEN, _G.SOUNDKIT.IG_QUEST_LOG_CLOSE = 1, 2
    _G.OpenWorldMap = noop
    _G.MinimalSliderWithSteppersMixin = strictTable("MinimalSliderWithSteppersMixin", { Label = { Right = "Right" } })

    local function setting(_, _, key, tbl)
        return { key = key, tbl = tbl, SetValueChangedCallback = noop, GetValue = function(self) return self.tbl[self.key] end }
    end
    _G.Settings = strictTable("Settings", {
        VarType = { Boolean = "b", Number = "n", String = "s" },
        RegisterVerticalLayoutCategory = function() return { GetID = function() return 1 end } end,
        RegisterAddOnSetting = function(cat, variable, key, tbl) return setting(cat, variable, key, tbl) end,
        RegisterProxySetting = function(_, variable, _, _, _, getter, setter)
            proxies[variable] = { GetValue = function() return getter() end, SetValue = function(_, v) setter(v) end }
            return proxies[variable]
        end,
        CreateControlTextContainer = function()
            local data = {}
            return { Add = function(_, v, l) data[#data + 1] = { v, l } end, GetData = function() return data end }
        end,
        CreateDropdown = function(_, _, optionsFn) optionsFn() end,
        CreateCheckbox = noop,
        CreateSliderOptions = function() return { SetLabelFormatter = function(_, _, fn) fn(1) end } end,
        CreateSlider = noop,
        RegisterAddOnCategory = noop,
        OpenToCategory = function() _G.settingsOpened = true end,
    })
    _G.C_Timer.NewTicker = function() return { Cancel = noop } end

    -- The minimap: 140 wide, centred at (500, 400) in its own units, effective scale 2.
    _G.Minimap = newWidget("Minimap")
    _G.Minimap._w, _G.Minimap._h, _G.Minimap._cx, _G.Minimap._cy, _G.Minimap._scale = 140, 140, 500, 400, 2
    _G.GetCursorPosition = function() return 0, 0 end
    _G.GetMinimapShape = nil   -- set by square-minimap addons only
end

local FILES = W.addonFiles()   -- exactly what the TOC loads

-- savedDB: CompletionistQDB as the saved variables left it (nil: a first login).
local function setup(savedDB)
    W.reset(); W.install()
    W.maps[10] = { continent = 1, ox = 0, oy = 0, w = 1000, h = 1000, name = "Elwynn Forest" }
    _G.ShortestPathForever, _G.TomTom, _G.LibQuestieDB, _G.Questie = nil, nil, nil, nil
    _G.CompletionistQDB, _G.CompletionistQCharDB = savedDB, nil
    _G.CompletionistQMinimapButton = nil
    pool, rows, lastItems, tooltipLines, tooltipAnchor, proxies = {}, {}, nil, {}, nil, {}
    installUI()
    local ns = W.loadAddon(FILES)
    W.fire("ADDON_LOADED", "CompletionistQ")
    W.player = { mapID = 10, x = 0, y = 0 }
    return ns
end

local function log(id, title, ready, mapID, x, y)
    W.log[#W.log + 1] = { questID = id, title = title, level = 5, ready = ready }
    if mapID then
        W.questMap[id] = mapID
        W.pois[mapID] = W.pois[mapID] or {}
        table.insert(W.pois[mapID], { questID = id, x = x, y = y, isQuestStart = false })
    end
end

-------------------------------------------------------------------------------
-- Tests
-------------------------------------------------------------------------------

T.describe("UI smoke (strict widgets)", function()
    T.it("builds the window and renders stops, tooltips, menus and click paths", function()
        local ns = setup()
        ns.UI:Toggle()                                   -- empty state
        T.truthy(ns.UI:IsShown())
        T.eq(#lastItems, 0)

        log(1, "One", true, 10, 0.2, 0.2)
        log(2, "Two", true, 10, 0.2001, 0.2)             -- same NPC as One
        log(3, "Three", true, 10, 0.6, 0.6)
        log(4, "Lost", true)                             -- no location
        ns.Navigator:Start()
        T.eq(#lastItems, 3, "two stops + one unlocated")
        T.eq(rows[1].More:GetText(), "+1 more", "the count is its own text")
        T.truthy(not rows[1].Title:GetText():find("|c", 1, true), "title is plain text")
        T.eq(rows[2].More:GetText(), "")

        for _, row in ipairs(rows) do
            runScript(row, "OnEnter")
            runScript(row, "OnClick", "RightButton")
        end
        T.eq(#_G.lastMenu.buttons >= 1, true)
        runScript(rows[2], "OnClick", "LeftButton")      -- go here next
        ns.Navigator:Skip()
        ns.OpenSettings()
        T.truthy(_G.settingsOpened)
        SlashCmdList.COMPLETIONISTQ("ready")
        SlashCmdList.COMPLETIONISTQ("bogus")
        SlashCmdList.COMPLETIONISTQ("version")
        CompletionistQ_OnAddonCompartmentEnter("CompletionistQ", newWidget())
        ns.UI:Toggle()
        T.eq(ns.UI:IsShown(), false)
    end)

    T.it("says what happened when every stop is skipped, and Start takes them back", function()
        local ns = setup()
        log(1, "Only", true, 10, 0.3, 0.3)
        ns.UI:Toggle()
        ns.Navigator:Start()
        ns.Navigator:Skip()
        T.eq(ns.Navigator.status, "skipped")
        T.truthy(_G.CompletionistQFrame.Status:GetText():find("skipped", 1, true))
        T.truthy(_G.CompletionistQFrame.StartButton._enabled ~= false)
        -- With nothing running, clicking the skipped row starts the route at it.
        ns.Navigator:Stop()
        runScript(rows[1], "OnClick", "LeftButton")
        T.eq(ns.Navigator.active, true)
        T.eq(ns.Navigator.status, "guiding")
    end)

    T.it("keeps the window's top-left in place when the scale changes", function()
        local ns = setup()
        ns.UI:Toggle()
        local frame = _G.CompletionistQFrame
        frame:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", 300, 700)   -- as after restorePosition()
        ns.db.scale = 1.5
        ns.UI:ApplyScale()
        T.eq(frame:GetScale(), 1.5)
        -- Parent units = own offset x scale: unchanged position.
        T.near(frame:GetLeft() * frame:GetScale(), 300, 1e-6)
        T.near(frame:GetTop() * frame:GetScale(), 700, 1e-6)
        T.near(ns.db.pos.x, 300, 1e-6)
    end)

    T.it("ignores a damaged saved position instead of erroring", function()
        local ns = setup()
        ns.db.pos = { x = "left", y = {} }
        ns.UI:Toggle()
        T.truthy(ns.UI:IsShown())
    end)

    T.it("opens the report window with the report text, selectable but not editable", function()
        local ns = setup()
        log(1, "One", true, 10, 0.2, 0.2)
        ns.UI:ShowReport()
        local frame = _G.CompletionistQReportFrame
        T.truthy(frame:IsShown())
        local box = frame.Box
        T.truthy(box:GetText():find("Completionist Q", 1, true))
        T.truthy(box:GetText():find("One (1)", 1, true))
        -- Typing is undone by the OnTextChanged hook.
        box:SetText("typed over")
        runScript(box, "OnTextChanged", true)
        T.truthy(box:GetText():find("Completionist Q", 1, true))
        ns.UI:ShowReport()                               -- again while shown: refreshes
        T.truthy(frame:IsShown())
    end)

    T.it("refuses to open settings in combat and says why", function()
        local ns = setup()
        W.inCombat = true
        _G.settingsOpened = nil
        ns.OpenSettings()
        T.eq(_G.settingsOpened, nil)
        local said = false
        for _, line in ipairs(W.chat) do if line:find("combat", 1, true) then said = true end end
        T.truthy(said)
    end)

    T.it("minimap button: built at login on the minimap's edge, with a copy of the default settings", function()
        local ns = setup()
        T.truthy(ns.db.minimap ~= ns.defaults.minimap, "the saved table is a copy, not the defaults themselves")
        T.eq(_G.CompletionistQMinimapButton, nil, "nothing before login")
        W.fire("PLAYER_LOGIN")
        local b = _G.CompletionistQMinimapButton
        T.truthy(b and b:IsShown())
        T.eq(b._parent, _G.Minimap)
        local p = b._points.CENTER
        T.eq(p.rel, _G.Minimap)
        T.eq(p.relPoint, "CENTER")
        -- The default 200 degrees, on a circle 5 outside the 140-wide minimap.
        T.near(p.x, 75 * math.cos(math.rad(200)), 1e-9)
        T.near(p.y, 75 * math.sin(math.rad(200)), 1e-9)
        T.eq(ns.defaults.minimap.angle, 200, "dragging never edits the defaults")
    end)

    T.it("minimap button: placed by angle on round, square and corner-shaped minimaps", function()
        local function placed(angle, shape)
            setup({ minimap = { angle = angle } })
            if shape then _G.GetMinimapShape = function() return shape end end
            W.fire("PLAYER_LOGIN")
            local p = _G.CompletionistQMinimapButton._points.CENTER
            return p.x, p.y
        end
        local function at(angle, shape, x, y)
            local px, py = placed(angle, shape)
            local where = ("%s at %s"):format(shape or "round", tostring(angle))
            T.near(px, x, 1e-6, where .. " x")
            T.near(py, y, 1e-6, where .. " y")
        end
        local diag = math.sqrt(2 * 75 * 75) - 10   -- a square corner: out along the diagonal, 10 in
        local c45 = math.cos(math.rad(45))
        at(0, nil, 75, 0)
        at(90, nil, 0, 75)
        at(45, nil, 75 * c45, 75 * c45)
        at(180, "ROUND", -75, 0)
        at(0, "SQUARE", 75, 0)
        at(90, "SQUARE", 0, 75)
        at(45, "SQUARE", diag * c45, diag * c45)
        at(30, "SQUARE", 75, diag * 0.5)                   -- clamped onto the right edge
        at(225, "SQUARE", -diag * c45, -diag * c45)
        at(135, "CORNER-TOPLEFT", -75 * c45, 75 * c45)     -- the round corner
        at(45, "CORNER-TOPLEFT", diag * c45, diag * c45)   -- a square one
        at(90, "SOMETHING-NEW", 0, 75)                     -- an unknown shape counts as round
        at("east", nil, 75 * math.cos(math.rad(200)), 75 * math.sin(math.rad(200)))   -- damaged: the default
        T.eq(CompletionistQDB.minimap.hide, false, "a key missing from the saved table is filled in")
    end)

    T.it("minimap button: dragging follows the cursor around the edge and saves the angle on drop", function()
        local ns = setup()
        W.fire("PLAYER_LOGIN")
        local b = _G.CompletionistQMinimapButton
        T.eq(b._scripts.OnUpdate, nil, "no OnUpdate while idle")
        runScript(b, "OnDragStart")
        T.truthy(b._scripts.OnUpdate, "follows the cursor while dragging")
        -- Cursor pixels / effective scale 2 = (500, 500): straight above the centre (500, 400).
        _G.GetCursorPosition = function() return 1000, 1000 end
        runScript(b, "OnUpdate", 0.016)
        T.near(b._points.CENTER.x, 0, 1e-9)
        T.near(b._points.CENTER.y, 75, 1e-9)
        T.eq(ns.db.minimap.angle, 200, "saved on drop, not every frame")
        -- Down and left of the centre: atan2 says -135, saved as 225.
        _G.GetCursorPosition = function() return 800, 600 end
        runScript(b, "OnUpdate", 0.016)
        runScript(b, "OnDragStop")
        T.near(ns.db.minimap.angle, 225, 1e-9)
        T.eq(b._scripts.OnUpdate, nil, "the OnUpdate goes with the drag")
        -- After a reload the button comes back where it was dropped.
        setup(CompletionistQDB)
        W.fire("PLAYER_LOGIN")
        local p = _G.CompletionistQMinimapButton._points.CENTER
        T.near(p.x, 75 * math.cos(math.rad(225)), 1e-9)
        T.near(p.y, 75 * math.sin(math.rad(225)), 1e-9)
    end)

    T.it("minimap button: clicks and tooltip match the addon drawer entry, plus a drag hint", function()
        local ns = setup()
        log(1, "One", true, 10, 0.2, 0.2)
        W.fire("PLAYER_LOGIN")
        local b = _G.CompletionistQMinimapButton
        runScript(b, "OnClick", "LeftButton")
        T.truthy(ns.UI:IsShown(), "left-click opens the window")
        runScript(b, "OnClick", "LeftButton")
        T.eq(ns.UI:IsShown(), false, "and closes it")
        _G.settingsOpened = nil
        runScript(b, "OnClick", "RightButton")
        T.truthy(_G.settingsOpened, "right-click opens settings")

        runScript(b, "OnEnter")
        T.eq(tooltipAnchor.owner, b)
        T.eq(tooltipAnchor.anchor, "ANCHOR_LEFT")
        T.eq(tooltipLines[1], "Completionist Q")
        T.truthy(tooltipLines[2]:find("ready to turn in", 1, true))
        T.truthy(tooltipLines[3]:find("Right-click", 1, true))
        T.truthy(tooltipLines[4]:find("Drag", 1, true))
        local drawerEntry = newWidget()
        CompletionistQ_OnAddonCompartmentEnter("CompletionistQ", drawerEntry)
        T.eq(tooltipAnchor.owner, drawerEntry)
        T.eq(#tooltipLines, 3, "the drawer entry has no drag hint")

        runScript(b, "OnDragStart")
        tooltipAnchor = nil
        runScript(b, "OnEnter")
        T.eq(tooltipAnchor, nil, "no tooltip while dragging")
        runScript(b, "OnDragStop")
        runScript(b, "OnMouseDown")
        runScript(b, "OnMouseUp")
    end)

    T.it("minimap button: the setting and /cq minimap hide and show it at once", function()
        local ns = setup()
        W.fire("PLAYER_LOGIN")
        local b = _G.CompletionistQMinimapButton
        local setting = proxies.CompletionistQ_minimapButton
        T.eq(setting:GetValue(), true)
        setting:SetValue(false)
        T.eq(b:IsShown(), false)
        T.eq(ns.db.minimap.hide, true)
        T.eq(setting:GetValue(), false)
        SlashCmdList.COMPLETIONISTQ("minimap")
        T.eq(b:IsShown(), true)
        T.truthy(W.chat[#W.chat]:find("shown", 1, true))
        SlashCmdList.COMPLETIONISTQ("minimap")
        T.eq(b:IsShown(), false)
        T.truthy(W.chat[#W.chat]:find("hidden", 1, true))
        T.eq(setting:GetValue(), false, "the setting reads what the slash command did")

        -- Hidden at login: not built until it is asked for.
        setup({ minimap = { hide = true, angle = 90 } })
        W.fire("PLAYER_LOGIN")
        T.eq(_G.CompletionistQMinimapButton, nil)
        SlashCmdList.COMPLETIONISTQ("minimap")
        b = _G.CompletionistQMinimapButton
        T.truthy(b and b:IsShown())
        T.near(b._points.CENTER.y, 75, 1e-9)
    end)
end)
