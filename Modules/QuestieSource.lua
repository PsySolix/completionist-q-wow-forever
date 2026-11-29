-- QuestieSource: optional runtime read of QuestieDB for turn-in locations.
--
-- QuestieDB (the separate data addon) is never copied or bundled: its licence is
-- unsettled and its authors ask consumers not to snapshot it. We read it through
-- its public API only, the way Shortest Path Forever does, and only when it is
-- installed. Without it every call answers nil and the other tiers take over.
--
--   quest finishedBy -> { {npcIDs}, {objectIDs} }
--   npc / object spawns -> { [areaID] = { {x, y}, ... } }   (x, y in 0-100)
--   ZoneDB private tables turn an areaID into a uiMapID (strings of Lua source)
--
-- Several finishers (one per faction) and several spawns are common, so the
-- answer is the candidate nearest the player, filtered to the player's faction.

local _, ns = ...

local CONTRACT = 2             -- QuestieDB accepts a range, so newer additive releases keep working
local MAX_CANDIDATES = 24      -- spawn points considered per quest
local SPAWN_FIELDS = { "spawns", "friendlyToFaction" }

local QuestieSource = {}
ns.QuestieSource = QuestieSource

-- "idle" until first asked; then "ready", "waiting" (Questie still applying its
-- corrections), "missing" (not installed) or "failed" (not the API we expect).
local fit, state = nil, "idle"

-- One of QuestieDB's zone tables, which it keeps as Lua source; nil when it does not read as a table.
local function loadTable(source)
    if type(source) == "table" then return source end
    local chunk = type(source) == "string" and loadstring(source)
    if not chunk then return nil end
    setfenv(chunk, {})
    local ok, value = pcall(chunk)
    return ok and type(value) == "table" and value or nil
end

local function hasMethods(entity, ...)
    if type(entity) ~= "table" then return false end
    for i = 1, select("#", ...) do
        if type(entity[select(i, ...)]) ~= "function" then return false end
    end
    return true
end

-- Questie applies corrections to the database when it finishes starting. Without
-- Questie there is nothing to wait for.
local function questieReady()
    local questie = rawget(_G, "Questie")
    local api = type(questie) == "table" and questie.API
    return type(api) ~= "table" or api.isReady == true
end

local function buildFit()
    local lib = rawget(_G, "LibQuestieDB")
    if lib == nil then return nil, "missing" end
    if type(lib) ~= "table" or type(lib.RequireContract) ~= "function" then return nil, "failed" end
    local called, fits = pcall(lib.RequireContract, CONTRACT)
    if not (called and fits) then return nil, "failed" end
    if not (hasMethods(lib.Quest, "Get") and hasMethods(lib.Npc, "GetAll") and hasMethods(lib.Object, "GetAll")) then
        return nil, "failed"
    end
    local support = lib.Support
    local zoneDB
    if type(support) == "table" and type(support.Get) == "function" then
        local answered, result = pcall(support.Get, "ZoneDB")
        zoneDB = answered and result or nil
    end
    local private = type(zoneDB) == "table" and zoneDB.private
    if type(private) ~= "table" then return nil, "failed" end
    local area, parent = loadTable(private.areaIdToUiMapId), loadTable(private.subZoneToParentZone)
    if not (area and parent) then return nil, "failed" end
    return {
        lib = lib,
        area = area,
        areaOverride = loadTable(private.areaIdToUiMapIdOverride) or {},
        parent = parent,
        parentOverride = loadTable(private.subZoneToParentZoneOverride) or {},
    }
end

--- Current state without forcing a read: "missing", "waiting", "ready", "failed" or "idle".
function QuestieSource:State()
    if state == "idle" then
        if rawget(_G, "LibQuestieDB") == nil then return "missing" end
        return "idle"
    end
    return state
end

--- The contract version QuestieDB reports (for bug reports), or nil.
function QuestieSource:ContractVersion()
    local lib = rawget(_G, "LibQuestieDB")
    return type(lib) == "table" and lib.contractVersion or nil
end

-- Prepared lookup tables, or nil when QuestieDB is absent, unusable or not ready.
local function getFit()
    if state == "failed" or state == "missing" then return nil end
    if fit and questieReady() then return fit end
    if not questieReady() then
        state = "waiting"
        return nil
    end
    local built, failure = buildFit()
    if not built then
        state = failure
        return nil
    end
    fit, state = built, "ready"
    return fit
end

local function areaMap(f, area)
    local map = f.areaOverride[area] or f.area[area]
    if map then return map end
    local parent = f.parentOverride[area] or f.parent[area]
    return parent and (f.areaOverride[parent] or f.area[parent]) or nil
end

local function playerFaction()
    local group = UnitFactionGroup and UnitFactionGroup("player")
    return group == "Alliance" and "A" or group == "Horde" and "H" or nil
end

local function validPercent(v) return type(v) == "number" and v >= 0 and v <= 100 end

-- Appends every spawn of one entity that lands on a known map.
local function collect(f, out, entity, id, finisherID, faction)
    if #out >= MAX_CANDIDATES then return end
    local values = entity.GetAll(id, SPAWN_FIELDS)
    if type(values) ~= "table" then return end
    local spawns, friendly = values[1], values[2]
    -- Objects have no faction field; NPCs friendly to the other side cannot take the quest in.
    if type(friendly) == "string" and friendly ~= "" and friendly ~= "AH" and faction and friendly ~= faction then
        return
    end
    if type(spawns) ~= "table" then return end
    for area, points in pairs(spawns) do
        local map = type(area) == "number" and areaMap(f, area) or nil
        if map and type(points) == "table" then
            for _, spot in ipairs(points) do
                if type(spot) == "table" and validPercent(spot[1]) and validPercent(spot[2]) then
                    out[#out + 1] = { map = map, x = spot[1] / 100, y = spot[2] / 100, finisher = finisherID }
                    if #out >= MAX_CANDIDATES then return end
                end
            end
        end
    end
end

local function locate(f, questID)
    local finishers = f.lib.Quest.Get(questID, "finishedBy")
    if type(finishers) ~= "table" then return end
    local faction = playerFaction()
    local candidates = {}
    for _, id in ipairs(type(finishers[1]) == "table" and finishers[1] or {}) do
        if type(id) == "number" then collect(f, candidates, f.lib.Npc, id, id, faction) end
    end
    for _, id in ipairs(type(finishers[2]) == "table" and finishers[2] or {}) do
        if type(id) == "number" then collect(f, candidates, f.lib.Object, id, -id, nil) end
    end
    if #candidates == 0 then return end
    if #candidates == 1 then
        local c = candidates[1]
        return c.map, c.x, c.y, c.finisher
    end
    -- Several candidates: the one nearest the player (first one when unknown).
    local player = ns.GetPlayerPoint and ns.GetPlayerPoint()
    local best, bestDistance = candidates[1], math.huge
    if player then
        for _, c in ipairs(candidates) do
            local continent, wx, wy = ns.MapToWorld(c.map, c.x, c.y)
            local d
            if not continent then
                d = math.huge
            elseif continent ~= player.continent then
                d = 1e9   -- another continent: only chosen when nothing is closer
            else
                local dx, dy = wx - player.x, wy - player.y
                d = dx * dx + dy * dy
            end
            if d < bestDistance then best, bestDistance = c, d end
        end
    end
    return best.map, best.x, best.y, best.finisher
end

--- Where a quest is handed in, according to QuestieDB.
-- @return mapID, x (0-1), y (0-1), finisherID (NPC id; negative for an object), or nil
function QuestieSource:Locate(questID)
    local f = getFit()
    if not f then return end
    local ok, mapID, x, y, finisher = pcall(locate, f, questID)
    if not ok then
        -- Never let a surprise in someone else's data break the route.
        geterrorhandler()(mapID)
        return
    end
    return mapID, x, y, finisher
end
