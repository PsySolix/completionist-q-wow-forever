-- RoutePlanner: orders turn-in stops into a short open path.
--
-- Pure Lua 5.1, no WoW API. Unit-tested outside the game (see tests/).
--
-- Points are { continent = <instanceID>, x = <world yards>, y = <world yards>, zone = <zone uiMapID?> }.
-- The cost between two points is the straight-line distance in yards, plus a
-- penalty when the points lie in different zones and a large constant when they
-- lie on different continents. That is crude, but stops on one continent are
-- what matters and the penalties keep zones and continents grouped.
--
-- Algorithm: nearest-neighbour construction, then 2-opt and Or-opt local search
-- until no improving move is left (or an iteration cap is hit). With n <= ~40
-- stops (the quest log cap) this is well under a millisecond in practice.

local _, ns = ...
ns = ns or {}

local RoutePlanner = {}
ns.RoutePlanner = RoutePlanner

local sqrt = math.sqrt
local huge = math.huge

local EPS = 1e-7
local MAX_PASSES = 50

RoutePlanner.defaults = {
    zonePenalty = 150,           -- yards added when two stops are in different zones
    crossContinentCost = 20000,  -- flat cost of changing continent (boat/portal/hearth)
    unknownContinentCost = 40000,
    restarts = 8,                -- extra randomised searches at most (deterministic: same input, same answer)
    restartWork = 2400,          -- ...fewer for long routes: restarts <= restartWork / (free stops)^2, to bound time
    keepMinSaving = 210,         -- Refine: switch order when it saves this many yards (~30 s at run speed)
    keepMinFraction = 0.10,      --         ... or this fraction of the current route's cost
}

local function getOpt(opts, key)
    local v = opts and opts[key]
    if v == nil then v = RoutePlanner.defaults[key] end
    return v
end

--- Default symmetric cost between two points.
function RoutePlanner.Cost(a, b, opts)
    if a.continent == nil or b.continent == nil then
        return getOpt(opts, "unknownContinentCost")
    end
    if a.continent ~= b.continent then
        return getOpt(opts, "crossContinentCost")
    end
    local dx, dy = a.x - b.x, a.y - b.y
    local d = sqrt(dx * dx + dy * dy)
    if a.zone and b.zone and a.zone ~= b.zone then
        d = d + getOpt(opts, "zonePenalty")
    end
    return d
end

-- Builds a flat cost matrix. nodes[1..m]; matrix index (i - 1) * m + j.
local function buildMatrix(nodes, costFn, opts)
    local m = #nodes
    local mat = {}
    for i = 1, m do
        local base = (i - 1) * m
        mat[base + i] = 0
        for j = i + 1, m do
            local c = costFn(nodes[i], nodes[j], opts)
            mat[base + j] = c
            mat[(j - 1) * m + i] = c
        end
    end
    return mat
end

local function pathCost(tour, mat, m)
    local total = 0
    for k = 1, #tour - 1 do
        total = total + mat[(tour[k] - 1) * m + tour[k + 1]]
    end
    return total
end

-- Nearest neighbour from tour[1..fixed], visiting every remaining node.
local function nearestNeighbour(m, mat, prefix)
    local tour, used = {}, {}
    for k = 1, #prefix do
        tour[k] = prefix[k]
        used[prefix[k]] = true
    end
    local current = tour[#tour]
    for _ = #tour + 1, m do
        local best, bestCost = nil, huge
        local base = (current - 1) * m
        for j = 1, m do
            if not used[j] then
                local c = mat[base + j]
                if c < bestCost then best, bestCost = j, c end
            end
        end
        tour[#tour + 1] = best
        used[best] = true
        current = best
    end
    return tour
end

-- Small deterministic generator (Lehmer / MINSTD), so a plan is a pure function of
-- its input: re-planning unchanged stops never reshuffles the route.
local function newRandom(seed)
    local state = seed % 2147483647
    if state <= 0 then state = state + 2147483646 end
    return function(n)
        state = (state * 48271) % 2147483647
        return 1 + state % n
    end
end

-- Nearest neighbour that picks at random among the `width` nearest unvisited nodes
-- (GRASP construction): varied but still good starting tours for the local search.
local function randomisedNearest(m, mat, prefix, rand, width, candidates, candidateCosts)
    local tour, used = {}, {}
    for k = 1, #prefix do
        tour[k] = prefix[k]
        used[prefix[k]] = true
    end
    local current = tour[#tour]
    for _ = #tour + 1, m do
        local count = 0
        local base = (current - 1) * m
        for j = 1, m do
            if not used[j] then
                local c = mat[base + j]
                -- keep the `width` cheapest, sorted ascending (insertion into a tiny array)
                local pos = count < width and count + 1 or (c < candidateCosts[count] and count or nil)
                if pos then
                    if count < width then count = count + 1 end
                    while pos > 1 and candidateCosts[pos - 1] > c do
                        candidates[pos], candidateCosts[pos] = candidates[pos - 1], candidateCosts[pos - 1]
                        pos = pos - 1
                    end
                    candidates[pos], candidateCosts[pos] = j, c
                end
            end
        end
        local pick = candidates[rand(count)]
        tour[#tour + 1] = pick
        used[pick] = true
        current = pick
    end
    return tour
end

-- 2-opt on an open path. Positions 1..fixed are pinned.
local function twoOpt(tour, mat, m, fixed)
    local n = #tour
    local improved = false
    local first = fixed + 1
    if first < 2 then first = 2 end
    local changed = true
    local passes = 0
    while changed and passes < MAX_PASSES do
        changed = false
        passes = passes + 1
        for i = first, n - 1 do
            local a, b = tour[i - 1], tour[i]
            local ab = mat[(a - 1) * m + b]
            for j = i + 1, n do
                local c = tour[j]
                local d = tour[j + 1] -- nil at the open end
                local delta = mat[(a - 1) * m + c] - ab
                if d then
                    delta = delta + mat[(b - 1) * m + d] - mat[(c - 1) * m + d]
                end
                if delta < -EPS then
                    -- reverse tour[i..j]
                    local lo, hi = i, j
                    while lo < hi do
                        tour[lo], tour[hi] = tour[hi], tour[lo]
                        lo, hi = lo + 1, hi - 1
                    end
                    changed, improved = true, true
                    b = tour[i]
                    ab = mat[(a - 1) * m + b]
                end
            end
        end
    end
    return improved
end

-- Or-opt: move a segment of 1..3 consecutive stops to a better position
-- (optionally reversed). Positions 1..fixed are pinned.
local function orOpt(tour, mat, m, fixed)
    local n = #tour
    local improved = false
    local first = fixed + 1
    if first < 2 then first = 2 end
    local changed = true
    local passes = 0
    local function cost(x, y)
        if x == nil or y == nil then return 0 end
        return mat[(x - 1) * m + y]
    end
    while changed and passes < MAX_PASSES do
        changed = false
        passes = passes + 1
        for segLen = 1, 3 do
            local i = first
            while i + segLen - 1 <= n do
                local j = i + segLen - 1
                local prev, nextN = tour[i - 1], tour[j + 1]
                local s1, s2 = tour[i], tour[j]
                local removeGain = cost(prev, s1) + cost(s2, nextN) - cost(prev, nextN)
                local bestDelta, bestPos, bestRev = -EPS, nil, false
                -- insert between tour[p] and tour[p+1], p outside [i-1, j]
                for p = first - 1, n do
                    if p < i - 1 or p > j then
                        local x, y = tour[p], tour[p + 1]
                        local base = cost(x, y)
                        local fwd = cost(x, s1) + cost(s2, y) - base - removeGain
                        if fwd < bestDelta then bestDelta, bestPos, bestRev = fwd, p, false end
                        local rev = cost(x, s2) + cost(s1, y) - base - removeGain
                        if rev < bestDelta then bestDelta, bestPos, bestRev = rev, p, true end
                    end
                end
                if bestPos then
                    local seg = {}
                    for k = i, j do seg[#seg + 1] = tour[k] end
                    if bestRev then
                        local lo, hi = 1, #seg
                        while lo < hi do seg[lo], seg[hi] = seg[hi], seg[lo]; lo, hi = lo + 1, hi - 1 end
                    end
                    for _ = i, j do table.remove(tour, i) end
                    local insertAt = bestPos + 1
                    if bestPos > j then insertAt = insertAt - segLen end
                    for k = 1, #seg do table.insert(tour, insertAt + k - 1, seg[k]) end
                    changed, improved = true, true
                else
                    i = i + 1
                end
            end
        end
    end
    return improved
end

local function improve(tour, mat, m, fixed)
    for _ = 1, 10 do
        local a = twoOpt(tour, mat, m, fixed)
        local b = orOpt(tour, mat, m, fixed)
        if not a and not b then break end
    end
end

--- Orders stops into a short open path.
-- @param stops   array of points (see top of file)
-- @param start   optional point the player stands on; the path starts there
-- @param opts    optional { costFn, zonePenalty, crossContinentCost, pinFirst }
--                pinFirst = index into stops that must stay first (current target)
-- @return order  array of indices into stops
-- @return cost   total path cost (from start when given)
function RoutePlanner.Solve(stops, start, opts)
    local n = #stops
    if n == 0 then return {}, 0 end
    local costFn = (opts and opts.costFn) or RoutePlanner.Cost

    local nodes, offset = {}, 0
    if start then
        nodes[1] = start
        offset = 1
    end
    for i = 1, n do nodes[i + offset] = stops[i] end
    local m = #nodes
    local mat = buildMatrix(nodes, costFn, opts)

    local prefix = {}
    if start then prefix[1] = 1 end
    local pin = opts and opts.pinFirst
    if pin and stops[pin] then prefix[#prefix + 1] = pin + offset end

    local best, bestCost
    if #prefix > 0 then
        best = nearestNeighbour(m, mat, prefix)
        improve(best, mat, m, #prefix)
        bestCost = pathCost(best, mat, m)
        -- Multi-start: a few randomised constructions, each improved by the same
        -- local search. Needs a few free stops for the starts to differ.
        local free = m - #prefix
        local restarts = math.min(getOpt(opts, "restarts"), math.floor(getOpt(opts, "restartWork") / (free * free)))
        if restarts > 0 and free >= 4 then
            local rand = newRandom(7919 * m + #prefix)
            local candidates, candidateCosts = {}, {}
            for _ = 1, restarts do
                local tour = randomisedNearest(m, mat, prefix, rand, 3, candidates, candidateCosts)
                improve(tour, mat, m, #prefix)
                local c = pathCost(tour, mat, m)
                if c < bestCost - EPS then best, bestCost = tour, c end
            end
        end
    else
        -- No known start: try every stop as the first and keep the best.
        bestCost = huge
        for s = 1, m do
            local tour = nearestNeighbour(m, mat, { s })
            improve(tour, mat, m, 0)
            local c = pathCost(tour, mat, m)
            if c < bestCost - EPS then best, bestCost = tour, c end
        end
    end

    local order = {}
    for k = 1, #best do
        local idx = best[k] - offset
        if idx >= 1 then order[#order + 1] = idx end
    end
    return order, bestCost
end

--- Total cost of visiting `order` (indices into stops), starting from `start` when given.
function RoutePlanner.PathCost(stops, start, order, opts)
    local costFn = (opts and opts.costFn) or RoutePlanner.Cost
    local total, prev = 0, start
    for k = 1, #order do
        local node = stops[order[k]]
        if prev then total = total + costFn(prev, node, opts) end
        prev = node
    end
    return total
end

-- Takes the previous route (indices into `stops`, in route order, possibly partial or
-- with stale entries) and inserts every stop it lacks at its cheapest position.
-- A pinned stop goes first and nothing is inserted before it.
local function insertMissing(stops, start, previous, pin, opts)
    local costFn = (opts and opts.costFn) or RoutePlanner.Cost
    local n = #stops
    local order, inOrder = {}, {}
    if pin and stops[pin] then
        order[1] = pin
        inOrder[pin] = true
    end
    for _, idx in ipairs(previous) do
        if stops[idx] and not inOrder[idx] then
            order[#order + 1] = idx
            inOrder[idx] = true
        end
    end
    local firstFree = (pin and stops[pin]) and 2 or 1   -- first position a new stop may take
    for idx = 1, n do
        if not inOrder[idx] then
            local node = stops[idx]
            local bestPos, bestDelta = #order + 1, huge
            for pos = firstFree, #order + 1 do
                local before
                if pos == 1 then before = start else before = stops[order[pos - 1]] end
                local after = order[pos] and stops[order[pos]] or nil
                local delta = 0
                if before then delta = delta + costFn(before, node, opts) end
                if after then
                    delta = delta + costFn(node, after, opts)
                    if before then delta = delta - costFn(before, after, opts) end
                end
                if delta < bestDelta - EPS then bestPos, bestDelta = pos, delta end
            end
            table.insert(order, bestPos, idx)
            inOrder[idx] = true
        end
    end
    return order
end

--- Re-plans without reshuffling under the player. The previous order (with any new
-- stops slotted in at their cheapest place) is kept unless the freshly solved order
-- saves at least `keepMinSaving` yards or `keepMinFraction` of the route.
-- @param previous array of indices into stops, in the order they were being visited
-- @return order, cost, kept (true when the previous order was kept)
function RoutePlanner.Refine(stops, start, previous, opts)
    local fresh, freshCost = RoutePlanner.Solve(stops, start, opts)
    if not previous or #previous == 0 or #stops == 0 then return fresh, freshCost, false end
    local kept = insertMissing(stops, start, previous, opts and opts.pinFirst, opts)
    local keptCost = RoutePlanner.PathCost(stops, start, kept, opts)
    local saving = keptCost - freshCost
    if saving >= getOpt(opts, "keepMinSaving") or saving >= getOpt(opts, "keepMinFraction") * keptCost then
        return fresh, freshCost, false
    end
    return kept, keptCost, true
end

--- Merges quest entries into stops: those handed in at the same NPC, or standing within
-- mergeRadius yards of each other, on the same continent.
-- A shared NPC id only merges quests that were also located close together (finisherRadius):
-- an NPC with several spawns can be found in different places at different moments.
-- entries: array of { questID, finisherID?, continent, x, y, zone, ... }
-- returns: array of stops { continent, x, y, zone, finisherID?, entries = { ... } }
function RoutePlanner.GroupStops(entries, mergeRadius, finisherRadius)
    mergeRadius = mergeRadius or 8
    finisherRadius = finisherRadius or 60   -- an NPC wanders a little; a different spawn is further than this
    local r2, f2 = mergeRadius * mergeRadius, finisherRadius * finisherRadius
    local stops, byFinisher = {}, {}   -- byFinisher[id] = the stops that NPC has been placed at
    local function within(stop, e, limit2)
        if stop.continent == nil or stop.continent ~= e.continent then return false end
        local dx, dy = stop.x - e.x, stop.y - e.y
        return dx * dx + dy * dy <= limit2
    end
    for _, e in ipairs(entries) do
        local stop
        for _, candidate in ipairs(e.finisherID and byFinisher[e.finisherID] or {}) do
            if within(candidate, e, f2) then stop = candidate; break end
        end
        if not stop then
            for _, s in ipairs(stops) do
                if within(s, e, r2) then stop = s; break end
            end
        end
        if stop then
            stop.entries[#stop.entries + 1] = e
        else
            stop = { continent = e.continent, x = e.x, y = e.y, zone = e.zone, finisherID = e.finisherID, entries = { e } }
            stops[#stops + 1] = stop
        end
        if e.finisherID then
            local list = byFinisher[e.finisherID]
            if not list then list = {}; byFinisher[e.finisherID] = list end
            local known = false
            for _, s in ipairs(list) do if s == stop then known = true end end
            if not known then list[#list + 1] = stop end
        end
    end
    return stops
end

return RoutePlanner
