-- Waypoints: hands the route to a guidance provider.
--
--   spf     Shortest Path Forever's public API (ShortestPathForever.API, v1/v2).
--           Receives the whole remaining route via NavigateRoute; each stop is
--           held (hold = true) so it waits for the turn-in instead of advancing
--           on arrival. We resubmit the rest after each turn-in.
--   tomtom  TomTom:AddWaypoint for the current stop only (straight-line arrow).
--           Skipped when "TomTom" is SPF's single-waypoint shim: use spf then.
--   native  Built-in user waypoint + super-tracking. No dependencies.

local ADDON_NAME, ns = ...
local L = ns.L

local OWNER = ADDON_NAME

local Waypoints = { providers = {}, order = { "spf", "tomtom", "native" } }
ns.Waypoints = Waypoints

local function stopTooltip(stop)
    local lines = {}
    for i, e in ipairs(stop.entries) do lines[i] = e.title or ("Quest " .. e.questID) end
    return table.concat(lines, "\n")
end

-------------------------------------------------------------------------------
-- Shortest Path Forever
-------------------------------------------------------------------------------

local spf = { key = "spf", label = L.PROVIDER_SPF }
Waypoints.providers.spf = spf

local function spfAPI()
    local api = ShortestPathForever and ShortestPathForever.API
    if type(api) ~= "table" then return end
    -- The API contract: accept versions 1 and 2, reject future versions.
    if api.version ~= 1 and api.version ~= 2 then return end
    if type(api.NavigateRoute) ~= "function" then return end
    return api
end

function spf:IsAvailable()
    return spfAPI() ~= nil
end

function spf:Show(route, current)
    local api = spfAPI()
    if not api then return false, "unavailable" end
    -- A fresh table per call: the API may keep a reference to what it was given.
    local stops = {}
    for i = current, #route do
        local stop = route[i]
        if not stop.skipped then
            local handins = {}
            for k, e in ipairs(stop.entries) do handins[k] = e.questID end
            stops[#stops + 1] = {
                map = stop.mapID, x = stop.mapX, y = stop.mapY,
                title = stop.label,   -- plain text: no colour codes in another addon's UI
                tooltip = stopTooltip(stop),
                kind = "turnin",
                handins = handins,
                hold = true,
                radius = 8,   -- travel cues pause once you stand at the NPC
                -- NPC id (QuestieDB or bundled data): SPF marks its nameplate. Objects are negative.
                npc = (stop.finisherID and stop.finisherID > 0) and stop.finisherID or nil,
            }
        end
        if #stops >= 64 then break end   -- API limit
    end
    if #stops == 0 then return false, "empty" end
    local ok, reason = api.NavigateRoute(OWNER, stops)
    if ok then self:Watch(api) end
    return ok, reason
end

function spf:Clear()
    local api = spfAPI()
    if api and api.Cancel then api.Cancel(OWNER) end
end

-- Notices when the player (or another addon) clears, replaces or skips our journey.
-- SPF delivers the callback on the frame after a change, so a resubmit of our own
-- route has already settled by then: CurrentStop answers again and we stay quiet.
function spf:Watch(api)
    if self.unsubscribe or type(api.Subscribe) ~= "function" then return end
    self.unsubscribe = api.Subscribe(function(changes)
        if type(changes) ~= "table" then return end
        if not (changes.ended or changes.stop or changes.changed) then return end
        local nav = ns.Navigator
        if not nav.active or nav.provider ~= self then return end
        if api.CurrentStop and api.CurrentStop(OWNER) then return end   -- our route is still running
        local why = api.Ended and api.Ended(OWNER)
        -- "cancelled" is our own Cancel and "arrived" a normal end; everything else is someone
        -- else's doing, and the route we hold no longer matches what is on screen.
        if why == "cleared" or why == "replaced" or why == "skipped" then
            nav:OnGuidanceLost(why)
        end
    end)
end

-------------------------------------------------------------------------------
-- TomTom
-------------------------------------------------------------------------------

local tomtom = { key = "tomtom", label = L.PROVIDER_TOMTOM }
Waypoints.providers.tomtom = tomtom

function tomtom:IsAvailable()
    if type(TomTom) ~= "table" or type(TomTom.AddWaypoint) ~= "function" then return false end
    -- SPF installs a TomTom stand-in when TomTom is absent. Prefer SPF's own API then.
    if spfAPI() and not (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("TomTom")) then
        return false
    end
    return true
end

function tomtom:Show(route, current)
    local stop = route[current]
    if not stop then return false, "empty" end
    self:Clear()
    self.uid = TomTom:AddWaypoint(stop.mapID, stop.mapX, stop.mapY, {
        title = stop.label,
        from = ADDON_NAME,
        persistent = false,
        minimap = true,
        world = true,
        crazy = true,
    })
    return self.uid ~= nil, self.uid == nil and "refused" or nil
end

function tomtom:Clear()
    if self.uid and TomTom and TomTom.RemoveWaypoint then
        TomTom:RemoveWaypoint(self.uid)
    end
    self.uid = nil
end

-------------------------------------------------------------------------------
-- Native user waypoint
-------------------------------------------------------------------------------

local native = { key = "native", label = L.PROVIDER_NATIVE }
Waypoints.providers.native = native

function native:IsAvailable()
    return C_Map and C_Map.SetUserWaypoint ~= nil and UiMapPoint ~= nil
end

function native:Show(route, current)
    local stop = route[current]
    if not stop then return false, "empty" end
    -- Writing the user waypoint or super-tracking from addon code in combat taints the map's pins.
    if InCombatLockdown() then return false, "combat" end
    local mapID, x, y = stop.mapID, stop.mapX, stop.mapY
    if not C_Map.CanSetUserWaypointOnMap(mapID) then
        -- Some sub-maps refuse pins; try the zone map.
        local zone = stop.zoneID
        if zone and zone ~= mapID and C_Map.CanSetUserWaypointOnMap(zone) and stop.continent then
            local _, pos = C_Map.GetMapPosFromWorldPos(stop.continent, CreateVector2D(stop.x, stop.y), zone)
            if pos then mapID, x, y = zone, pos.x, pos.y end
        end
        if not C_Map.CanSetUserWaypointOnMap(mapID) then return false, "refused" end
    end
    if C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y)) == false then
        return false, "refused"
    end
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
    self.mapID, self.x, self.y = mapID, x, y
    self.pendingClear = nil
    return true
end

-- Only clear the pin if it is still ours; never remove a pin the player placed.
-- In combat the clear waits for PLAYER_REGEN_ENABLED (same taint reason as Show).
function native:Clear()
    if not self.mapID then return end
    if InCombatLockdown() then
        self.pendingClear = true
        return
    end
    if C_Map.HasUserWaypoint() then
        local point = C_Map.GetUserWaypoint()
        if point and point.uiMapID == self.mapID and point.position
            and math.abs(point.position.x - self.x) < 1e-4 and math.abs(point.position.y - self.y) < 1e-4 then
            C_Map.ClearUserWaypoint()
        end
    end
    self.mapID, self.pendingClear = nil, nil
end

ns:RegisterEvent("PLAYER_REGEN_ENABLED", function()
    if native.pendingClear then native:Clear() end
end)

-------------------------------------------------------------------------------
-- Selection
-------------------------------------------------------------------------------

--- The provider to use: the configured one if available, else the first available.
function Waypoints:Get()
    local want = ns.db and ns.db.provider or "auto"
    local p = self.providers[want]
    if p and p:IsAvailable() then return p end
    for _, key in ipairs(self.order) do
        p = self.providers[key]
        if p:IsAvailable() then return p end
    end
end
