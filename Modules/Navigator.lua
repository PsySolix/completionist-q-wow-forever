-- Navigator: owns the route and walks the player through it.
--
-- route[] is ordered; skipped stops sit at the end, so the current stop is
-- always route[1] unless it is skipped (then nothing is left to guide).
-- Advancing is driven by QUEST_TURNED_IN, not by arrival.

local _, ns = ...
local L = ns.L

local RoutePlanner, Scanner, Locator = ns.RoutePlanner, ns.QuestScanner, ns.TurnInLocator
local InCombatLockdown, sqrt = InCombatLockdown, math.sqrt

local MERGE_RADIUS = 8  -- yards: quests closer than this share a stop

local Nav = {
    active = false,
    route = {},        -- ordered stops
    unlocated = {},    -- ready quests without a location
    skipped = {},      -- questID -> true
    status = "idle",   -- idle | guiding | lost | combat | noprovider | done
    provider = nil,
    total = 0,         -- straight-line yards along the route (same continent only)
}
ns.Navigator = Nav

--- Straight-line yards between two points, or nil across continents.
local function distance(a, b)
    if not a or not b or a.continent == nil or a.continent ~= b.continent then return end
    local dx, dy = a.x - b.x, a.y - b.y
    return sqrt(dx * dx + dy * dy)
end
Nav.Distance = distance

local function stopTitle(stop)
    local first = stop.entries[1]
    local title = first.title or ("Quest " .. first.questID)
    if #stop.entries > 1 then return L.MORE_QUESTS:format(title, #stop.entries - 1), title end
    return title, title
end

local function setStatus(status)
    if Nav.status ~= status then
        Nav.status = status
        ns:Fire("STATUS_CHANGED", status)
    end
end

local function stopHasQuest(stop, questID)
    for _, e in ipairs(stop.entries) do
        if e.questID == questID then return true end
    end
end

--- Removes entries for which drop(questID) is true; drops empty stops.
local function removeEntries(route, drop)
    local changed = false
    for i = #route, 1, -1 do
        local stop = route[i]
        local stopChanged = false
        for k = #stop.entries, 1, -1 do
            if drop(stop.entries[k].questID) then
                table.remove(stop.entries, k)
                stopChanged = true
            end
        end
        if stopChanged then
            changed = true
            if #stop.entries == 0 then
                table.remove(route, i)
            else
                stop.key = stop.entries[1].questID
                stop.title, stop.shortTitle = stopTitle(stop)
            end
        end
    end
    return changed
end

-------------------------------------------------------------------------------
-- Planning
-------------------------------------------------------------------------------

--- Rebuilds the route from the quest log.
-- @param pinQuestID optional quest whose stop must come first
function Nav:Plan(pinQuestID)
    local list = Scanner:Get()
    local entries, unlocated = {}, {}

    Locator:BeginBatch()
    for _, q in ipairs(list) do
        local loc = Locator:Locate(q.questID)
        if loc then
            entries[#entries + 1] = {
                questID = q.questID, title = q.title, level = q.level,
                finisherID = loc.finisherID,
                continent = loc.continent, x = loc.x, y = loc.y, zone = loc.zoneID,
                loc = loc,
            }
        else
            unlocated[#unlocated + 1] = q
        end
    end
    Locator:EndBatch()

    local stops = RoutePlanner.GroupStops(entries, MERGE_RADIUS)
    local open, skipped = {}, {}
    local pinIndex
    for _, stop in ipairs(stops) do
        local loc = stop.entries[1].loc
        stop.mapID, stop.mapX, stop.mapY, stop.zoneID = loc.mapID, loc.mapX, loc.mapY, loc.zoneID
        stop.source = loc.source
        stop.title, stop.shortTitle = stopTitle(stop)
        stop.key = stop.entries[1].questID
        local allSkipped = true
        for _, e in ipairs(stop.entries) do
            if not self.skipped[e.questID] then allSkipped = false end
        end
        if allSkipped then
            stop.skipped = true
            skipped[#skipped + 1] = stop
        else
            open[#open + 1] = stop
            if pinQuestID and stopHasQuest(stop, pinQuestID) then pinIndex = #open end
        end
    end

    local start = ns.GetPlayerPoint()
    local order = RoutePlanner.Solve(open, start, {
        zonePenalty = ns.db and ns.db.zonePenalty,
        pinFirst = pinIndex,
    })

    local route = {}
    local prev, total = start, 0
    for _, idx in ipairs(order) do
        local stop = open[idx]
        stop.leg = distance(prev, stop)
        total = total + (stop.leg or 0)
        route[#route + 1] = stop
        prev = stop
    end
    for _, stop in ipairs(skipped) do route[#route + 1] = stop end

    self.route, self.unlocated, self.total = route, unlocated, total
    self.start = start
    ns:Fire("ROUTE_CHANGED")
end

--- Drops stops whose quests are no longer ready (no re-ordering).
function Nav:Prune()
    local changed = removeEntries(self.route, function(id) return not Scanner:IsReady(id) end)
    if changed then
        self:UpdateLegs()
        ns:Fire("ROUTE_CHANGED")
    end
    return changed
end

function Nav:Current()
    local stop = self.route[1]
    if stop and not stop.skipped then return stop end
end

--- Stops and quests still to visit (skipped ones excluded).
function Nav:Counts()
    local stops, quests = 0, 0
    for _, stop in ipairs(self.route) do
        if not stop.skipped then
            stops = stops + 1
            quests = quests + #stop.entries
        end
    end
    return stops, quests
end

--- Recomputes leg distances and the total after stops were removed in place.
-- The first stop keeps its leg (from wherever the player was when planned).
function Nav:UpdateLegs()
    local total = 0
    for i, stop in ipairs(self.route) do
        if stop.skipped then break end
        if i > 1 then stop.leg = distance(self.route[i - 1], stop) end
        total = total + (stop.leg or 0)
    end
    self.total = total
end

-------------------------------------------------------------------------------
-- Guidance
-------------------------------------------------------------------------------

local function routeSignature(route)
    local parts = {}
    for i, stop in ipairs(route) do
        if stop.skipped then break end
        local ids = {}
        for k, e in ipairs(stop.entries) do ids[k] = e.questID end
        parts[i] = table.concat(ids, "+")
    end
    return table.concat(parts, ",")
end

function Nav:Guide(force)
    if not self.active then return end
    local current = self:Current()
    if not current then
        self:Finish()
        return
    end

    local provider = ns.Waypoints:Get()
    if self.provider and self.provider ~= provider then
        self.provider:Clear()
        self.shownSig = nil
    end
    self.provider = provider
    if not provider then
        setStatus("noprovider")
        return
    end

    -- Resubmitting an unchanged route would make SPF replan for nothing.
    local sig = routeSignature(self.route)
    if not force and sig == self.shownSig and self.status == "guiding" then return end

    local ok = provider:Show(self.route, 1)
    if not ok and InCombatLockdown() then
        self.pendingGuide = true
        setStatus("combat")
        return
    end
    self.pendingGuide = nil
    if not ok then
        setStatus("noprovider")
        return
    end
    self.shownSig = sig
    setStatus("guiding")

    -- Announce only when the next stop is a different place: handing in one of
    -- two quests at the same NPC must not announce that NPC again.
    local last = self.announced
    local d = distance(last, current)
    if not last or not d or d > MERGE_RADIUS then
        self.announced = current
        if ns.db.announce then
            ns.Print(L.CHAT_NEXT, current.shortTitle, ns.GetMapName(current.mapID))
        end
    end
end

function Nav:Finish()
    local wasActive = self.active
    self:SetActive(false)
    if self.provider then self.provider:Clear() end
    self.shownSig, self.announced = nil, nil
    setStatus("done")
    if wasActive then
        ns.Print(L.CHAT_DONE)
        if SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE then PlaySound(SOUNDKIT.IG_QUEST_LIST_COMPLETE) end
    end
end

function Nav:SetActive(active)
    self.active = active
    if ns.charDB then ns.charDB.active = active end
end

-------------------------------------------------------------------------------
-- Player actions
-------------------------------------------------------------------------------

--- Plans and starts guiding. Returns false when there is nothing to guide to.
-- @param pinQuestID optional quest whose stop goes first
function Nav:Start(pinQuestID)
    Scanner:Refresh()
    if not pinQuestID and self.status == "lost" and self.route[1] then
        pinQuestID = self.route[1].key   -- resume where guidance was lost
    end
    self:Plan(pinQuestID)
    if not self:Current() then
        self:SetActive(false)
        setStatus("idle")
        return false
    end
    self:SetActive(true)
    self.shownSig = nil
    self:Guide(true)
    return true
end

function Nav:Stop()
    self:SetActive(false)
    if self.provider then self.provider:Clear() end
    self.shownSig, self.announced, self.pendingGuide = nil, nil, nil
    setStatus("idle")
end

function Nav:Toggle()
    if self.active then self:Stop() else self:Start() end
end

--- Skips a stop (default: the current one). It moves to the end, dimmed.
function Nav:Skip(stop)
    stop = stop or self:Current()
    if not stop or stop.skipped then return end
    for _, e in ipairs(stop.entries) do self.skipped[e.questID] = true end
    -- Re-plan the rest; skipping another stop keeps the current one first.
    local current = self:Current()
    self:Plan(current and current ~= stop and current.key or nil)
    self:Guide()
end

function Nav:Unskip(stop)
    for _, e in ipairs(stop.entries) do self.skipped[e.questID] = nil end
    self:Plan(self:Current() and self:Current().key)
    self:Guide()
end

--- Makes a stop the next one and re-orders the rest after it.
function Nav:GoNext(stop)
    for _, e in ipairs(stop.entries) do self.skipped[e.questID] = nil end
    self:Plan(stop.key)
    self:Guide()
end

--- Plans again from where the player stands, including skipped stops.
function Nav:Recalculate()
    wipe(self.skipped)
    Scanner:Refresh()
    self:Plan()
    self:Guide(true)
end

function Nav:OnGuidanceLost()
    self:SetActive(false)
    self.shownSig, self.pendingGuide = nil, nil
    setStatus("lost")
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------

ns:RegisterEvent("QUEST_TURNED_IN", function(_, questID)
    Nav.skipped[questID] = nil
    if removeEntries(Nav.route, function(id) return id == questID end) then
        Nav:UpdateLegs()
        ns:Fire("ROUTE_CHANGED")
        Nav:Guide()
    end
end)

ns:On("READY_CHANGED", function()
    if Nav.active then
        if ns.db.autoRecalc then
            local current = Nav:Current()
            Nav:Plan(current and current.key)
        else
            Nav:Prune()
        end
        Nav:Guide()
    elseif ns.UI and ns.UI:IsShown() then
        Nav:Plan()
    end
end)

ns:RegisterEvent("PLAYER_REGEN_ENABLED", function()
    if Nav.pendingGuide then Nav:Guide(true) end
end)

ns:On("LOGIN", function()
    if ns.charDB.active and ns.db.resume then
        -- The quest log and map data settle a moment after login.
        C_Timer.After(3, function()
            if ns.charDB.active then Nav:Start() end
        end)
    else
        ns.charDB.active = false
    end
end)
