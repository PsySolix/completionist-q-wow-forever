local T = require("tests.lib")
local RP = assert(loadfile("Modules/RoutePlanner.lua"))("CompletionistQ", {})

-- Deterministic LCG so failures are reproducible.
local seed = 12345
local function rand()
    seed = (seed * 1103515245 + 12345) % 2147483648
    return seed / 2147483648
end

local function pt(x, y, continent, zone) return { x = x, y = y, continent = continent or 1, zone = zone } end

local function costOf(stops, start, order, opts)
    local total, prev = 0, start
    for _, i in ipairs(order) do
        if prev then total = total + RP.Cost(prev, stops[i], opts) end
        prev = stops[i]
    end
    return total
end

local function isPermutation(order, n)
    if #order ~= n then return false end
    local seen = {}
    for _, i in ipairs(order) do
        if seen[i] or i < 1 or i > n then return false end
        seen[i] = true
    end
    return true
end

-- Exact optimum for small n (open path from start).
local function bruteForce(stops, start, opts)
    local n, best = #stops, math.huge
    local perm, used = {}, {}
    local function rec(depth, cost, prev)
        if cost >= best then return end
        if depth > n then best = cost; return end
        for i = 1, n do
            if not used[i] then
                used[i] = true; perm[depth] = i
                local c = prev and RP.Cost(prev, stops[i], opts) or 0
                rec(depth + 1, cost + c, stops[i])
                used[i] = false
            end
        end
    end
    rec(1, 0, start)
    return best
end

T.describe("RoutePlanner.Solve", function()
    T.it("handles empty input", function()
        local order, cost = RP.Solve({}, pt(0, 0))
        T.eq(#order, 0); T.eq(cost, 0)
    end)

    T.it("handles a single stop", function()
        local order, cost = RP.Solve({ pt(3, 4) }, pt(0, 0))
        T.same(order, { 1 }); T.near(cost, 5)
    end)

    T.it("walks collinear stops outward from the start", function()
        local stops = { pt(30, 0), pt(10, 0), pt(40, 0), pt(20, 0) }
        local order = RP.Solve(stops, pt(0, 0))
        T.same(order, { 2, 4, 1, 3 })
    end)

    T.it("prefers finishing the near side first when start is in the middle", function()
        -- start at 0; stops at -10 and +100: go -10 first, then +100 (cost 120) beats 100 + 110.
        local stops = { pt(100, 0), pt(-10, 0) }
        local order, cost = RP.Solve(stops, pt(0, 0))
        T.same(order, { 2, 1 }); T.near(cost, 120)
    end)

    T.it("matches brute force on random small instances (n <= 7)", function()
        local worst = 1
        for _ = 1, 60 do
            local n = 3 + math.floor(rand() * 5)
            local stops = {}
            for i = 1, n do stops[i] = pt(rand() * 1000, rand() * 1000) end
            local start = pt(rand() * 1000, rand() * 1000)
            local order, cost = RP.Solve(stops, start)
            T.truthy(isPermutation(order, n), "order is a permutation")
            T.near(cost, costOf(stops, start, order), 1e-6, "reported cost")
            local opt = bruteForce(stops, start)
            worst = math.max(worst, cost / opt)
        end
        T.truthy(worst <= 1.05, ("worst ratio to optimum %.3f"):format(worst))
    end)

    T.it("never loses to plain nearest-neighbour on larger instances", function()
        for _ = 1, 20 do
            local n = 25
            local stops = {}
            for i = 1, n do stops[i] = pt(rand() * 3000, rand() * 3000) end
            local start = pt(1500, 1500)
            local _, cost = RP.Solve(stops, start)
            -- greedy reference
            local used, prev, nn = {}, start, 0
            for _ = 1, n do
                local bi, bc = nil, math.huge
                for i = 1, n do
                    if not used[i] then
                        local c = RP.Cost(prev, stops[i])
                        if c < bc then bi, bc = i, c end
                    end
                end
                used[bi] = true; nn = nn + bc; prev = stops[bi]
            end
            T.truthy(cost <= nn + 1e-6, ("2-opt %.1f vs NN %.1f"):format(cost, nn))
        end
    end)

    T.it("keeps a pinned stop first", function()
        local stops = { pt(10, 0), pt(500, 0), pt(20, 0) }
        local order = RP.Solve(stops, pt(0, 0), { pinFirst = 2 })
        T.eq(order[1], 2)
        T.truthy(isPermutation(order, 3))
    end)

    T.it("groups stops by continent (one crossing)", function()
        local stops = {
            pt(0, 0, 1), pt(5000, 0, 2), pt(10, 0, 1), pt(5010, 0, 2), pt(20, 0, 1), pt(5020, 0, 2),
        }
        local order = RP.Solve(stops, pt(0, 0, 1))
        local crossings = 0
        for k = 2, #order do
            if stops[order[k]].continent ~= stops[order[k - 1]].continent then crossings = crossings + 1 end
        end
        T.eq(crossings, 1)
        T.eq(stops[order[1]].continent, 1, "starts on the player's continent")
    end)

    T.it("adds the zone penalty only between different zones", function()
        T.near(RP.Cost(pt(0, 0, 1, 10), pt(3, 4, 1, 10)), 5)
        T.near(RP.Cost(pt(0, 0, 1, 10), pt(3, 4, 1, 11), { zonePenalty = 100 }), 105)
    end)

    T.it("solves without a known start", function()
        local stops = { pt(30, 0), pt(10, 0), pt(40, 0), pt(20, 0) }
        local order, cost = RP.Solve(stops, nil)
        T.near(cost, 30)
        T.truthy(order[1] == 2 or order[1] == 3, "starts at an end of the line")
    end)

    T.it("is fast enough for a full quest log", function()
        local stops = {}
        for i = 1, 40 do stops[i] = pt(rand() * 5000, rand() * 5000, rand() < 0.2 and 2 or 1) end
        local t0 = os.clock()
        for _ = 1, 20 do RP.Solve(stops, pt(0, 0)) end
        local per = (os.clock() - t0) / 20
        -- Generous bound for CI machines; in-game LuaJIT-less Lua is similar.
        T.truthy(per < 0.05, ("%.1f ms per solve"):format(per * 1000))
    end)
end)

T.describe("RoutePlanner.GroupStops", function()
    T.it("merges quests with the same finisher", function()
        local stops = RP.GroupStops({
            { questID = 1, finisherID = 7, continent = 1, x = 0, y = 0 },
            { questID = 2, finisherID = 7, continent = 1, x = 50, y = 0 },  -- NPC wanders; still same stop
            { questID = 3, continent = 1, x = 200, y = 0 },
        }, 8)
        T.eq(#stops, 2)
        T.eq(#stops[1].entries, 2)
        T.eq(stops[1].finisherID, 7)
    end)

    T.it("a shared NPC id does not merge quests located far apart or on another continent", function()
        local stops = RP.GroupStops({
            { questID = 1, finisherID = 7, continent = 1, x = 0, y = 0 },
            { questID = 2, finisherID = 7, continent = 2, x = 0, y = 0 },       -- same NPC, other continent
            { questID = 3, finisherID = 7, continent = 1, x = 5000, y = 0 },    -- same NPC, a different spawn
            { questID = 4, finisherID = 7, continent = 1, x = 20, y = 0 },      -- same NPC, wandered a little
        })
        T.eq(#stops, 3)
        T.eq(#stops[1].entries, 2)
    end)

    T.it("merges quests within the radius on the same continent only", function()
        local stops = RP.GroupStops({
            { questID = 1, continent = 1, x = 0, y = 0 },
            { questID = 2, continent = 1, x = 3, y = 4 },   -- 5 yd
            { questID = 3, continent = 2, x = 0, y = 0 },   -- other continent
            { questID = 4, continent = 1, x = 20, y = 0 },  -- too far
        }, 8)
        T.eq(#stops, 3)
        T.eq(#stops[1].entries, 2)
    end)
end)

T.describe("RoutePlanner multi-start", function()
    local function randomInstance(n)
        local stops = {}
        for i = 1, n do stops[i] = pt(rand() * 3000, rand() * 3000, rand() < 0.15 and 2 or 1, math.floor(rand() * 6)) end
        return stops, pt(rand() * 3000, rand() * 3000, 1, 1)
    end

    T.it("is deterministic: the same input always gives the same route", function()
        local stops, start = randomInstance(18)
        local a = RP.Solve(stops, start)
        local b = RP.Solve(stops, start)
        T.same(a, b)
    end)

    T.it("never does worse than a single start, and improves some instances", function()
        local totalGain = 0
        for _ = 1, 40 do
            local stops, start = randomInstance(8 + math.floor(rand() * 20))
            local _, single = RP.Solve(stops, start, { restarts = 0 })
            local order, multi = RP.Solve(stops, start)
            T.truthy(multi <= single + 1e-6, ("multi %.2f vs single %.2f"):format(multi, single))
            T.truthy(isPermutation(order, #stops))
            totalGain = totalGain + (single - multi)
        end
        T.truthy(totalGain > 0, "restarts found at least one better route")
    end)

    T.it("stays close to optimal on small instances", function()
        local sum, count = 0, 0
        for _ = 1, 60 do
            local n = 5 + math.floor(rand() * 4)
            local stops, start = randomInstance(n)
            local _, cost = RP.Solve(stops, start)
            sum = sum + cost / bruteForce(stops, start)
            count = count + 1
        end
        T.truthy(sum / count <= 1.005, ("mean ratio to optimum %.4f"):format(sum / count))
    end)

    T.it("restart count shrinks on long routes so planning stays cheap", function()
        local stops, start = randomInstance(40)
        local t0 = os.clock()
        for _ = 1, 10 do RP.Solve(stops, start) end
        local per = (os.clock() - t0) / 10
        T.truthy(per < 0.04, ("%.1f ms per solve at 40 stops"):format(per * 1000))
    end)
end)

T.describe("RoutePlanner.Refine (keep the order unless clearly better)", function()
    -- A(1000,0) B(1000,100) C(2000,300), start at the origin: A,B,C costs 2119.8.
    local function trio()
        return { pt(1000, 0), pt(1000, 100), pt(2000, 300) }, pt(0, 0)
    end

    T.it("keeps the previous order when the better one saves very little", function()
        local stops, start = trio()
        local order, cost, kept = RP.Refine(stops, start, { 2, 1, 3 })   -- B,A,C costs ~2149
        T.eq(kept, true)
        T.same(order, { 2, 1, 3 })
        T.near(cost, RP.PathCost(stops, start, { 2, 1, 3 }), 1e-6)
    end)

    T.it("switches when the new order is much better", function()
        local stops, start = trio()
        local order, _, kept = RP.Refine(stops, start, { 3, 1, 2 })      -- C first: ~3166
        T.eq(kept, false)
        T.same(order, { 1, 2, 3 })
    end)

    T.it("slots a new stop into the kept order without reordering the rest", function()
        local stops, start = trio()
        stops[4] = pt(1500, 20)                                           -- new, between B and C
        local order, _, kept = RP.Refine(stops, start, { 2, 1, 3 })
        T.eq(kept, true)
        local rest = {}
        for _, i in ipairs(order) do if i ~= 4 then rest[#rest + 1] = i end end
        T.same(rest, { 2, 1, 3 })
        T.truthy(isPermutation(order, 4))
    end)

    T.it("ignores stale indices and works without a start point", function()
        local stops = trio()
        local order = RP.Refine(stops, nil, { 9, 2, 1, 3, 2 })
        T.truthy(isPermutation(order, 3))
    end)

    T.it("keeps a pinned stop first whether or not the old order is kept", function()
        local stops, start = trio()
        local order = RP.Refine(stops, start, { 1, 2, 3 }, { pinFirst = 3 })
        T.eq(order[1], 3)
        T.truthy(isPermutation(order, 3))
        order = RP.Refine(stops, start, { 3, 1, 2 }, { pinFirst = 2 })
        T.eq(order[1], 2)
    end)

    T.it("with no previous order it is just Solve", function()
        local stops, start = trio()
        local a = RP.Solve(stops, start)
        local b, _, kept = RP.Refine(stops, start, nil)
        T.same(a, b); T.eq(kept, false)
    end)
end)
