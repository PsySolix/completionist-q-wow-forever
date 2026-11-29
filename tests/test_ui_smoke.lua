-- Smoke test for UI code paths: builds the window, renders rows, opens tooltips
-- and menus, registers settings. Widgets are permissive mocks: this catches nil
-- errors and typos in our code, not layout problems (those need the client).
local T = require("tests.lib")
local W = require("tests.wowmock")

-- Permissive object: any field is another permissive object, any call returns one.
local function P()
    return setmetatable({}, {
        __index = function(t, k) local v = P(); rawset(t, k, v); return v end,
        __call = function() return P() end,
    })
end

local function color() return { r = 1, g = 1, b = 1, GetRGB = function() return 1, 1, 1 end } end

local function widget(name)
    local w = P()
    w.scripts, w.shown, w.name = {}, false, name
    w.SetScript = function(self, k, fn) self.scripts[k] = fn end
    w.GetScript = function(self, k) return self.scripts[k] end
    w.IsShown = function(self) return self.shown end
    w.Show = function(self)
        if not self.shown then self.shown = true; if self.scripts.OnShow then self.scripts.OnShow(self) end end
    end
    w.Hide = function(self)
        if self.shown then self.shown = false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
    end
    w.SetShown = function(self, v) if v then self:Show() else self:Hide() end end
    w.GetName = function(self) return self.name end
    w.CreateFontString = function()
        local fs = P()
        fs.SetText = function(self, t) self.text = t end
        fs.GetText = function(self) return self.text end
        return fs
    end
    w.SetEnabled = function(self, v) self.enabled = v end
    return w
end

local rows = {}
local initializer

local function installUI()
    local baseCreateFrame = CreateFrame
    _G.CreateFrame = function(kind, name, parent, template)
        if not parent then return baseCreateFrame(kind) end   -- the core's event frame
        return widget(name)
    end
    _G.UIParent = widget("UIParent")
    _G.UISpecialFrames = {}
    _G.ButtonFrameTemplate_HidePortrait = function() end
    _G.CreateScrollBoxListLinearView = function()
        local v = P()
        v.SetElementInitializer = function(_, _, fn) initializer = fn end
        return v
    end
    _G.ScrollUtil = P()
    _G.ScrollBoxConstants = { RetainScrollPosition = true }
    _G.CreateDataProvider = function(items) return items end
    _G.GameTooltip = P()
    for _, fn in ipairs({ "GameTooltip_SetTitle", "GameTooltip_AddNormalLine", "GameTooltip_AddInstructionLine",
        "GameTooltip_AddDisabledLine", "GameTooltip_AddBlankLineToTooltip", "GameTooltip_Hide" }) do
        _G[fn] = function() end
    end
    _G.MenuUtil = {
        CreateContextMenu = function(owner, gen) gen(owner, P()) end,
    }
    _G.NORMAL_FONT_COLOR, _G.HIGHLIGHT_FONT_COLOR, _G.GRAY_FONT_COLOR = color(), color(), color()
    _G.GetQuestDifficultyColor = function() return color() end
    _G.C_Texture = { GetAtlasInfo = function() return {} end }
    _G.SOUNDKIT.IG_QUEST_LOG_OPEN, _G.SOUNDKIT.IG_QUEST_LOG_CLOSE = 1, 2
    _G.Settings = P()
    _G.Settings.VarType = { Boolean = "boolean", Number = "number", String = "string" }
    _G.Settings.CreateDropdown = function(_, _, optionsFn) optionsFn() end
    _G.MinimalSliderWithSteppersMixin = P()
    _G.OpenWorldMap = function() end
end

-- Renders the data provider through the captured initializer, like the ScrollBox does.
local function render(scrollBoxItems)
    rows = {}
    for i, data in ipairs(scrollBoxItems) do
        local row = widget()
        row.built = false   -- permissive mocks would otherwise report every field as set
        initializer(row, data)
        rows[i] = row
    end
end

T.describe("UI smoke", function()
    T.it("builds the window, renders stops, tooltips and menus without errors", function()
        W.reset(); W.install()
        W.maps[10] = { continent = 1, ox = 0, oy = 0, w = 1000, h = 1000, name = "Elwynn Forest" }
        _G.ShortestPathForever, _G.TomTom = nil, nil
        _G.CompletionistQDB, _G.CompletionistQCharDB = nil, nil
        installUI()
        local ns = W.loadAddon({
            "Locales/enUS.lua", "Core/Init.lua", "Data/TurnIns.lua",
            "Modules/RoutePlanner.lua", "Modules/QuestScanner.lua", "Modules/TurnInLocator.lua",
            "Modules/Waypoints.lua", "Modules/Navigator.lua",
            "UI/MainFrame.lua", "UI/Settings.lua",
        })
        W.fire("ADDON_LOADED", "CompletionistQ")
        W.player = { mapID = 10, x = 0, y = 0 }

        -- Capture what the window hands the ScrollBox.
        local lastItems
        local realCreate = _G.CreateFrame
        _G.CreateFrame = function(kind, name, parent, template)
            local w = realCreate(kind, name, parent, template)
            if template == "WowScrollBoxList" then
                w.SetDataProvider = function(_, items) lastItems = items; render(items) end
                w.ForEachFrame = function(_, fn) for _, r in ipairs(rows) do fn(r) end end
            end
            return w
        end

        ns.UI:Toggle()               -- empty state
        T.truthy(ns.UI:IsShown())
        T.eq(#lastItems, 0)

        W.log = {
            { questID = 1, title = "One", level = 5, ready = true },
            { questID = 2, title = "Two", level = 6, ready = true },
            { questID = 3, title = "Lost", level = 7, ready = true },
        }
        W.questMap[1], W.questMap[2] = 10, 10
        W.pois[10] = { { questID = 1, x = 0.2, y = 0.2 }, { questID = 2, x = 0.6, y = 0.6 } }
        ns.Navigator:Start()
        T.eq(#lastItems, 3, "two stops + one unlocated")
        T.eq(rows[3].data.kind, "unlocated")

        for _, row in ipairs(rows) do
            row.scripts.OnEnter(row)
            row.scripts.OnClick(row, "RightButton")
        end
        rows[2].scripts.OnClick(rows[2], "LeftButton")   -- go here next
        ns.Navigator:Skip()
        ns.OpenSettings()
        SlashCmdList.COMPLETIONISTQ("ready")
        SlashCmdList.COMPLETIONISTQ("bogus")
        CompletionistQ_OnAddonCompartmentEnter("CompletionistQ", P())
        ns.UI:Toggle()
        T.eq(ns.UI:IsShown(), false)
    end)
end)
