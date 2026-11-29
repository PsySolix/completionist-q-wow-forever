-- TurnInLocator: questID -> turn-in location.
--
-- Order of preference (live client first; Forever may differ from Classic data):
--   1. "poi"       the quest's turn-in POI from C_QuestLog.GetQuestsOnMap
--   2. "questiedb" QuestieDB read at runtime when it is installed (Modules/QuestieSource.lua)
--   3. "db"        small bundled table (Data/TurnIns.lua; empty unless hand-checked rows are added)
--   4. "start"     the quest-start pin (many quests start and end at one NPC)
--   5. "waypoint"  C_QuestLog.GetNextWaypoint (may still describe the last objective)
-- This mirrors what Shortest Path Forever found works on the Forever client.
--
-- Strong results (poi, questiedb, db) are cached until the quest leaves the log or
-- the game says its POIs changed (QUEST_POI_UPDATE). Weak results and misses are
-- re-checked at most every MISS_RETRY seconds.

local _, ns = ...

local C_QuestLog, GetQuestUiMapID, GetTime = C_QuestLog, GetQuestUiMapID, GetTime

local MISS_RETRY = 10

local Locator = {
    cache = {},     -- questID -> location
    misses = {},    -- questID -> GetTime() of last miss
}
ns.TurnInLocator = Locator

-- Per-batch memo of GetQuestsOnMap so N quests on one map cost one call.
local poiMemo = {}
local inBatch = false

function Locator:BeginBatch()
    inBatch = true
end

function Locator:EndBatch()
    inBatch = false
    wipe(poiMemo)
end

local function questsOnMap(mapID)
    if inBatch then
        local pois = poiMemo[mapID]
        if pois == nil then
            pois = C_QuestLog.GetQuestsOnMap(mapID) or false
            poiMemo[mapID] = pois
        end
        return pois or nil
    end
    return C_QuestLog.GetQuestsOnMap(mapID)
end

local function validPoint(mapID, x, y)
    return type(mapID) == "number" and mapID > 0
        and type(x) == "number" and x >= 0 and x <= 1
        and type(y) == "number" and y >= 0 and y <= 1
end

-- A data answer is only worth taking if the game can place it: otherwise it would replace
-- a usable start pin or waypoint and leave the quest with no location at all.
local function projectable(mapID, x, y)
    return validPoint(mapID, x, y) and ns.MapToWorld(mapID, x, y) ~= nil
end

-- Returns mapID, x, y, source from the client's quest POIs.
local function fromPOI(questID)
    if not GetQuestUiMapID then return end
    -- Forever's GetQuestUiMapID takes (questID, ignoreWaypoint).
    local mapID = GetQuestUiMapID(questID, true)
    if not mapID or mapID <= 0 then mapID = GetQuestUiMapID(questID, false) end
    if not mapID or mapID <= 0 then return end
    local pois = questsOnMap(mapID)
    if not pois then return end
    local sx, sy
    for i = 1, #pois do
        local poi = pois[i]
        -- Blizzard's own provider skips map-indicator quests; their pins are not turn-ins.
        if poi.questID == questID and not poi.isMapIndicatorQuest and validPoint(mapID, poi.x, poi.y) then
            if not poi.isQuestStart then
                return mapID, poi.x, poi.y, "poi"
            end
            sx, sy = sx or poi.x, sy or poi.y
        end
    end
    if sx then return mapID, sx, sy, "start" end
end

-- Bundled data: [questID] = { finisherID, uiMapID, x, y } with x/y in 0-100.
-- finisherID > 0 is an NPC, < 0 an object.
local function fromDB(questID)
    local data = ns.TurnInData
    local row = data and data[questID]
    if not row then return end
    local mapID, x, y = row[2], row[3] / 100, row[4] / 100
    if projectable(mapID, x, y) then return mapID, x, y, "db", row[1] end
end

local function fromWaypoint(questID)
    if not C_QuestLog.GetNextWaypoint then return end
    local mapID, x, y = C_QuestLog.GetNextWaypoint(questID)
    if validPoint(mapID, x, y) then return mapID, x, y, "waypoint" end
end

local function fromQuestie(questID)
    local qMap, qx, qy, qFinisher = ns.QuestieSource:Locate(questID)
    if qMap and projectable(qMap, qx, qy) then return qMap, qx, qy, "questiedb", qFinisher end
end

local function resolve(questID)
    local mapID, x, y, source, finisherID = fromPOI(questID)
    if source ~= "poi" then
        -- Better than a quest-start pin or a stale waypoint: where the data says it is handed in.
        local dMap, dx, dy, dSource, dFinisher = fromQuestie(questID)
        if not dMap then dMap, dx, dy, dSource, dFinisher = fromDB(questID) end
        if dMap then
            mapID, x, y, source, finisherID = dMap, dx, dy, dSource, dFinisher
        end
    end
    if not mapID then
        mapID, x, y, source = fromWaypoint(questID)
    end
    return mapID, x, y, source, finisherID
end

--- Returns a location table or nil:
-- { questID, mapID, mapX, mapY, zoneID, continent, x, y, source, finisherID? }
-- (x, y are world yards; mapX, mapY are 0-1 on mapID)
function Locator:Locate(questID)
    local now = GetTime()
    local cached = self.cache[questID]
    if cached and (not cached.expires or now < cached.expires) then return cached end
    local missed = self.misses[questID]
    if not cached and missed and now - missed < MISS_RETRY then return end

    local mapID, mx, my, source, finisherID = resolve(questID)
    local continent, wx, wy
    if mapID then continent, wx, wy = ns.MapToWorld(mapID, mx, my) end
    if not continent then
        if cached then
            -- Keep the weaker answer we had rather than losing the stop.
            cached.expires = now + MISS_RETRY
            return cached
        end
        self.misses[questID] = now
        return
    end
    self.misses[questID] = nil
    local loc = {
        questID = questID,
        mapID = mapID, mapX = mx, mapY = my,
        zoneID = ns.GetZoneMapID(mapID),
        continent = continent, x = wx, y = wy,
        source = source,
        finisherID = finisherID,
    }
    -- A waypoint or start pin may improve once map data loads: re-check later.
    if source ~= "poi" and source ~= "db" and source ~= "questiedb" then
        loc.expires = now + MISS_RETRY
    end
    self.cache[questID] = loc
    return loc
end

function Locator:Forget(questID)
    self.cache[questID] = nil
    self.misses[questID] = nil
end

local function forget(_, questID) Locator:Forget(questID) end
ns:RegisterEvent("QUEST_REMOVED", forget)
ns:RegisterEvent("QUEST_TURNED_IN", forget)
-- Phasing, moving NPCs and map data loading change POIs: Blizzard's own provider
-- refreshes on QUEST_POI_UPDATE, so cached answers are dropped here too. The route
-- keeps what it has until the next plan asks again.
local function invalidate()
    wipe(Locator.cache)
    wipe(Locator.misses)
end
ns:RegisterEvent("QUEST_POI_UPDATE", invalidate)
ns:RegisterEvent("ZONE_CHANGED_NEW_AREA", invalidate)
ns:On("QUESTIE_READY", invalidate)   -- QuestieDB can answer now (or has been waited on long enough)
