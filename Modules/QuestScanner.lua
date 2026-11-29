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
}
ns.QuestScanner = Scanner

local scratchIDs = {}

local function isReady(questID)
    local ready = C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(questID)
    if ready == nil then ready = C_QuestLog.IsComplete(questID) end
    if not ready then return false end
    if C_QuestLog.IsFailed and C_QuestLog.IsFailed(questID) then return false end
    return true
end

--- Rescans the log. Returns true when the ready set changed.
function Scanner:Scan()
    self.dirty = false
    wipe(scratchIDs)
    local n = C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, n do
        -- GetQuestIDForLogIndex avoids building an info table for every entry;
        -- headers report 0/nil. Only ready quests pay for GetInfo.
        local questID = C_QuestLog.GetQuestIDForLogIndex(i)
        if questID and questID > 0 and isReady(questID) then
            local info = C_QuestLog.GetInfo(i)
            -- Auto-complete quests finish from the quest tracker; no NPC visit needed.
            if info and not info.isHeader and not info.isHidden and not info.isAutoComplete then
                scratchIDs[#scratchIDs + 1] = questID
                local entry = self.byID[questID]
                if not entry then
                    entry = { questID = questID }
                end
                entry.title = info.title
                entry.level = info.level
                entry.seen = true
                self.byID[questID] = entry
            end
        end
    end

    tsort(scratchIDs)
    local sig = tconcat(scratchIDs, ",")
    if sig == self.signature then
        for _, e in pairs(self.byID) do e.seen = nil end
        return false
    end
    self.signature = sig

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

local refresh = ns.Coalesce(0.3, function()
    if not Scanner.dirty or not Scanner:IsWanted() then return end
    if Scanner:Scan() then ns:Fire("READY_CHANGED") end
end)

local function markDirty()
    Scanner.dirty = true
    refresh()
end

ns:RegisterEvent("QUEST_LOG_UPDATE", markDirty)
ns:RegisterEvent("QUEST_ACCEPTED", markDirty)
ns:RegisterEvent("QUEST_REMOVED", markDirty)
ns:RegisterEvent("QUEST_TURNED_IN", markDirty)
ns:RegisterEvent("UNIT_QUEST_LOG_CHANGED", function(_, unit)
    if unit == "player" then markDirty() end
end)

--- Forces a refresh now (window opened, route started).
function Scanner:Refresh()
    if self:Scan() then ns:Fire("READY_CHANGED") end
end
