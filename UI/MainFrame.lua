-- Main window: the ordered list of stops plus Start / Skip / Recalculate.
--
-- Native look: ButtonFrameTemplate (portrait hidden), WowScrollBoxList with a
-- MinimalScrollBar, UIPanelButtonTemplate buttons, MenuUtil context menus.
-- Performance: created on first open; rows are pooled by the ScrollBox and set
-- their scripts once; nothing runs while the window is hidden; the only timer
-- is a 1 s distance ticker that exists only while the window is open and a
-- route is running.

local _, ns = ...
local L = ns.L

local UI = {}
ns.UI = UI

local Nav = ns.Navigator

local WIDTH, HEIGHT = 340, 440
local ROW_HEIGHT = 40
local INSET_LEFT = 9      -- Blizzard moves the inset to x=9 when ButtonFrameTemplate hides its portrait
local INSET_RIGHT = 6     -- inset's right edge, from the frame's right
local LIST_GUTTER = 20    -- room for the scroll bar, right of the rows
local TOOLTIP_GAP = 4
local TURNIN_ATLAS = "QuestTurnin"

local frame, scrollBox, ticker
local hasTurninAtlas

-------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------

local function zoneLine(stop, liveDistance)
    local zone = ns.GetMapName(stop.zoneID or stop.mapID)
    local dist = liveDistance or stop.leg
    if stop.skipped then
        return L.JOIN:format(L.SKIPPED, zone)
    elseif dist then
        return L.JOIN:format(zone, ns.FormatDistance(dist))
    elseif Nav.start and stop.continent ~= Nav.start.continent then
        return L.JOIN:format(zone, L.OTHER_CONTINENT)
    end
    return zone
end

local function difficultyColor(level)
    if level and GetQuestDifficultyColor then
        local c = GetQuestDifficultyColor(level)
        if c then return c end
    end
    return NORMAL_FONT_COLOR
end

local SOURCE_TEXT = {
    poi = L.SOURCE_POI, questiedb = L.SOURCE_QDB, db = L.SOURCE_DB, start = L.SOURCE_START,
    waypoint = L.SOURCE_WAYPOINT,
}

-------------------------------------------------------------------------------
-- Rows (scripts are shared functions, set once per pooled frame)
-------------------------------------------------------------------------------

local function Row_OnEnter(row)
    local data = row.data
    -- Beside the window, level with the row. Rows end inside the frame (inset +
    -- scroll bar gutter), so ANCHOR_RIGHT would cover the title bar and close button.
    GameTooltip:SetOwner(row, "ANCHOR_NONE")
    GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", INSET_RIGHT + LIST_GUTTER + TOOLTIP_GAP, 0)
    if data.kind == "unlocated" then
        GameTooltip_SetTitle(GameTooltip, data.quest.title or "?")
        GameTooltip_AddNormalLine(GameTooltip, L.UNLOCATED_HINT, true)
        GameTooltip:Show()
        return
    end
    local stop = data.stop
    GameTooltip_SetTitle(GameTooltip, ns.GetMapName(stop.mapID) ..
        ("  |cff9d9d9d%.1f, %.1f|r"):format(stop.mapX * 100, stop.mapY * 100))
    for _, e in ipairs(stop.entries) do
        local c = difficultyColor(e.level)
        GameTooltip:AddLine(("[%d] %s"):format(e.level or 0, e.title or "?"), c.r, c.g, c.b)
    end
    if SOURCE_TEXT[stop.source] then
        GameTooltip_AddBlankLineToTooltip(GameTooltip)
        GameTooltip_AddDisabledLine(GameTooltip, SOURCE_TEXT[stop.source], true)
    end
    GameTooltip_AddInstructionLine(GameTooltip, L.CLICK_HINT)
    GameTooltip:Show()
end

local function OpenMenu(row)
    local stop = row.data.stop
    MenuUtil.CreateContextMenu(row, function(_, root)
        root:CreateTitle(stop.title)
        if stop ~= Nav:Current() then
            root:CreateButton(L.MENU_GO_NEXT, function() Nav:GoNext(stop) end)
        end
        if stop.skipped then
            root:CreateButton(L.MENU_UNSKIP, function() Nav:Unskip(stop) end)
        else
            root:CreateButton(L.MENU_SKIP, function() Nav:Skip(stop) end)
        end
        if OpenWorldMap then
            local showMap = root:CreateButton(L.MENU_SHOW_MAP, function() OpenWorldMap(stop.mapID) end)
            if InCombatLockdown() then showMap:SetEnabled(false) end
        end
    end)
end

local function Row_OnClick(row, button)
    if row.data.kind ~= "stop" then return end
    if button == "RightButton" then
        OpenMenu(row)
    elseif not Nav.active then
        Nav:Start(row.data.stop.key)
    elseif row.data.stop ~= Nav:Current() then
        Nav:GoNext(row.data.stop)
    end
end

local function Row_Build(row)
    row:SetHeight(ROW_HEIGHT)

    row.Current = row:CreateTexture(nil, "BACKGROUND")
    row.Current:SetAllPoints()
    row.Current:SetColorTexture(1, 0.82, 0, 0.07)

    row.Accent = row:CreateTexture(nil, "ARTWORK")
    row.Accent:SetPoint("TOPLEFT", 0, -3)
    row.Accent:SetPoint("BOTTOMLEFT", 0, 3)
    row.Accent:SetWidth(2)
    row.Accent:SetColorTexture(1, 0.82, 0, 0.9)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.06)

    row.Index = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.Index:SetPoint("LEFT", 6, 0)
    row.Index:SetWidth(22)
    row.Index:SetJustifyH("CENTER")

    row.Icon = row:CreateTexture(nil, "OVERLAY")
    row.Icon:SetSize(18, 18)
    row.Icon:SetPoint("CENTER", row.Index, "CENTER")
    if hasTurninAtlas then
        row.Icon:SetAtlas(TURNIN_ATLAS)
    else
        row.Icon:SetTexture("Interface\\GossipFrame\\ActiveQuestIcon")
    end

    -- "+N more" sits at the right, so a long title truncates before the count does.
    row.More = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.More:SetPoint("TOPRIGHT", -8, -9)
    row.More:SetJustifyH("RIGHT")

    row.Title = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.Title:SetPoint("TOPLEFT", 36, -7)
    row.Title:SetPoint("TOPRIGHT", row.More, "TOPLEFT", -6, 0)
    row.Title:SetJustifyH("LEFT")
    row.Title:SetWordWrap(false)

    row.Sub = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.Sub:SetPoint("TOPLEFT", row.Title, "BOTTOMLEFT", 0, -3)
    row.Sub:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -24)
    row.Sub:SetJustifyH("LEFT")
    row.Sub:SetWordWrap(false)

    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnEnter", Row_OnEnter)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:SetScript("OnClick", Row_OnClick)
    row.built = true
end

local function Row_Init(row, data)
    if not row.built then Row_Build(row) end
    row.data = data

    if data.kind == "unlocated" then
        row.Current:Hide(); row.Accent:Hide(); row.Icon:Hide()
        row.Index:Show(); row.Index:SetText("?")
        row.Index:SetTextColor(GRAY_FONT_COLOR:GetRGB())
        row.Title:SetText(data.quest.title or "?")
        row.Title:SetTextColor(GRAY_FONT_COLOR:GetRGB())
        row.More:SetText("")
        row.Sub:SetText(L.UNLOCATED_HEADER)
        row:SetAlpha(1)
        return
    end

    local stop = data.stop
    local isCurrent = Nav.active and stop == Nav:Current()
    row.Current:SetShown(isCurrent)
    row.Accent:SetShown(isCurrent)
    row.Icon:SetShown(isCurrent)
    row.Index:SetShown(not isCurrent)
    row.Index:SetText(stop.skipped and "–" or data.index)
    row.Index:SetTextColor((stop.skipped and GRAY_FONT_COLOR or NORMAL_FONT_COLOR):GetRGB())
    row.Title:SetText(stop.title)
    row.More:SetText(stop.extra > 0 and L.MORE_COUNT:format(stop.extra) or "")
    row.Title:SetTextColor((isCurrent and NORMAL_FONT_COLOR or HIGHLIGHT_FONT_COLOR):GetRGB())
    row.Sub:SetText(zoneLine(stop))
    row:SetAlpha(stop.skipped and 0.55 or 1)
end

-------------------------------------------------------------------------------
-- Frame
-------------------------------------------------------------------------------

-- The window's TOPLEFT in UIParent units, measured from the screen's bottom left. Saved
-- this way rather than as anchor offsets (which scale with the frame) so a scale change
-- keeps the window where it was. Nothing happens before the frame has a position.
local function savePosition()
    local left, top = frame:GetLeft(), frame:GetTop()
    if not left or not top then return end
    local scale = frame:GetScale()
    ns.db.pos = { x = left * scale, y = top * scale }
end

local function restorePosition()
    frame:ClearAllPoints()
    local pos = ns.db.pos
    if type(pos) == "table" and type(pos.x) == "number" and type(pos.y) == "number" then
        local scale = frame:GetScale()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.x / scale, pos.y / scale)
    else
        frame:SetPoint("RIGHT", UIParent, "RIGHT", -120, 40)
    end
end

local function makeButton(label, tooltip, onClick)
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetText(label)
    b:SetHeight(22)
    b:SetScript("OnClick", onClick)
    if tooltip then
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip_SetTitle(GameTooltip, label)
            GameTooltip_AddNormalLine(GameTooltip, tooltip, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    return b
end

local function create()
    hasTurninAtlas = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(TURNIN_ATLAS) ~= nil

    frame = CreateFrame("Frame", "CompletionistQFrame", UIParent, "ButtonFrameTemplate")
    ButtonFrameTemplate_HidePortrait(frame)
    frame:SetTitle(L.FRAME_TITLE)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetFrameStrata("MEDIUM")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self:SetUserPlaced(false)   -- we save the position ourselves
        savePosition()
    end)
    frame:Hide()
    tinsert(UISpecialFrames, frame:GetName())   -- Escape closes it

    -- Header: summary + status
    frame.Summary = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.Summary:SetPoint("TOPLEFT", 14, -32)
    frame.Summary:SetPoint("RIGHT", -14, 0)
    frame.Summary:SetJustifyH("LEFT")

    frame.Status = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.Status:SetPoint("TOPLEFT", frame.Summary, "BOTTOMLEFT", 0, -4)
    frame.Status:SetPoint("RIGHT", -14, 0)
    frame.Status:SetJustifyH("LEFT")
    frame.Status:SetWordWrap(false)

    frame.Inset:ClearAllPoints()
    frame.Inset:SetPoint("TOPLEFT", INSET_LEFT, -66)
    frame.Inset:SetPoint("BOTTOMRIGHT", -INSET_RIGHT, 30)

    -- List
    scrollBox = CreateFrame("Frame", nil, frame.Inset, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", 3, -3)
    scrollBox:SetPoint("BOTTOMRIGHT", -LIST_GUTTER, 3)
    local scrollBar = CreateFrame("EventFrame", nil, frame.Inset, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 6, -2)
    scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 6, 2)

    local view = CreateScrollBoxListLinearView(2, 2, 0, 0, 1)
    view:SetElementExtent(ROW_HEIGHT)
    view:SetElementInitializer("Button", Row_Init)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    ScrollUtil.AddManagedScrollBarVisibilityBehavior(scrollBox, scrollBar)

    -- Empty state
    frame.Empty = CreateFrame("Frame", nil, frame.Inset)
    frame.Empty:SetAllPoints()
    local emptyTitle = frame.Empty:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    emptyTitle:SetPoint("CENTER", 0, 18)
    emptyTitle:SetText(L.EMPTY_TITLE)
    local emptyBody = frame.Empty:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyBody:SetPoint("TOP", emptyTitle, "BOTTOM", 0, -8)
    emptyBody:SetText(L.EMPTY_BODY)
    emptyBody:SetJustifyH("CENTER")

    -- Footer buttons
    -- Three buttons spanning the inset's width, so their edges line up with it.
    local bw = (WIDTH - INSET_LEFT - INSET_RIGHT - 2 * 4) / 3
    frame.StartButton = makeButton(L.START, nil, function() Nav:Toggle() end)
    frame.StartButton:SetPoint("BOTTOMLEFT", INSET_LEFT, 5)
    frame.StartButton:SetWidth(bw)
    frame.SkipButton = makeButton(L.SKIP, L.SKIP_TIP, function() Nav:Skip() end)
    frame.SkipButton:SetPoint("LEFT", frame.StartButton, "RIGHT", 4, 0)
    frame.SkipButton:SetWidth(bw)
    frame.RecalcButton = makeButton(L.RECALCULATE, L.RECALCULATE_TIP, function() Nav:Recalculate() end)
    frame.RecalcButton:SetPoint("LEFT", frame.SkipButton, "RIGHT", 4, 0)
    frame.RecalcButton:SetWidth(bw)

    frame:SetScript("OnShow", function()
        PlaySound(SOUNDKIT.IG_QUEST_LOG_OPEN)
        ns.QuestScanner:Scan()
        local changed = ns.QuestScanner:Consume()
        if not Nav.active then
            Nav:Plan()               -- fires ROUTE_CHANGED -> Refresh
        else
            if changed then ns:Fire("READY_CHANGED") end
            UI:Refresh()
        end
    end)
    frame:SetScript("OnHide", function()
        PlaySound(SOUNDKIT.IG_QUEST_LOG_CLOSE)
        UI:UpdateTicker()
    end)

    frame:SetScale(ns.db.scale or 1)
    restorePosition()
end

-------------------------------------------------------------------------------
-- Refresh
-------------------------------------------------------------------------------

local function statusText()
    local s = Nav.status
    if s == "guiding" and Nav.provider then return L.STATUS_GUIDING:format(Nav.provider.label) end
    if s == "lost" then return "|cffff8040" .. L.STATUS_LOST .. "|r" end
    if s == "combat" then return L.STATUS_COMBAT end
    if s == "noprovider" then return "|cffff4040" .. L.STATUS_NO_PROVIDER .. "|r" end
    if s == "skipped" then return "|cffff8040" .. L.STATUS_ALL_SKIPPED .. "|r" end
    if s == "refused" then
        -- One short line (the status FontString truncates); the full hint is printed in chat.
        local text = L.STATUS_REFUSED:format(Nav.provider and Nav.provider.label or "?")
        if Nav.refusal then text = text .. " " .. L.STATUS_REFUSED_WHY:format(tostring(Nav.refusal)) end
        return "|cffff4040" .. text .. "|r"
    end
    if s == "done" and #Nav.route == 0 then return L.ROUTE_DONE end
    local p = ns.Waypoints:Get()
    return p and L.JOIN:format(L.STATUS_IDLE, p.label) or L.STATUS_NO_PROVIDER
end

function UI:Refresh()
    if not frame or not frame:IsShown() then return end

    local items = {}
    for i, stop in ipairs(Nav.route) do
        items[#items + 1] = { kind = "stop", stop = stop, index = i }
    end
    for _, q in ipairs(Nav.unlocated) do
        items[#items + 1] = { kind = "unlocated", quest = q }
    end
    scrollBox:SetDataProvider(CreateDataProvider(items), ScrollBoxConstants.RetainScrollPosition)
    frame.Empty:SetShown(#items == 0)

    local n, quests = Nav:Counts()
    if n == 0 then
        -- Only skipped stops left, or only unlocated quests, or nothing at all (the empty state says it).
        if #Nav.route > 0 then
            frame.Summary:SetText(L.SUMMARY_SKIPPED:format(#Nav.route))
        elseif #Nav.unlocated > 0 then
            frame.Summary:SetText(L.SUMMARY:format(0, 0))
        else
            frame.Summary:SetText("")
        end
    elseif Nav.total > 0 then
        frame.Summary:SetText(L.SUMMARY_DIST:format(n, quests, ns.FormatDistance(Nav.total)))
    else
        frame.Summary:SetText(L.SUMMARY:format(n, quests))
    end
    frame.Status:SetText(statusText())

    frame.StartButton:SetText(Nav.active and L.STOP or L.START)
    frame.StartButton:SetEnabled(Nav.active or #Nav.route > 0)
    frame.SkipButton:SetEnabled(Nav.active and Nav:Current() ~= nil)
    frame.RecalcButton:SetEnabled(#Nav.route > 0 or #Nav.unlocated > 0)

    self:UpdateTicker()
end

-- Live distance to the current stop, only while it can be seen.
local function tick()
    local current = Nav:Current()
    if not current then return end
    local d = Nav.Distance(ns.GetPlayerPoint(), current)
    scrollBox:ForEachFrame(function(row)
        if row.data and row.data.stop == current then
            row.Sub:SetText(zoneLine(current, d))
        end
    end)
end

function UI:UpdateTicker()
    local want = frame and frame:IsShown() and Nav.active and Nav:Current() ~= nil
    if want and not ticker then
        ticker = C_Timer.NewTicker(1, tick)
        tick()
    elseif not want and ticker then
        ticker:Cancel()
        ticker = nil
    end
end

function UI:ApplyScale()
    if not frame then return end
    savePosition()   -- keep the window's top-left where it is while the scale changes
    frame:SetScale(ns.db.scale or 1)
    restorePosition()
end

function UI:IsShown()
    return frame ~= nil and frame:IsShown()
end

function UI:Toggle()
    if not frame then create() end
    frame:SetShown(not frame:IsShown())
end

function UI:Show()
    if not frame then create() end
    frame:Show()
end

ns:On("ROUTE_CHANGED", function() UI:Refresh() end)
ns:On("STATUS_CHANGED", function() UI:Refresh() end)
