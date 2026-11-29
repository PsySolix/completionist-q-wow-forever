-- End-to-end (outside the game): quest log -> scanner -> locator -> planner -> navigator -> provider.
local T = require("tests.lib")
local W = require("tests.wowmock")

local FILES = {
    "Locales/enUS.lua",
    "Core/Init.lua",
    "Data/TurnIns.lua",
    "Modules/RoutePlanner.lua",
    "Modules/QuestScanner.lua",
    "Modules/QuestieSource.lua",
    "Modules/TurnInLocator.lua",
    "Modules/Waypoints.lua",
    "Modules/Navigator.lua",
    "Modules/Report.lua",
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
        if spf.refuse then return false, spf.refuse end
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
    _G.ShortestPathForever, _G.TomTom, _G.LibQuestieDB, _G.Questie = nil, nil, nil, nil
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

-------------------------------------------------------------------------------
-- Batch 1: robustness
-------------------------------------------------------------------------------

local function chatCount(pattern)
    local n = 0
    for _, line in ipairs(W.chat) do if line:find(pattern) then n = n + 1 end end
    return n
end

T.describe("Event dispatch", function()
    T.it("one failing handler does not stop the ones after it, and the error is reported", function()
        local ns = setup()
        W.swallowErrors = true
        local ran = false
        ns:RegisterEvent("TEST_EVENT", function() error("boom") end)
        ns:RegisterEvent("TEST_EVENT", function() ran = true end)
        W.fire("TEST_EVENT")
        T.truthy(ran, "later handler still ran")
        T.eq(#W.errors, 1)
        T.truthy(W.errors[1]:find("boom", 1, true))
    end)

    T.it("a failing internal-message handler is isolated the same way", function()
        local ns = setup()
        W.swallowErrors = true
        local ran = false
        ns:On("TEST_MESSAGE", function() error("bad") end)
        ns:On("TEST_MESSAGE", function() ran = true end)
        ns:Fire("TEST_MESSAGE")
        T.truthy(ran); T.eq(#W.errors, 1)
    end)
end)

T.describe("Resume after login", function()
    T.it("keeps trying while quest data loads, then resumes", function()
        local ns = setup({ spf = false })
        ns.charDB.active = true
        W.fire("PLAYER_LOGIN")
        W.runTimers()                                -- first attempts: the log is still empty
        T.eq(ns.Navigator.active, false)
        T.eq(ns.charDB.active, true, "the saved flag survives a failed attempt")

        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)   -- data arrives
        W.fire("QUEST_LOG_UPDATE")
        W.runTimers()
        T.eq(ns.Navigator.active, true)
        T.eq(ns.charDB.active, true)
        T.eq(ns.Navigator.status, "guiding")
    end)

    T.it("gives up quietly after the timeout when nothing is left to resume", function()
        local ns = setup({ spf = false })
        ns.charDB.active = true
        W.fire("PLAYER_LOGIN")
        W.runTimers()
        W.now = W.now + 30
        W.fire("QUEST_LOG_UPDATE")
        W.runTimers()
        T.eq(ns.charDB.active, false)
        T.eq(ns.Navigator.active, false)
        T.eq(#W.chat, 0, "no message")
    end)

    T.it("does not resume when the setting is off", function()
        local ns = setup({ spf = false })
        ns.db.resume = false
        ns.charDB.active = true
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        W.fire("PLAYER_LOGIN")
        W.runTimers()
        T.eq(ns.Navigator.active, false)
        T.eq(ns.charDB.active, false)
    end)

    T.it("a manual start during the wait takes over", function()
        local ns = setup({ spf = false })
        ns.charDB.active = true
        W.fire("PLAYER_LOGIN")
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        T.truthy(ns.Navigator:Start())
        W.runTimers()
        T.eq(ns.Navigator.active, true)
    end)
end)

T.describe("Skipped stops", function()
    T.it("skipping the only stop does not claim the route is done", function()
        local ns = setup({ spf = false })
        quest(1, "Only", true); turnInPOI(1, 10, 0.3, 0.3)
        local nav = ns.Navigator
        nav:Start()
        nav:Skip()
        T.eq(nav.status, "skipped")
        T.eq(nav.active, true)
        T.eq(#nav.route, 1)
        T.eq(chatCount("All turn%-ins done"), 0)
        T.eq(chatCount("Only skipped stops"), 1)
        T.eq(W.userWaypoint, nil, "the pin for the skipped stop is gone")
        nav:Guide()
        T.eq(chatCount("Only skipped stops"), 1, "said once")
    end)

    T.it("Start takes skipped stops back", function()
        local ns = setup({ spf = false })
        quest(1, "Only", true); turnInPOI(1, 10, 0.3, 0.3)
        local nav = ns.Navigator
        nav:Start(); nav:Skip(); nav:Stop()
        T.eq(nav:Start(), true)
        T.eq(nav.status, "guiding")
    end)

    T.it("starting at a skipped stop takes it back and puts it first", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.1, 0.0)
        quest(2, "B", true); turnInPOI(2, 10, 0.8, 0.0)
        local nav = ns.Navigator
        nav:Start()
        local b = nav.route[2]
        nav:Skip(b)
        nav:Stop()
        T.eq(nav:Start(2), true)
        T.eq(nav.route[1].key, 2)
        T.eq(nav.route[1].skipped, nil)
    end)

    T.it("finishing the last open stop with skipped ones left says so instead of 'done'", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.1, 0.0)
        quest(2, "B", true); turnInPOI(2, 10, 0.8, 0.0)
        local nav = ns.Navigator
        nav:Start()
        nav:Skip(nav.route[2])
        turnIn(1)
        T.eq(nav.status, "skipped")
        T.eq(chatCount("All turn%-ins done"), 0)
    end)
end)

T.describe("Turn-in event ordering", function()
    T.it("a quest just handed in is not a ready stop even while the log still lists it", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        quest(2, "B", true); turnInPOI(2, 10, 0.6, 0.6)
        ns.Navigator:Start()
        W.fire("QUEST_TURNED_IN", 1)                 -- log not updated yet
        ns.QuestScanner:Scan()                       -- an unrelated rescan lands here
        T.eq(#ns.QuestScanner:Get(), 1)
        T.eq(ns.QuestScanner:IsReady(1), false)
        T.eq(#ns.Navigator.route, 1)
        -- The log catches up; the flag is dropped once the quest is gone.
        table.remove(W.log, 1)
        ns.QuestScanner:Scan()
        T.eq(ns.QuestScanner.turnedIn[1], nil)
    end)

    T.it("a repeatable quest accepted again counts again", function()
        local ns = setup({ spf = false })
        quest(1, "Daily", true); turnInPOI(1, 10, 0.3, 0.3)
        W.fire("QUEST_TURNED_IN", 1)
        ns.QuestScanner:Scan()
        T.eq(ns.QuestScanner:IsReady(1), false)
        W.fire("QUEST_ACCEPTED", 1)                  -- new instance
        ns.QuestScanner:Scan()
        T.eq(ns.QuestScanner:IsReady(1), true)
    end)
end)

T.describe("Quest titles", function()
    T.it("falls back to the API's name, then to 'Quest <id>', and refreshes when a name loads", function()
        local ns = setup({ spf = false })
        quest(1, "", true, { apiTitle = "From the API" }); turnInPOI(1, 10, 0.2, 0.2)
        quest(2, "", true); turnInPOI(2, 10, 0.7, 0.7)
        ns.QuestScanner:Scan()
        T.eq(ns.QuestScanner.byID[1].title, "From the API")
        ns.Navigator:Plan()
        local labels = {}
        for _, stop in ipairs(ns.Navigator.route) do labels[stop.key] = stop.title end
        T.eq(labels[1], "From the API")
        T.eq(labels[2], "Quest 2")

        W.log[2].title = "Real name"                 -- data arrives
        T.eq(ns.QuestScanner:Scan(), true, "a changed title counts as a change")
        T.eq(ns.QuestScanner:Scan(), false)
    end)

    T.it("merged stops keep a plain title and a separate count", function()
        local ns = setup({ spf = false })
        quest(1, "Near", true); turnInPOI(1, 10, 0.3, 0.3)
        quest(2, "Same NPC", true); turnInPOI(2, 10, 0.3001, 0.3)
        ns.Navigator:Plan()
        local stop = ns.Navigator.route[1]
        T.eq(stop.extra, 1)
        T.eq(stop.title, "Near")
        T.eq(stop.label, "Near (+1 more)")
        T.truthy(not stop.label:find("|c", 1, true))
    end)
end)

T.describe("Shortest Path Forever provider details", function()
    T.it("sends plain titles and a fresh table on every call", function()
        local ns, spf = setup()
        quest(1, "Near", true); turnInPOI(1, 10, 0.1, 0.0)
        quest(2, "Same NPC", true); turnInPOI(2, 10, 0.1001, 0.0)
        quest(3, "Far", true); turnInPOI(3, 10, 0.9, 0.0)
        ns.Navigator:Start()
        turnIn(1); turnIn(2)
        T.truthy(#spf.calls >= 2)
        T.truthy(spf.calls[1].stops ~= spf.calls[2].stops, "not the same table")
        T.eq(spf.calls[1].stops[1].title, "Near (+1 more)")
        for _, call in ipairs(spf.calls) do
            for _, stop in ipairs(call.stops) do
                T.truthy(not stop.title:find("|c", 1, true), "no colour codes in another addon's UI")
            end
        end
    end)

    T.it("shows why the route was refused", function()
        local ns, spf = setup()
        spf.refuse = "invalid"
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        ns.Navigator:Start()
        T.eq(ns.Navigator.status, "refused")
        T.eq(ns.Navigator.refusal, "invalid")
        T.eq(chatCount("refused the route %(invalid%)"), 1, "the hint is printed once")
        ns.Navigator:Guide(true)
        T.eq(chatCount("refused the route"), 1, "not again on a retry")
        spf.refuse = nil
        ns.Navigator:Guide(true)
        T.eq(ns.Navigator.status, "guiding")
        T.eq(ns.Navigator.refusal, nil)
    end)

    T.it("an unexplained refusal outside combat is 'refused', inside combat it waits", function()
        local ns, spf = setup()
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        spf.refuse = ""
        spf.NavigateRoute = function() return false end
        ns.Navigator:Start()
        T.eq(ns.Navigator.status, "refused")
        W.inCombat = true
        ns.Navigator:Guide(true)
        T.eq(ns.Navigator.status, "combat")
    end)

    T.it("treats a player skip in SPF like a clear, and ignores our own cancel", function()
        local ns, spf = setup()
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        ns.Navigator:Start()
        spf.subs[1](nil)                              -- a malformed payload is harmless
        T.eq(ns.Navigator.active, true)
        spf.current, spf.ended = nil, "cancelled"
        spf.subs[1]({ ended = true })
        T.eq(ns.Navigator.active, true, "our own Cancel is not a loss")
        spf.current, spf.ended = nil, "skipped"
        spf.subs[1]({ ended = true })
        T.eq(ns.Navigator.status, "lost")
    end)

    T.it("does not mistake its own resubmit for a lost route", function()
        local ns, spf = setup()
        quest(1, "A", true); turnInPOI(1, 10, 0.2, 0.2)
        quest(2, "B", true); turnInPOI(2, 10, 0.6, 0.6)
        ns.Navigator:Start()
        turnIn(1)                                     -- we resubmit; SPF calls back a frame later
        spf.ended = "replaced"                        -- stale marker from the replaced journey
        spf.subs[1]({ changed = true, stop = true })  -- CurrentStop answers 1: route is ours and running
        T.eq(ns.Navigator.status, "guiding")
    end)
end)

T.describe("Built-in map pin and combat", function()
    T.it("does not write the user waypoint in combat, and retries after", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        W.inCombat = true
        ns.Navigator:Start()
        T.eq(ns.Navigator.status, "combat")
        T.eq(W.userWaypoint, nil)
        W.inCombat = false
        W.fire("PLAYER_REGEN_ENABLED")
        T.truthy(W.userWaypoint)
        T.eq(ns.Navigator.status, "guiding")
    end)

    T.it("defers clearing the pin until combat ends", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.3, 0.3)
        ns.Navigator:Start()
        T.truthy(W.userWaypoint)
        W.inCombat = true
        ns.Navigator:Stop()
        T.truthy(W.userWaypoint, "untouched during combat")
        W.inCombat = false
        W.fire("PLAYER_REGEN_ENABLED")
        T.eq(W.userWaypoint, nil)
    end)
end)

T.describe("Locator invalidation and POI filtering", function()
    T.it("ignores map-indicator POIs", function()
        local ns = setup({ spf = false })
        quest(1, "A", true)
        W.questMap[1] = 10
        W.pois[10] = { { questID = 1, x = 0.4, y = 0.4, isQuestStart = false, isMapIndicatorQuest = true } }
        T.eq(ns.TurnInLocator:Locate(1), nil)
    end)

    T.it("forgets cached locations when the game says POIs changed", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.2, 0.2)
        T.near(ns.TurnInLocator:Locate(1).mapX, 0.2)
        W.pois[10][1].x = 0.7                          -- phasing moved it
        T.near(ns.TurnInLocator:Locate(1).mapX, 0.2, 1e-9, "still cached")
        W.fire("QUEST_POI_UPDATE")
        T.near(ns.TurnInLocator:Locate(1).mapX, 0.7)
    end)
end)

-------------------------------------------------------------------------------
-- Batch 2: keep the order, QuestieDB
-------------------------------------------------------------------------------

T.describe("Replanning keeps the order", function()
    T.it("a log change re-plans with Refine (keep unless clearly better); explicit actions re-solve", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.1, 0.0)
        quest(2, "B", true); turnInPOI(2, 10, 0.5, 0.0)
        local refine, solve = 0, 0
        local RP = ns.RoutePlanner
        local oRefine, oSolve = RP.Refine, RP.Solve
        RP.Refine = function(...) refine = refine + 1; return oRefine(...) end
        RP.Solve = function(...) solve = solve + 1; return oSolve(...) end

        ns.Navigator:Start()
        T.eq(refine, 0); T.truthy(solve >= 1, "a fresh start solves")
        solve = 0
        quest(3, "C", true); turnInPOI(3, 10, 0.3, 0.0)
        W.fire("QUEST_LOG_UPDATE"); W.runTimers()
        T.eq(refine, 1, "log change keeps the order unless a new one is clearly better")
        T.same({ ns.Navigator.route[1].key, ns.Navigator.route[2].key, ns.Navigator.route[3].key }, { 1, 3, 2 })

        refine = 0
        ns.Navigator:Recalculate()
        T.eq(refine, 0, "Recalculate re-solves from scratch")
    end)

    T.it("skipping a later stop leaves the others where they were", function()
        local ns = setup({ spf = false })
        quest(1, "A", true); turnInPOI(1, 10, 0.1, 0.0)
        quest(2, "B", true); turnInPOI(2, 10, 0.4, 0.0)
        quest(3, "C", true); turnInPOI(3, 10, 0.7, 0.0)
        ns.Navigator:Start()
        ns.Navigator:Skip(ns.Navigator.route[2])
        T.same({ ns.Navigator.route[1].key, ns.Navigator.route[2].key, ns.Navigator.route[3].key }, { 1, 3, 2 })
        T.eq(ns.Navigator.route[3].skipped, true)
    end)
end)

-- A fake QuestieDB with the public API shape the reader uses.
local function installQuestieDB(opts)
    opts = opts or {}
    local data = { quests = {}, npcs = {}, objects = {} }
    local lib = { contractVersion = opts.contractVersion or 5 }
    function lib.RequireContract(v)
        if v < 1 or v > lib.contractVersion then error("contract") end
        return true
    end
    lib.Support = { Get = function(name)
        if name ~= "ZoneDB" then return nil end
        return { private = {
            areaIdToUiMapId = "return {[12]=10,[40]=11,[7]=20}",
            subZoneToParentZone = "return {[99]=12}",
        } }
    end }
    lib.Quest = { Get = function(id) return data.quests[id] end }
    lib.Npc = { GetAll = function(id)
        local n = data.npcs[id]
        return n and { n.spawns, n.friendly, n = 2 } or nil
    end }
    lib.Object = { GetAll = function(id)
        local o = data.objects[id]
        return o and { o.spawns, nil, n = 2 } or nil
    end }
    _G.LibQuestieDB = lib
    return data
end

T.describe("QuestieSource (optional QuestieDB, read at runtime)", function()
    T.it("is silent and 'missing' without QuestieDB", function()
        local ns = setup({ spf = false })
        T.eq(ns.QuestieSource:Locate(1), nil)
        T.eq(ns.QuestieSource:State(), "missing")
    end)

    T.it("finds the finisher's spawn and converts percent to map coordinates", function()
        local ns = setup({ spf = false })
        local db = installQuestieDB()
        db.quests[5] = { { 100 }, {} }
        db.npcs[100] = { spawns = { [12] = { { 25, 75 } } }, friendly = "AH" }
        local map, x, y, finisher = ns.QuestieSource:Locate(5)
        T.eq(map, 10); T.near(x, 0.25); T.near(y, 0.75); T.eq(finisher, 100)
        T.eq(ns.QuestieSource:State(), "ready")
    end)

    T.it("skips finishers of the other faction", function()
        local ns = setup({ spf = false })
        local db = installQuestieDB()
        db.quests[5] = { { 100, 200 }, {} }
        db.npcs[100] = { spawns = { [12] = { { 10, 10 } } }, friendly = "H" }   -- Horde NPC
        db.npcs[200] = { spawns = { [40] = { { 50, 50 } } }, friendly = "A" }   -- Alliance NPC
        W.faction = "Alliance"
        local map, _, _, finisher = ns.QuestieSource:Locate(5)
        T.eq(finisher, 200); T.eq(map, 11)
    end)

    T.it("prefers the candidate nearest the player, and objects get negative ids", function()
        local ns = setup({ spf = false })
        local db = installQuestieDB()
        db.quests[5] = { { 100 }, { 300 } }
        db.npcs[100] = { spawns = { [40] = { { 50, 50 } } }, friendly = "AH" }    -- Westfall-like, far
        db.objects[300] = { spawns = { [12] = { { 12, 12 } } } }                   -- near the player
        W.player = { mapID = 10, x = 0.1, y = 0.1 }
        local map, _, _, finisher = ns.QuestieSource:Locate(5)
        T.eq(map, 10); T.eq(finisher, -300)
    end)

    T.it("maps sub-zones through their parent and drops spawns on unknown maps", function()
        local ns = setup({ spf = false })
        local db = installQuestieDB()
        db.quests[5] = { { 100 }, {} }
        db.npcs[100] = { spawns = { [99] = { { 40, 40 } }, [555] = { { 1, 1 } } }, friendly = "AH" }
        local map = ns.QuestieSource:Locate(5)
        T.eq(map, 10)
        db.quests[6] = { { 101 }, {} }
        db.npcs[101] = { spawns = { [555] = { { 1, 1 } } }, friendly = "AH" }     -- dungeon-only: no map
        T.eq(ns.QuestieSource:Locate(6), nil)
    end)

    T.it("waits for Questie's corrections, then reads", function()
        local ns = setup({ spf = false })
        local db = installQuestieDB()
        db.quests[5] = { { 100 }, {} }
        db.npcs[100] = { spawns = { [12] = { { 25, 75 } } }, friendly = "AH" }
        _G.Questie = { API = { isReady = false } }
        T.eq(ns.QuestieSource:Locate(5), nil)
        T.eq(ns.QuestieSource:State(), "waiting")
        _G.Questie.API.isReady = true
        T.eq(ns.QuestieSource:Locate(5), 10)
    end)

    T.it("fails closed on an unexpected API or bad data", function()
        local ns = setup({ spf = false })
        installQuestieDB({ contractVersion = 1 })          -- older than the contract we need
        T.eq(ns.QuestieSource:Locate(5), nil)
        T.eq(ns.QuestieSource:State(), "failed")

        ns = setup({ spf = false })
        local db = installQuestieDB()
        db.quests[5] = { { 100 }, {} }
        db.npcs[100] = { spawns = { [12] = { { "x", {} }, { 250, 3 } } }, friendly = "AH" }   -- garbage points
        T.eq(ns.QuestieSource:Locate(5), nil)
        db.quests[6] = "nonsense"
        T.eq(ns.QuestieSource:Locate(6), nil)
    end)

    T.it("an error inside QuestieDB is reported but never breaks planning", function()
        local ns = setup({ spf = false })
        local db = installQuestieDB()
        _G.LibQuestieDB.Quest.Get = function() error("db exploded") end
        W.swallowErrors = true
        T.eq(ns.QuestieSource:Locate(5), nil)
        T.eq(#W.errors, 1)
    end)

    T.it("the locator uses it ahead of the start pin, and below a real POI", function()
        local ns = setup({ spf = false })
        local db = installQuestieDB()
        db.quests[7] = { { 100 }, {} }
        db.npcs[100] = { spawns = { [12] = { { 60, 60 } } }, friendly = "AH" }
        quest(7, "Start pin only", true)
        W.questMap[7] = 10
        W.pois[10] = { { questID = 7, x = 0.1, y = 0.1, isQuestStart = true } }
        local loc = ns.TurnInLocator:Locate(7)
        T.eq(loc.source, "questiedb"); T.near(loc.mapX, 0.6); T.eq(loc.finisherID, 100)

        db.quests[8] = { { 100 }, {} }
        quest(8, "Has a turn-in POI", true); turnInPOI(8, 10, 0.2, 0.2)
        T.eq(ns.TurnInLocator:Locate(8).source, "poi")
    end)

    T.it("its finisher id reaches Shortest Path Forever for the nameplate highlight", function()
        local ns, spf = setup()
        local db = installQuestieDB()
        db.quests[7] = { { 4242 }, {} }
        db.npcs[4242] = { spawns = { [12] = { { 60, 60 } } }, friendly = "AH" }
        quest(7, "Needs the NPC", true)
        ns.Navigator:Start()
        T.eq(spf.calls[1].stops[1].npc, 4242)
    end)
end)

T.describe("Report", function()
    T.it("lists versions, providers, ready quests with their source, and the route", function()
        local ns = setup()
        W.addons.CompletionistQ = { loaded = true, version = "v0.2.0" }
        quest(1, "Near", true); turnInPOI(1, 10, 0.2, 0.2)
        quest(2, "Nowhere", true)
        ns.Navigator:Start()
        local text = ns.Report.Build()
        T.truthy(text:find("Completionist Q v0.2.0", 1, true))
        T.truthy(text:find("build 71139", 1, true))
        T.truthy(text:find("Shortest Path Forever: API v2.15", 1, true))
        T.truthy(text:find("QuestieDB: missing", 1, true))
        T.truthy(text:find("[poi]", 1, true))
        T.truthy(text:find("Stops: 1", 1, true))
        T.truthy(text:find("No location for:", 1, true))
        T.truthy(not text:find("|c", 1, true), "no colour codes")
    end)

    T.it("reports 'dev' for an unpackaged checkout", function()
        local ns = setup({ spf = false })
        T.eq(ns.GetVersion(), "dev")
    end)
end)
