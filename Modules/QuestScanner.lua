-- QuestScanner: which quests in the log are ready to turn in.
--
-- Performance: QUEST_LOG_UPDATE fires in bursts. Events only mark the scan
-- dirty; a coalesced refresh runs only while someone cares (route active or
-- window shown), and READY_CHANGED fires only when the ready set really changed.

local _, ns = ...
local L = ns.L

local C_QuestLog = C_QuestLog
local tsort, tconcat, wipe = table.sort, table.concat, wipe

local Scanner = {
    list = {},        -- array of { questID, title, level }
    byID = {},        -- questID -> entry
    signature = "",
    dirty = true,
    unreported = false,   -- the ready set changed and nobody has been told yet (see Consume)
    turnedIn = {},    -- questID -> true between QUEST_TURNED_IN and the quest leaving the log
}
ns.QuestScanner = Scanner

local scratchIDs = {}
local scratchParts = {}
local scratchPresent = {}

local function isReady(questID)
    local ready = C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(questID)
    if ready == nil then ready = C_QuestLog.IsComplete(questID) end
    if not ready then return false end
    if C_QuestLog.IsFailed and C_QuestLog.IsFailed(questID) then return false end
    return true
end

--- Rescans the log. Returns true when the ready set (or a ready quest's title) changed.
function Scanner:Scan()
    self.dirty = false
    wipe(scratchIDs)
    wipe(scratchPresent)
    local n = C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, n do
        -- GetQuestIDForLogIndex avoids building an info table for every entry;
        -- headers report 0/nil. Only ready quests pay for GetInfo.
        local questID = C_QuestLog.GetQuestIDForLogIndex(i)
        if questID and questID > 0 then
            scratchPresent[questID] = true
            -- QUEST_TURNED_IN can arrive while the quest is still listed as complete.
            if not self.turnedIn[questID] and isReady(questID) then
                local info = C_QuestLog.GetInfo(i)
                -- Auto-complete quests finish from the quest tracker; no NPC visit needed.
                if info and not info.isHeader and not info.isHidden and not info.isAutoComplete then
                    scratchIDs[#scratchIDs + 1] = questID
                    local entry = self.byID[questID]
                    if not entry then
                        entry = { questID = questID }
                    end
                    local title = info.title
                    if not title or title == "" then
                        -- Quest data may not be loaded yet; the API can still know the name.
                        title = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
                        if title == "" then title = nil end
                    end
                    entry.title = title
                    entry.level = info.level
                    entry.seen = true
                    self.byID[questID] = entry
                end
            end
        end
    end
    -- A handed-in quest is forgotten once it has left the log.
    for id in pairs(self.turnedIn) do
        if not scratchPresent[id] then self.turnedIn[id] = nil end
    end

    tsort(scratchIDs)
    -- The signature covers the title too, so a name that loads late refreshes the route.
    wipe(scratchParts)
    for k = 1, #scratchIDs do
        local id = scratchIDs[k]
        scratchParts[k] = id .. ":" .. (self.byID[id].title or "")
    end
    local sig = tconcat(scratchParts, "\n")
    if sig == self.signature then
        for _, e in pairs(self.byID) do e.seen = nil end
        return false
    end
    self.signature = sig
    self.unreported = true

    -- Rebuild list from byID, dropping quests no longer ready.
    wipe(self.list)
    for id, e in pairs(self.byID) do
        if e.seen then
            e.seen = nil
            self.list[#self.list + 1] = e
        else
            self.byID[id] = nil
        end
    end
    tsort(self.list, function(a, b) return a.questID < b.questID end)
    return true
end

--- Returns the current ready list, scanning first if the log changed.
function Scanner:Get()
    if self.dirty then self:Scan() end
    return self.list
end

function Scanner:GetCount()
    return #self:Get()
end

function Scanner:IsReady(questID)
    if self.dirty then self:Scan() end
    return self.byID[questID] ~= nil
end

function Scanner:PrintReady()
    local list = self:Get()
    if #list == 0 then
        ns.Print(L.CHAT_NONE_READY)
        return
    end
    ns.Print(L.CHAT_READY_HEADER, #list)
    local Locator = ns.TurnInLocator
    for _, e in ipairs(list) do
        local loc = Locator and Locator:Locate(e.questID)
        local where = loc and ("%s %.1f, %.1f [%s]"):format(ns.GetMapName(loc.mapID), loc.mapX * 100, loc.mapY * 100, loc.source)
            or "?"
        DEFAULT_CHAT_FRAME:AddMessage(("  [%d] %s  |cff9d9d9d%d - %s|r"):format(e.level or 0, e.title or "?", e.questID, where))
    end
end

-- Interest: scanning only matters while a route runs or the window is open.
function Scanner:IsWanted()
    return (ns.Navigator and ns.Navigator.active) or (ns.UI and ns.UI:IsShown())
end

--- True once per change of the ready set. A quick read (tooltip, report) may rescan
-- before the coalesced refresh runs; the change still has to be announced exactly once.
function Scanner:Consume()
    local changed = self.unreported
    self.unreported = false
    return changed
end

local refresh = ns.Coalesce(0.3, function()
    if not Scanner:IsWanted() then return end
    if Scanner.dirty then Scanner:Scan() end
    if Scanner:Consume() then ns:Fire("READY_CHANGED") end
end)

local function markDirty()
    Scanner.dirty = true
    -- Nobody is looking: just remember the log changed; the next open/Start rescans.
    if Scanner:IsWanted() then refresh() end
end

ns:RegisterEvent("QUEST_LOG_UPDATE", markDirty)
ns:RegisterEvent("QUEST_ACCEPTED", function(_, questID)
    -- A repeatable quest accepted again is a new instance. The payload is just the quest id.
    if questID then Scanner.turnedIn[questID] = nil end
    markDirty()
end)
ns:RegisterEvent("QUEST_REMOVED", markDirty)
ns:RegisterEvent("QUEST_TURNED_IN", function(_, questID)
    if questID then Scanner.turnedIn[questID] = true end
    markDirty()
end)
ns:RegisterEvent("UNIT_QUEST_LOG_CHANGED", function(_, unit)
    if unit == "player" then markDirty() end
end)

--- Forces a refresh now (window opened, route started).
function Scanner:Refresh()
    self:Scan()
    if self:Consume() then ns:Fire("READY_CHANGED") end
end
