-- End-to-end (outside the game): quest log -> scanner -> locator -> planner -> navigator -> provider.
local T = require("tests.lib")
local W = require("tests.wowmock")

local FILES = {
    "Locales/enUS.lua",
    "Core/Init.lua",
    "Data/TurnIns.lua",
    "Modules/RoutePlanner.lua",
    "Modules/QuestScanner.lua",
    "Modules/TurnInLocator.lua",
    "Modules/Waypoints.lua",
    "Modules/Navigator.lua",
}

-- Two zones on continent 1 (1000x1000 yd each, side by side), one zone on continent 2.
local function world()
    W.maps[10] = { continent = 1, ox = 0, oy = 0, w = 1000, h = 1000, name = "Elwynn Forest" }
    W.maps[11] = { continent = 1, ox = 1000, oy = 0, w = 1000, h = 1000, name = "Westfall" }
    W.maps[12] = { continent = 1, ox = 200, oy = 200, w = 100, h = 100, name = "Goldshire", parent = 10, mapType = 5 }
    W.maps[20] = { continent = 2, ox = 0, oy = 0, w = 1000, h = 1000, name = "Durotar" }
end

-- Fake Shortest Path Forever API recording calls.
local function installSPF()
    local spf = { version = 2, minor = 15, calls = {}, cancels = 0, subs = {}, current = nil, ended = nil }
    function spf.NavigateRoute(owner, stops)
        if W.inCombat then return false end
        spf.calls[#spf.calls + 1] = { owner = owner, stops = stops }
        spf.current, spf.ended = 1, nil
        return true
    end
    function spf.Cancel() spf.cancels = spf.cancels + 1; spf.current = nil; spf.ended = "cancelled"; return true end
    function spf.CurrentStop() return spf.current end
    function spf.Ended() return spf.ended end
    function spf.Subscribe(cb) spf.subs[#spf.subs + 1] = cb; return function() end end
    _G.ShortestPathForever = { API = spf }
    return spf
end

local function setup(opts)
    W.reset()
    W.install()
    world()
    _G.ShortestPathForever, _G.TomTom = nil, nil
    _G.CompletionistQDB, _G.CompletionistQCharDB = nil, nil
    local spf = (not opts or opts.spf ~= false) and installSPF() or nil
    local ns = W.loadAddon(FILES)
    ns.UI = { IsShown = function() return false end, Refresh = function() end, Toggle = function() end }
    W.fire("ADDON_LOADED", "CompletionistQ")
    W.player = { mapID = 10, x = 0, y = 0 }
    return ns, spf
end

local function quest(id, title, ready, extra)
    local e = { questID = id, title = title, level = 10, ready = ready }
    for k, v in pairs(extra or {}) do e[k] = v end
    W.log[#W.log + 1] = e
end

local function turnInPOI(id, mapID, x, y)
    W.questMap[id] = mapID
    W.pois[mapID] = W.pois[mapID] or {}
    table.insert(W.pois[mapID], { questID = id, x = x, y = y, isQuestStart = false })
end

-- Like the game: the quest leaves the log, then QUEST_TURNED_IN fires.
local function turnIn(id)
    for i, e in ipairs(W.log) do
        if e.questID == id then table.remove(W.log, i); break end
    end
    W.fire("QUEST_TURNED_IN", id)
end

local function stopIDs(call)
    local out = {}
    for i, s in ipairs(call.stops) do out[i] = table.concat(s.handins, "+") end
    return out
end

T.describe("QuestScanner", function()
    T.it("finds ready quests and skips headers, unfinished, auto-complete, hidden, failed", function()
        local ns = setup()
        W.log[1] = { header = true, title = "Elwynn Forest" }
        quest(1, "Ready one", true)
        quest(2, "Not done", false)
        quest(3, "Auto", true, { autoComplete = true })
        quest(4, "Hidden", true, { hidden = true })
        quest(5, "Failed", true, { failed = true })
        quest(6, "Ready two", true)
        local list = ns.QuestScanner:Get()
        T.eq(#list, 2)
        T.eq(list[1].questID, 1); T.eq(list[2].questID, 6)
    end)

    T.it("reports a change only when the ready set changes", function()
        local ns = setup()
        quest(1, "A", true)
        T.truthy(ns.QuestScanner:Scan())
        T.eq(ns.QuestScanner:Scan(), false)
        W.log[1].ready = false
        T.truthy(ns.QuestScanner:Scan())
        T.eq(#ns.QuestScanner:Get(), 0)
    end)

    T.it("coalesces bursts of QUEST_LOG_UPDATE into one scan, only when wanted", function()
        local ns = setup()
        quest(1, "A", true)
        local fired = 0
        ns:On("READY_CHANGED", function() fired = fired + 1 end)
        for _ = 1, 25 do W.fire("QUEST_LOG_UPDATE") end
        W.runTimers()
        T.eq(fired, 0, "nobody is watching: no scan")
        ns.Navigator.active = true
        for _ = 1, 25 do W.fire("QUEST_LOG_UPDATE") end
        W.runTimers()
        T.eq(fired, 1, "one coalesced scan")
    end)
end)

T.describe("TurnInLocator", function()
    T.it("prefers the turn-in POI over the quest-start pin", function()
        local ns = setup()
        quest(1, "A", true)
        W.questMap[1] = 10
        W.pois[10] = {
            { questID = 1, x = 0.1, y = 0.1, isQuestStart = true },
            { questID = 1, x = 0.5, y = 0.5, isQuestStart = false },
        }
        local loc = ns.TurnInLocator:Locate(1)
        T.eq(loc.source, "poi"); T.near(loc.x, 500); T.eq(loc.continent, 1)
    end)

    T.it("falls back to bundled data, then the start pin, then the waypoint", function()
        local ns = setup()
        ns.TurnInData[2] = { 99, 11, 50, 50 }
        local loc = ns.TurnInLocator:Locate(2)
        T.eq(loc.source, "db"); T.eq(loc.finisherID, 99); T.near(loc.x, 1500)

        W.questMap[3] = 10
        W.pois[10] = { { questID = 3, x = 0.2, y = 0.2, isQuestStart = true } }
        T.eq(ns.TurnInLocator:Locate(3).source, "start")

        W.waypoints[4] = { mapID = 11, x = 0.1, y = 0.1 }
        T.eq(ns.TurnInLocator:Locate(4).source, "waypoint")

        T.eq(ns.TurnInLocator:Locate(5), nil)
    end)

    T.it("keeps a weak answer instead of dropping the stop", function()
        local ns = setup()
        W.waypoints[4] = { mapID = 11, x = 0.1, y = 0.1 }
        T.truthy(ns.TurnInLocator:Locate(4))
        W.waypoints[4] = nil
        W.now = W.now + 30
        T.truthy(ns.TurnInLocator:Locate(4), "still located after the source vanished")
    end)

    T.it("normalises sub-maps to their zone", function()
        local ns = setup()
        turnInPOI(1, 12, 0.5, 0.5)     -- Goldshire micro map inside Elwynn
        local loc = ns.TurnInLocator:Locate(1)
        T.eq(loc.mapID, 12); T.eq(loc.zoneID, 10)
    end)
end)

T.describe("Navigator with Shortest Path Forever", function()
    local function scenario()
        local ns, spf = setup()
        quest(1, "Far", true);        turnInPOI(1, 10, 0.9, 0.0)   -- 900 yd east
        quest(2, "Near", true);       turnInPOI(2, 10, 0.1, 0.0)   -- 100 yd
        quest(3, "Middle", true);     turnInPOI(3, 10, 0.5, 0.0)   -- 500 yd
        quest(4, "Same NPC", true);   turnInPOI(4, 10, 0.5, 0.002) -- 2 yd from #3
        quest(5, "Unfinished", false); turnInPOI(5, 10, 0.3, 0.0)
        quest(6, "Nowhere", true)                                   -- no location at all
        return ns, spf
    end

    T.it("orders stops, merges same-NPC quests and holds each stop", function()
        local ns, spf = scenario()
        ns.Navigator:Start()
        T.eq(#spf.calls, 1)
        T.same(stopIDs(spf.calls[1]), { "2", "3+4", "1" })
        local s = spf.calls[1].stops[1]
        T.eq(s.hold, true); T.eq(s.kind, "turnin"); T.eq(s.map, 10)
        T.eq(spf.calls[1].owner, "CompletionistQ")
        T.eq(#ns.Navigator.unlocated, 1, "quest without location is listed apart")
        T.eq(ns.Navigator.status, "guiding")
    end)

    T.it("advances on turn-in, waits for every quest at a shared stop, finishes cleanly", function()
        local ns, spf = scenario()
        ns.Navigator:Start()

        turnIn(2)
        T.eq(#spf.calls, 2)
        T.same(stopIDs(spf.calls[2]), { "3+4", "1" })

        turnIn(3)
        T.same(stopIDs(spf.calls[3]), { "4", "1" }, "stop stays until both are handed in")

        turnIn(4)
        turnIn(1)
        T.eq(ns.Navigator.active, false)
        T.eq(ns.Navigator.status, "done")
        T.eq(spf.cancels, 1)
    end)

    T.it("does not resubmit an unchanged route", function()
        local ns, spf = scenario()
        ns.Navigator:Start()
        ns.Navigator:Guide()
        ns.Navigator:Guide()
        T.eq(#spf.calls, 1)
    end)

    T.it("skip moves the current stop to the end and out of guidance", function()
        local ns, spf = scenario()
        ns.Navigator:Start()
        ns.Navigator:Skip()
        T.same(stopIDs(spf.calls[2]), { "3+4", "1" })
        local route = ns.Navigator.route
        T.eq(route[#route].skipped, true)
        ns.Navigator:Recalculate()
        T.same(stopIDs(spf.calls[#spf.calls]), { "2", "3+4", "1" }, "recalculate brings it back")
    end)

    T.it("go-next pins a stop first and orders the rest after it", function()
        local ns, spf = scenario()
        ns.Navigator:Start()
        local far
        for _, s in ipairs(ns.Navigator.route) do if s.key == 1 then far = s end end
        ns.Navigator:GoNext(far)
        T.same(stopIDs(spf.calls[#spf.calls]), { "1", "3+4", "2" })
    end)

    T.it("re-plans when a new quest becomes ready, keeping the current stop first", function()
        local ns, spf = scenario()
        ns.Navigator:Start()
        W.log[5].ready = true                       -- 300 yd: between "Near" and "Middle"
        W.fire("QUEST_LOG_UPDATE")
        W.runTimers()
        T.same(stopIDs(spf.calls[#spf.calls]), { "2", "5", "3+4", "1" })
    end)

    T.it("retries after combat when the provider refuses", function()
        local ns, spf = scenario()
        W.inCombat = true
        ns.Navigator:Start()
        T.eq(ns.Navigator.status, "combat")
        T.eq(#spf.calls, 0)
        W.inCombat = false
        W.fire("PLAYER_REGEN_ENABLED")
        T.eq(#spf.calls, 1)
        T.eq(ns.Navigator.status, "guiding")
    end)

    T.it("notices when the player clears the journey", function()
        local ns, spf = scenario()
        ns.Navigator:Start()
        spf.current, spf.ended = nil, "cleared"
        spf.subs[1]({ ended = true })
        T.eq(ns.Navigator.status, "lost")
        T.eq(ns.Navigator.active, false)
        ns.Navigator:Start()
        T.eq(ns.Navigator.status, "guiding")
    end)
end)

T.describe("Navigator edge cases", function()
    T.it("does not start (or announce completion) with nothing to turn in", function()
        local ns, spf = setup()
        quest(1, "Unfinished", false)
        T.eq(ns.Navigator:Start(), false)
        T.eq(ns.Navigator.active, false)
        T.eq(#spf.calls, 0)
        for _, line in ipairs(W.chat) do T.truthy(not line:find("done"), "no completion message") end
    end)

    T.it("counts and distances exclude skipped stops and follow turn-ins", function()
        local ns = setup()
        quest(1, "A", true); turnInPOI(1, 10, 0.1, 0.0)   -- 100 yd
        quest(2, "B", true); turnInPOI(2, 10, 0.3, 0.0)   -- +200
        quest(3, "C", true); turnInPOI(3, 10, 0.6, 0.0)   -- +300
        local nav = ns.Navigator
        nav:Start()
        T.near(nav.total, 600)
        local stops, quests = nav:Counts()
        T.eq(stops, 3); T.eq(quests, 3)

        turnIn(2)                      -- A -> C directly: 100 + 500
        T.near(nav.total, 600)
        T.near(nav.route[2].leg, 500)

        nav:Skip()                                        -- skip A; re-plan from player: C only
        stops, quests = nav:Counts()
        T.eq(stops, 1); T.eq(quests, 1)
        T.near(nav.total, 600)
        T.eq(nav.route[#nav.route].skipped, true)
    end)

    T.it("starts with a chosen stop first", function()
        local ns, spf = setup()
        quest(1, "Far", true);  turnInPOI(1, 10, 0.9, 0.0)
        quest(2, "Near", true); turnInPOI(2, 10, 0.1, 0.0)
        ns.Navigator:Start(1)
        T.same(stopIDs(spf.calls[1]), { "1", "2" })
    end)
end)

T.describe("Navigator with built-in map pin", function()
    T.it("falls back to the native user waypoint and clears only its own pin", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 11, 0.25, 0.75)
        ns.Navigator:Start()
        T.eq(ns.Navigator.provider.key, "native")
        T.eq(W.userWaypoint.uiMapID, 11)
        T.near(W.userWaypoint.position.x, 0.25)

        -- The player replaces the pin with their own; finishing must not remove it.
        W.userWaypoint = UiMapPoint.CreateFromCoordinates(10, 0.4, 0.4)
        turnIn(1)
        T.truthy(W.userWaypoint, "player's own pin kept")
    end)

    T.it("does not re-announce a shared stop after one of its quests is handed in", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.25, 0.75)
        quest(2, "B", true); turnInPOI(2, 10, 0.2501, 0.75)   -- same NPC
        quest(3, "C", true); turnInPOI(3, 10, 0.9, 0.75)
        ns.Navigator:Start()
        turnIn(1)
        local n = 0
        for _, line in ipairs(W.chat) do if line:find("Next turn%-in") then n = n + 1 end end
        T.eq(n, 1, "still at the same NPC")
        turnIn(2)
        n = 0
        for _, line in ipairs(W.chat) do if line:find("Next turn%-in") then n = n + 1 end end
        T.eq(n, 2, "moved on to C")
    end)

    T.it("announces the next stop once", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.25, 0.75)
        ns.Navigator:Start()
        ns.Navigator:Guide(true)
        local n = 0
        for _, line in ipairs(W.chat) do if line:find("Next turn%-in") then n = n + 1 end end
        T.eq(n, 1)
    end)
end)
