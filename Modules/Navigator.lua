-- Navigator: owns the route and walks the player through it.
--
-- route[] is ordered; skipped stops sit at the end, so the current stop is
-- always route[1] unless it is skipped (then nothing is left to guide).
-- Advancing is driven by QUEST_TURNED_IN, not by arrival.
--
-- Status: idle | guiding | lost | combat | refused | noprovider | skipped | done

local _, ns = ...
local L = ns.L

local RoutePlanner, Scanner, Locator = ns.RoutePlanner, ns.QuestScanner, ns.TurnInLocator
local InCombatLockdown, GetTime, sqrt = InCombatLockdown, GetTime, math.sqrt

local MERGE_RADIUS = 8      -- yards: quests closer than this share a stop
local RESUME_DELAY = 3      -- seconds after login before the first resume attempt
local RESUME_TIMEOUT = 15   -- ...and how long to keep trying while quest data loads
local RESUME_QUESTIE_WAIT = 60  -- ...extended once while QuestieDB is still waiting for Questie
local REFUSED_RETRIES = 5   -- a refused route is offered again this many times...
local REFUSED_DELAY = 2     -- ...this many seconds apart (the provider may just not be ready)
local LOCATION_RETRIES = 6  -- stops with weak or missing locations are looked up again this many times...
local LOCATION_DELAY = 10.5 -- ...this far apart (the locator re-checks weak answers every 10 s)

local Nav = {
    active = false,
    route = {},        -- ordered stops
    unlocated = {},    -- ready quests without a location
    skipped = {},      -- questID -> true
    status = "idle",
    provider = nil,
    refusal = nil,     -- why the provider refused the route (status "refused")
    total = 0,         -- straight-line yards along the route (same continent only)
}
ns.Navigator = Nav

-- Set while a route saved at logout is being resumed (see the end of this file).
local resumeUntil
local refusedRetries, locationRetries, locationRetryPending = 0, 0, false
local lastLocationRefresh   -- GetTime() of the last re-lookup, to throttle event-driven ones

--- Straight-line yards between two points, or nil across continents.
local function distance(a, b)
    if not a or not b or a.continent == nil or a.continent ~= b.continent then return end
    local dx, dy = a.x - b.x, a.y - b.y
    return sqrt(dx * dx + dy * dy)
end
Nav.Distance = distance

--- Sets a stop's display fields from its entries.
--   title  first quest's title (plain text)
--   extra  how many more quests are handed in here
--   label  title plus the count, plain text, for other addons and chat
local function refreshTitles(stop)
    local first = stop.entries[1]
    local title = first.title
    if not title or title == "" then title = L.QUEST_FALLBACK:format(first.questID) end
    stop.key = first.questID
    stop.title = title
    stop.extra = #stop.entries - 1
    stop.label = stop.extra > 0 and L.MORE_LABEL:format(title, stop.extra) or title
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
                refreshTitles(stop)
            end
        end
    end
    return changed
end

-------------------------------------------------------------------------------
-- Planning
-------------------------------------------------------------------------------

--- Orders the previous route's surviving stops, as indices into `open`.
-- A stop that merged several old ones takes the earliest position.
local function previousOrder(prevPos, open)
    local found = {}
    for idx, stop in ipairs(open) do
        local best
        for _, e in ipairs(stop.entries) do
            local p = prevPos[e.questID]
            if p and (not best or p < best) then best = p end
        end
        if best then found[#found + 1] = { idx = idx, pos = best } end
    end
    if #found == 0 then return nil end
    table.sort(found, function(a, b)
        if a.pos ~= b.pos then return a.pos < b.pos end
        return a.idx < b.idx
    end)
    local order = {}
    for i, f in ipairs(found) do order[i] = f.idx end
    return order
end

--- Rebuilds the route from the quest log.
-- @param pinQuestID optional quest whose stop must come first
-- @param keepOrder  keep the current order unless the new one is clearly better
--                   (new stops slot in at their cheapest place). Used when the log
--                   changes under a running route, so it never reshuffles under you.
function Nav:Plan(pinQuestID, keepOrder)
    local prevPos
    if keepOrder then
        prevPos = {}
        for i, stop in ipairs(self.route) do
            if stop.skipped then break end
            for _, e in ipairs(stop.entries) do prevPos[e.questID] = i end
        end
    end

    local list = Scanner:Get()
    Scanner:Consume()   -- this plan already reflects any change a quick read found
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
        refreshTitles(stop)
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
    local opts = { zonePenalty = ns.db and ns.db.zonePenalty, pinFirst = pinIndex }
    local previous = prevPos and previousOrder(prevPos, open)
    local order
    if previous then
        order = RoutePlanner.Refine(open, start, previous, opts)
    else
        order = RoutePlanner.Solve(open, start, opts)
    end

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
    self:WatchLocations()
end

--- True while a ready quest has no location, or a stop rests on a weak one (the quest's start
-- pin or a stale waypoint), so a better answer may still arrive (POIs load, Questie finishes).
function Nav:HasWeakLocations()
    if #self.unlocated > 0 then return true end
    for _, stop in ipairs(self.route) do
        if stop.source == "start" or stop.source == "waypoint" then return true end
    end
    return false
end

-- Looks again at weak or missing locations, a bounded number of times, while someone is watching.
function Nav:WatchLocations()
    if not self:HasWeakLocations() then
        locationRetries = 0
        return
    end
    if locationRetryPending or locationRetries >= LOCATION_RETRIES then return end
    if not (self.active or (ns.UI and ns.UI:IsShown())) then return end
    locationRetryPending = true
    locationRetries = locationRetries + 1
    C_Timer.After(LOCATION_DELAY, function()
        locationRetryPending = false
        Nav:RefreshLocations(true)
    end)
end

--- Re-plans (keeping the order) so later-arriving locations and titles show up.
-- Event-driven calls (POI updates arrive in bursts) are throttled; `force` skips that.
function Nav:RefreshLocations(force)
    if not (self.active or (ns.UI and ns.UI:IsShown())) then return end
    if not self:HasWeakLocations() then return end
    local now = GetTime()
    if not force and lastLocationRefresh and now - lastLocationRefresh < 5 then return end
    lastLocationRefresh = now
    local current = self:Current()
    self:Plan(current and current.key, true)
    if self.active then self:Guide() end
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
        -- What the provider is shown: quests, where, and the name. A later, better location or a
        -- title that finished loading must reach it too.
        parts[i] = table.concat(ids, "+") .. "@" .. stop.mapID .. ":" ..
            math.floor(stop.mapX * 10000) .. "," .. math.floor(stop.mapY * 10000) .. "=" .. stop.label
    end
    return table.concat(parts, "\n")
end

function Nav:Guide(force)
    if not self.active then return end
    local current = self:Current()
    if not current then
        if #self.route == 0 then
            self:Finish()
            return
        end
        -- Everything left is skipped: say so instead of claiming the route is done.
        if self.provider then self.provider:Clear() end
        self.shownSig, self.announced, self.pendingGuide = nil, nil, nil
        if self.status ~= "skipped" then ns.Print(L.CHAT_ONLY_SKIPPED) end
        setStatus("skipped")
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

    local ok, reason = provider:Show(self.route, 1)
    if not ok then
        if InCombatLockdown() or reason == "combat" then
            self.pendingGuide = true
            setStatus("combat")
        else
            self.pendingGuide = nil
            self.refusal = reason
            if self.status ~= "refused" then   -- once per refusal, not on every retry
                ns.Print(L.CHAT_REFUSED, provider.label, reason and (" " .. L.STATUS_REFUSED_WHY:format(tostring(reason))) or "")
            end
            setStatus("refused")
            -- Often only "not ready yet" (a provider still loading): offer the route again a few times.
            if refusedRetries < REFUSED_RETRIES then
                refusedRetries = refusedRetries + 1
                C_Timer.After(REFUSED_DELAY, function()
                    if Nav.active and Nav.status == "refused" then Nav:Guide(true) end
                end)
            end
        end
        return
    end
    self.pendingGuide, self.refusal = nil, nil
    refusedRetries = 0
    self.shownSig = sig
    setStatus("guiding")

    -- Announce only when the next stop is a different place: handing in one of
    -- two quests at the same NPC must not announce that NPC again.
    local last = self.announced
    local d = distance(last, current)
    if not last or not d or d > MERGE_RADIUS then
        self.announced = current
        if ns.db.announce then
            ns.Print(L.CHAT_NEXT, current.title, ns.GetMapName(current.mapID))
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

--- Sets whether a route is running. `persist` (default true) also records it for
-- the next login; a failed resume must not erase the record.
function Nav:SetActive(active, persist)
    self.active = active
    if persist ~= false and ns.charDB then ns.charDB.active = active end
end

-------------------------------------------------------------------------------
-- Player actions
-------------------------------------------------------------------------------

--- Clears the skip flags of the stop that hands in `questID`.
local function unskipStopOf(questID)
    for _, stop in ipairs(Nav.route) do
        if stopHasQuest(stop, questID) then
            for _, e in ipairs(stop.entries) do Nav.skipped[e.questID] = nil end
            return
        end
    end
    Nav.skipped[questID] = nil
end

--- Plans and starts guiding. Returns false when there is nothing to guide to.
-- @param pinQuestID optional quest whose stop goes first (a skipped stop is taken back)
-- @param resuming   internal: this is the login resume, so a failure keeps the saved flag
function Nav:Start(pinQuestID, resuming)
    if not resuming then resumeUntil = nil end
    refusedRetries, locationRetries = 0, 0
    Scanner:Refresh()
    if not pinQuestID and self.status == "lost" and self.route[1] then
        pinQuestID = self.route[1].key   -- resume where guidance was lost
    end
    if pinQuestID then unskipStopOf(pinQuestID) end
    self:Plan(pinQuestID)
    if not self:Current() and #self.route > 0 then
        -- Only skipped stops are left: starting means taking them back.
        wipe(self.skipped)
        self:Plan()
    end
    if not self:Current() then
        self:SetActive(false, not resuming)
        setStatus("idle")
        return false
    end
    self:SetActive(true)
    self.shownSig = nil
    self:Guide(true)
    self:WatchLocations()   -- the plan above ran before the route was marked active
    return true
end

function Nav:Stop()
    resumeUntil = nil
    self.refusal = nil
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
    -- Re-plan the rest without reshuffling it; skipping another stop keeps the current one first.
    local current = self:Current()
    self:Plan(current and current ~= stop and current.key or nil, true)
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
    refusedRetries, locationRetries = 0, 0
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
            Nav:Plan(current and current.key, true)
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

-- Locations that were missing or weak may be available now. Coalesced: POI updates come in bursts.
local refreshLocations = ns.Coalesce(1, function() Nav:RefreshLocations() end)
local refreshLocationsNow = ns.Coalesce(1, function() Nav:RefreshLocations(true) end)
ns:RegisterEvent("QUEST_POI_UPDATE", function() refreshLocations() end)
ns:On("QUESTIE_READY", function() refreshLocationsNow() end)

-------------------------------------------------------------------------------
-- Resume after login / reload
-------------------------------------------------------------------------------
-- The quest log and quest map data settle some time after login, so the first
-- attempt may find nothing. Keep trying (on quest events, and once at the end)
-- for RESUME_TIMEOUT seconds before giving up; the saved flag survives until then.

local resumeExtended = false

local function attemptResume()
    if not resumeUntil then return end
    local now = GetTime()
    if Nav.active then
        -- Started, but the provider said no (not ready yet): offer it again.
        if Nav.status == "refused" or Nav.status == "noprovider" then Nav:Guide(true) end
    else
        Nav:Start(nil, true)
    end
    if Nav.active and Nav.status == "guiding" then
        resumeUntil = nil
        return
    end
    if now >= resumeUntil then
        -- QuestieDB may still be waiting for Questie; locations can arrive late. Wait once more.
        if not resumeExtended and ns.QuestieSource:State() == "waiting" then
            resumeExtended = true
            resumeUntil = now + RESUME_QUESTIE_WAIT
            C_Timer.After(RESUME_QUESTIE_WAIT + 0.5, attemptResume)
            return
        end
        resumeUntil = nil
        if not Nav.active then ns.charDB.active = false end   -- nothing left to resume
    end
end

local retryResume = ns.Coalesce(0.5, attemptResume)
local function onQuestData() if resumeUntil then retryResume() end end
ns:RegisterEvent("QUEST_LOG_UPDATE", onQuestData)
ns:RegisterEvent("QUEST_POI_UPDATE", onQuestData)
ns:On("QUESTIE_READY", onQuestData)

ns:On("LOGIN", function()
    if ns.charDB.active and ns.db.resume then
        resumeExtended = false
        resumeUntil = GetTime() + RESUME_TIMEOUT
        C_Timer.After(RESUME_DELAY, attemptResume)
        C_Timer.After(RESUME_TIMEOUT + 0.5, attemptResume)
    else
        ns.charDB.active = false
    end
end)
