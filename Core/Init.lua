-- Core: namespace, event dispatch, internal messages, saved variables, helpers.

local ADDON_NAME, ns = ...
ns.name = ADDON_NAME
local L = ns.L

local C_Map, C_Timer, CreateVector2D = C_Map, C_Timer, CreateVector2D
local pairs, type, next = pairs, type, next

-------------------------------------------------------------------------------
-- Events (one frame, many handlers) and internal messages
-------------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local eventHandlers = {}   -- event -> array of functions

-- One handler's error must not stop the ones after it (a failing scanner handler
-- would otherwise keep the navigator from ever seeing QUEST_TURNED_IN). The error
-- still reaches the player's error handler (BugSack, the default popup).
-- xpcall hands the error handler a live stack, so BugSack shows the full traceback. Lua 5.1's
-- xpcall takes no extra arguments, hence the closure; handlers receive at most a few.
local function run(fn, a, b, c, d, e)
    xpcall(function() fn(a, b, c, d, e) end, geterrorhandler())
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = eventHandlers[event]
    if not list then return end
    for i = 1, #list do run(list[i], event, ...) end
end)

function ns:RegisterEvent(event, fn)
    local list = eventHandlers[event]
    if not list then
        list = {}
        eventHandlers[event] = list
        eventFrame:RegisterEvent(event)
    end
    list[#list + 1] = fn
end

local messageHandlers = {}

--- Subscribe to an internal message ("READY_CHANGED", "ROUTE_CHANGED", "STATUS_CHANGED").
function ns:On(message, fn)
    local list = messageHandlers[message]
    if not list then list = {}; messageHandlers[message] = list end
    list[#list + 1] = fn
end

function ns:Fire(message, ...)
    local list = messageHandlers[message]
    if not list then return end
    for i = 1, #list do run(list[i], ...) end
end

--- Coalesces bursts of calls into one call `delay` seconds after the first.
-- QUEST_LOG_UPDATE can fire many times per second; this keeps work to one pass.
function ns.Coalesce(delay, fn)
    local pending = false
    local function fire()
        pending = false
        fn()
    end
    return function()
        if pending then return end
        pending = true
        C_Timer.After(delay, fire)
    end
end

-------------------------------------------------------------------------------
-- Saved variables
-------------------------------------------------------------------------------

ns.defaults = {
    provider = "auto",       -- auto | spf | tomtom | native
    autoRecalc = true,
    announce = true,
    resume = true,
    scale = 1,
    zonePenalty = 150,
    pos = nil,               -- { x, y }: window TOPLEFT from the screen's bottom left, in UIParent units
    minimap = { hide = false, angle = 200 },   -- minimap button; angle in degrees, 0 = right, counter-clockwise
}

ns.charDefaults = {
    active = false,          -- a route was running at logout
}

-- A table default is copied, never shared: the saved table is edited in place, and must not
-- edit the defaults with it. Keys a newer version adds to such a table are filled in too.
local function applyDefaults(db, defaults)
    for k, v in pairs(defaults) do
        if db[k] == nil then
            if type(v) == "table" then
                local copy = {}
                for k2, v2 in pairs(v) do copy[k2] = v2 end
                db[k] = copy
            else
                db[k] = v
            end
        elseif type(v) == "table" and type(db[k]) == "table" then
            applyDefaults(db[k], v)
        end
    end
    return db
end

-------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------

function ns.Print(fmt, ...)
    local msg = select("#", ...) > 0 and fmt:format(...) or fmt
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd200" .. L.ADDON_TITLE .. ":|r " .. msg)
end

local scratchVec = CreateVector2D(0, 0)   -- reused; avoids a table per conversion

--- Map position (0-1) to world yards. Returns continent, worldX, worldY or nil.
function ns.MapToWorld(mapID, x, y)
    if not mapID or not x or not y then return end
    scratchVec:SetXY(x, y)
    local continent, world = C_Map.GetWorldPosFromMapPos(mapID, scratchVec)
    if not continent or not world then return end
    local wx, wy = world:GetXY()
    return continent, wx, wy
end

--- The player's position as a planner point, or nil (e.g. inside instances).
function ns.GetPlayerPoint()
    local mapID = C_Map.GetBestMapForUnit("player")
    if not mapID then return end
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return end
    local continent, wx, wy = ns.MapToWorld(mapID, pos:GetXY())
    if not continent then return end
    return { continent = continent, x = wx, y = wy, zone = ns.GetZoneMapID(mapID) }
end

local zoneCache, nameCache = {}, {}
local ZONE_TYPE = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3

--- Walks up from a (sub-)map to its zone so cities and caves count as their zone.
function ns.GetZoneMapID(mapID)
    if not mapID then return end
    local cached = zoneCache[mapID]
    if cached then return cached end
    local id, info = mapID, C_Map.GetMapInfo(mapID)
    while info and info.mapType and info.mapType > ZONE_TYPE and info.parentMapID and info.parentMapID > 0 do
        id = info.parentMapID
        info = C_Map.GetMapInfo(id)
    end
    zoneCache[mapID] = id
    return id
end

function ns.GetMapName(mapID)
    if not mapID then return "" end
    local name = nameCache[mapID]
    if not name then
        local info = C_Map.GetMapInfo(mapID)
        name = info and info.name or ""
        nameCache[mapID] = name
    end
    return name
end

function ns.FormatDistance(yards)
    if not yards then return "" end
    if yards >= 1000 then return L.KYARDS:format(yards / 1000) end
    return L.YARDS:format(yards)
end

function ns.IsEmpty(t) return next(t) == nil end

--- This addon's version, as the TOC says ("dev" in an unpackaged checkout).
function ns.GetVersion()
    local v = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
    if not v or v == "" or v:find("@", 1, true) then return "dev" end
    return (v:gsub("^v", ""))   -- tags are "v1.2.3"; show "1.2.3" and let callers add the "v"
end

-------------------------------------------------------------------------------
-- Lifecycle
-------------------------------------------------------------------------------

ns:RegisterEvent("ADDON_LOADED", function(_, name)
    if name ~= ADDON_NAME then return end
    CompletionistQDB = applyDefaults(type(CompletionistQDB) == "table" and CompletionistQDB or {}, ns.defaults)
    CompletionistQCharDB = applyDefaults(type(CompletionistQCharDB) == "table" and CompletionistQCharDB or {}, ns.charDefaults)
    ns.db, ns.charDB = CompletionistQDB, CompletionistQCharDB
    ns:Fire("DB_READY")
end)

ns:RegisterEvent("PLAYER_LOGIN", function()
    ns:Fire("LOGIN")
end)

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------

SLASH_COMPLETIONISTQ1 = "/cq"
SLASH_COMPLETIONISTQ2 = "/turnins"
SlashCmdList.COMPLETIONISTQ = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    local nav = ns.Navigator
    if cmd == "" or cmd == "show" or cmd == "toggle" then
        ns.UI:Toggle()
    elseif cmd == "start" then
        nav:Start()
    elseif cmd == "stop" then
        nav:Stop()
    elseif cmd == "skip" then
        nav:Skip()
    elseif cmd == "recalc" or cmd == "recalculate" then
        nav:Recalculate()
    elseif cmd == "ready" or cmd == "debug" then
        ns.QuestScanner:PrintReady()
    elseif cmd == "config" or cmd == "settings" or cmd == "options" then
        ns.OpenSettings()
    elseif cmd == "version" then
        local v = ns.GetVersion()
        ns.Print(v == "dev" and v or ("v" .. v))
    elseif cmd == "report" then
        ns.UI:ShowReport()
    elseif cmd == "minimap" then
        local show = not ns.MinimapButton:GetVisible()
        ns.MinimapButton:SetVisible(show)
        ns.Print(show and L.MINIMAP_SHOWN or L.MINIMAP_HIDDEN)
    else
        ns.Print(L.HELP)
    end
end

-------------------------------------------------------------------------------
-- Launchers: the addon compartment entry (minimap addon drawer) and the minimap button
-- (UI/MinimapButton.lua) behave the same, so both call these.
-------------------------------------------------------------------------------

--- Left-click toggles the window, right-click opens settings.
function ns.LauncherClick(mouseButton)
    if mouseButton == "RightButton" then
        ns.OpenSettings()
    else
        ns.UI:Toggle()
    end
end

--- Shows the launcher tooltip beside `owner`. `hint`: an extra instruction line (the minimap
-- button's drag hint).
function ns.LauncherTooltip(owner, hint)
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip_SetTitle(GameTooltip, L.ADDON_TITLE)
    GameTooltip_AddNormalLine(GameTooltip, L.COMPARTMENT_READY:format(ns.QuestScanner:GetCount()))
    GameTooltip_AddInstructionLine(GameTooltip, L.COMPARTMENT_HINT)
    if hint then GameTooltip_AddInstructionLine(GameTooltip, hint) end
    GameTooltip:Show()
end

-- Globals named in the TOC.
function CompletionistQ_OnAddonCompartmentClick(_, buttonName)
    ns.LauncherClick(buttonName)
end

function CompletionistQ_OnAddonCompartmentEnter(_, button)
    ns.LauncherTooltip(button)
end

function CompletionistQ_OnAddonCompartmentLeave()
    GameTooltip_Hide()
end
