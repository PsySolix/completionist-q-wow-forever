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
local MAX_CANDIDATES = 200     -- spawn points considered per quest (generous: pairs() order must not drop the nearest)
local READY_WAIT = 60          -- seconds to wait for Questie's corrections before reading the database as it stands
local SPAWN_FIELDS = { "spawns", "friendlyToFaction" }

local QuestieSource = {}
ns.QuestieSource = QuestieSource

-- "idle" until first asked; then "ready", "waiting" (Questie still applying its
-- corrections), "missing" (not installed) or "failed" (not the API we expect).
local fit, state = nil, "idle"
local waitStarted, gaveUpWaiting = false, false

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
local function questieAPI()
    local questie = rawget(_G, "Questie")
    local api = type(questie) == "table" and questie.API
    return type(api) == "table" and api or nil
end

local function questieReady()
    local api = questieAPI()
    return api == nil or api.isReady == true or gaveUpWaiting
end

-- Questie says when it is done (its callback), and if it never does we read the database
-- as it stands after READY_WAIT seconds. Either way the rest of the addon is told, so
-- quests that had no location can be located again.
local function watchQuestie()
    if waitStarted then return end
    waitStarted = true
    local api = questieAPI()
    if api and type(api.RegisterOnReady) == "function" then
        pcall(api.RegisterOnReady, function() ns:Fire("QUESTIE_READY") end)
    end
    C_Timer.After(READY_WAIT, function()
        if not questieReady() then
            gaveUpWaiting = true
            ns:Fire("QUESTIE_READY")
        end
    end)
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
        watchQuestie()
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
                    local x, y = spot[1] / 100, spot[2] / 100
                    -- Some area ids exist only for instance routing and have no map the game can place.
                    local continent, wx, wy = ns.MapToWorld(map, x, y)
                    if continent then
                        out[#out + 1] = {
                            map = map, x = x, y = y, finisher = finisherID,
                            continent = continent, wx = wx, wy = wy,
                        }
                        if #out >= MAX_CANDIDATES then return end
                    end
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
            local d
            if c.continent ~= player.continent then
                d = 1e9   -- another continent: only chosen when nothing is closer
            else
                local dx, dy = c.wx - player.x, c.wy - player.y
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
        -- Never let a surprise in someone else's data break the route; report it once, then stop asking.
        state = "failed"
        geterrorhandler()(mapID)
        return
    end
    return mapID, x, y, finisher
end
