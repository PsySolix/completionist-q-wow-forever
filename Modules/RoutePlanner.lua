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

--- Merges quest entries that share a turn-in NPC (or stand within mergeRadius
-- yards of each other on the same continent) into stops.
-- entries: array of { questID, finisherID?, continent, x, y, zone, ... }
-- returns: array of stops { continent, x, y, zone, finisherID?, entries = { ... } }
function RoutePlanner.GroupStops(entries, mergeRadius)
    mergeRadius = mergeRadius or 8
    local r2 = mergeRadius * mergeRadius
    local stops, byFinisher = {}, {}
    for _, e in ipairs(entries) do
        local stop = e.finisherID and byFinisher[e.finisherID]
        if not stop then
            for _, s in ipairs(stops) do
                if s.continent ~= nil and s.continent == e.continent then
                    local dx, dy = s.x - e.x, s.y - e.y
                    if dx * dx + dy * dy <= r2 then stop = s; break end
                end
            end
        end
        if stop then
            stop.entries[#stop.entries + 1] = e
        else
            stop = { continent = e.continent, x = e.x, y = e.y, zone = e.zone, finisherID = e.finisherID, entries = { e } }
            stops[#stops + 1] = stop
        end
        if e.finisherID then byFinisher[e.finisherID] = stop end
    end
    return stops
end

return RoutePlanner
