-- A small fake of the WoW API surface the non-UI modules touch.
-- Not a simulator: just enough state to drive the modules from tests.

local M = {}

local frames, timers = {}, {}
M.chat = {}
M.now = 100

-- World: maps[uiMapID] = { continent, ox, oy, w, h, name, parent, mapType }
-- World yards = origin + normalized * size.
M.maps = {}
M.player = nil          -- { mapID, x, y }
M.log = {}              -- array of { questID, title, level, header, ready, autoComplete, hidden, failed }
M.pois = {}             -- mapID -> array of { questID, x, y, isQuestStart }
M.questMap = {}         -- questID -> uiMapID
M.waypoints = {}        -- questID -> { mapID, x, y }
M.inCombat = false
M.userWaypoint = nil
M.faction = "Alliance"
M.errors = {}           -- errors routed to the error handler (the test harness fails a test that leaves any)
M.swallowErrors = false -- true: a test expects errors and checks M.errors itself
M.addons = {}           -- addon name -> { loaded = bool, version = string }

local function vec(x, y)
    return {
        x = x, y = y,
        SetXY = function(self, a, b) self.x, self.y = a, b end,
        GetXY = function(self) return self.x, self.y end,
    }
end

function M.install()
    _G.CreateVector2D = vec
    _G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    _G.tinsert = table.insert
    _G.GetTime = function() return M.now end
    _G.InCombatLockdown = function() return M.inCombat end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { IG_QUEST_LIST_COMPLETE = 1 }
    _G.SlashCmdList = {}
    _G.Enum = { UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5 } }
    _G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) M.chat[#M.chat + 1] = msg end }
    _G.geterrorhandler = function()
        return function(err) M.errors[#M.errors + 1] = err end
    end
    _G.GetBuildInfo = function() return "1.60.1", "71139", "Nov 1 2026", 16001 end
    _G.GetLocale = function() return "enUS" end
    _G.UnitFactionGroup = function() return M.faction end
    _G.C_AddOns = {
        IsAddOnLoaded = function(name) local a = M.addons[name]; return a and a.loaded or false end,
        GetAddOnMetadata = function(name, field)
            local a = M.addons[name]
            if name == "CompletionistQ" and field == "Version" then return a and a.version or "@project-version@" end
            return a and a[field] or nil
        end,
    }

    _G.CreateFrame = function()
        local f = { events = {}, scripts = {} }
        function f:RegisterEvent(e) self.events[e] = true end
        function f:UnregisterEvent(e) self.events[e] = nil end
        function f:SetScript(name, fn) self.scripts[name] = fn end
        frames[#frames + 1] = f
        return f
    end

    -- Timers honour their delay on a simulated clock (M.now). runTimers() runs the short ones
    -- (coalescing delays, up to SHORT seconds ahead); M.advance(seconds) moves time and runs
    -- everything that falls due, in order, including timers scheduled meanwhile.
    _G.C_Timer = {
        After = function(delay, fn) timers[#timers + 1] = { at = M.now + (delay or 0), fn = fn } end,
        NewTimer = function(delay, fn)
            timers[#timers + 1] = { at = M.now + (delay or 0), fn = fn }
            return { Cancel = function() end }
        end,
        NewTicker = function() return { Cancel = function() end } end,
    }

    _G.C_Map = {
        GetWorldPosFromMapPos = function(mapID, v)
            local m = M.maps[mapID]
            if not m then return nil end
            return m.continent, vec(m.ox + v.x * m.w, m.oy + v.y * m.h)
        end,
        GetMapPosFromWorldPos = function(continent, v, mapID)
            local m = M.maps[mapID]
            if not m or m.continent ~= continent then return nil end
            return mapID, vec((v.x - m.ox) / m.w, (v.y - m.oy) / m.h)
        end,
        GetBestMapForUnit = function() return M.player and M.player.mapID end,
        GetPlayerMapPosition = function(mapID)
            if not M.player or M.player.mapID ~= mapID then return nil end
            return vec(M.player.x, M.player.y)
        end,
        GetMapInfo = function(mapID)
            local m = M.maps[mapID]
            if not m then return nil end
            return { mapID = mapID, name = m.name, parentMapID = m.parent or 0, mapType = m.mapType or 3 }
        end,
        CanSetUserWaypointOnMap = function(mapID) return M.maps[mapID] ~= nil end,
        SetUserWaypoint = function(p) M.userWaypoint = p end,
        HasUserWaypoint = function() return M.userWaypoint ~= nil end,
        GetUserWaypoint = function() return M.userWaypoint end,
        ClearUserWaypoint = function() M.userWaypoint = nil end,
    }
    _G.UiMapPoint = {
        CreateFromCoordinates = function(mapID, x, y) return { uiMapID = mapID, position = vec(x, y) } end,
    }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }

    local function entry(i) return M.log[i] end
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return #M.log end,
        GetQuestIDForLogIndex = function(i)
            local e = entry(i)
            if not e or e.header then return 0 end
            return e.questID
        end,
        GetInfo = function(i)
            local e = entry(i)
            if not e then return nil end
            return {
                questID = e.questID or 0, title = e.title, level = e.level or 1,
                isHeader = e.header or false, isHidden = e.hidden or false,
                isAutoComplete = e.autoComplete or false,
            }
        end,
        ReadyForTurnIn = function(id)
            for _, e in ipairs(M.log) do if e.questID == id then return e.ready or false end end
            return false
        end,
        IsComplete = function(id)
            for _, e in ipairs(M.log) do if e.questID == id then return e.ready or false end end
            return false
        end,
        IsFailed = function(id)
            for _, e in ipairs(M.log) do if e.questID == id then return e.failed or false end end
            return false
        end,
        GetQuestsOnMap = function(mapID) return M.pois[mapID] end,
        GetTitleForQuestID = function(id)
            for _, e in ipairs(M.log) do if e.questID == id then return e.apiTitle end end
        end,
        GetNextWaypoint = function(id)
            local w = M.waypoints[id]
            if w then return w.mapID, w.x, w.y end
        end,
    }
    _G.GetQuestUiMapID = function(id) return M.questMap[id] or 0 end
end

function M.fire(event, ...)
    for _, f in ipairs(frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

local SHORT = 2

local function earliest(limit)
    local best, bestIndex
    for i, t in ipairs(timers) do
        if t.at <= limit and (not best or t.at < best.at) then best, bestIndex = t, i end
    end
    return best, bestIndex
end

-- Runs timers due within SHORT seconds of now (the clock does not move).
function M.runTimers()
    local guard = 0
    while guard < 500 do
        local t, i = earliest(M.now + SHORT)
        if not t then return end
        table.remove(timers, i)
        t.fn()
        guard = guard + 1
    end
end

-- Moves the clock forward, running every timer that falls due on the way.
function M.advance(seconds)
    local target = M.now + seconds
    local guard = 0
    while guard < 2000 do
        local t, i = earliest(target)
        if not t then break end
        table.remove(timers, i)
        if t.at > M.now then M.now = t.at end
        t.fn()
        guard = guard + 1
    end
    M.now = target
end

function M.reset()
    M.chat, M.log, M.pois, M.questMap, M.waypoints = {}, {}, {}, {}, {}
    M.player, M.userWaypoint, M.inCombat = nil, nil, false
    M.faction, M.errors, M.swallowErrors, M.addons = "Alliance", {}, false, {}
    timers = {}
end

--- The files CompletionistQ.toc lists, in load order, so tests load exactly what the game loads.
-- A file missing from the TOC (or listed in the wrong order) then fails here, not in the game.
function M.addonFiles(opts)
    local files = {}
    for _, path in ipairs(dofile("tests/api_scan.lua").tocFiles("CompletionistQ.toc")) do
        if not (opts and opts.noUI and path:find("^UI/")) then files[#files + 1] = path end
    end
    return files
end

--- Loads the addon's non-UI files into a fresh namespace, like the client does.
function M.loadAddon(files)
    frames = {}
    local ns = {}
    for _, path in ipairs(files) do
        local chunk = assert(loadfile(path))
        chunk("CompletionistQ", ns)
    end
    return ns
end

return M
