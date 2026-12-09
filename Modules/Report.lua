-- Report: a plain-text snapshot for bug reports (/cq report).
--
-- Everything needed to reproduce a routing problem: versions, which providers are
-- present, where each ready quest's location came from, and the planned route.
-- No character name, realm or coordinates of the player are included.

local _, ns = ...

local Report = {}
ns.Report = Report

local function yesno(v) return v and "yes" or "no" end

local function location(loc)
    if not loc then return "no location" end
    return ("%s (%d) %.1f, %.1f [%s]%s"):format(
        ns.GetMapName(loc.mapID), loc.mapID, loc.mapX * 100, loc.mapY * 100, loc.source,
        loc.finisherID and (" finisher=" .. loc.finisherID) or "")
end

function Report.Build()
    local out = {}
    local function add(fmt, ...)
        out[#out + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
    end

    local version, build, _, toc = "?", "?", nil, "?"
    if GetBuildInfo then version, build, _, toc = GetBuildInfo() end
    local addonVersion = ns.GetVersion()
    add("Completionist Q %s", addonVersion == "dev" and addonVersion or ("v" .. addonVersion))
    add("Client %s (build %s), interface %s, locale %s", tostring(version), tostring(build), tostring(toc),
        GetLocale and GetLocale() or "?")

    -- Providers
    local spfApi = rawget(_G, "ShortestPathForever")
    spfApi = type(spfApi) == "table" and spfApi.API or nil
    add("")
    add("Providers (setting: %s)", ns.db and ns.db.provider or "?")
    add("  Shortest Path Forever: %s", spfApi and ("API v%s.%s"):format(tostring(spfApi.version), tostring(spfApi.minor))
        or "not loaded")
    add("  TomTom: %s", yesno(ns.Waypoints.providers.tomtom:IsAvailable()))
    add("  Built-in map pin: %s", yesno(ns.Waypoints.providers.native:IsAvailable()))
    local using = ns.Waypoints:Get()
    add("  In use: %s", using and using.label or "none")
    add("  QuestieDB: %s, contract %s", ns.QuestieSource:State(), tostring(ns.QuestieSource:ContractVersion() or "-"))

    -- State
    local nav = ns.Navigator
    add("")
    add("Route: %s%s%s", nav.status, nav.active and " (active)" or "",
        nav.refusal and (", refused: " .. tostring(nav.refusal)) or "")
    local settings = {}
    for _, key in ipairs({ "autoRecalc", "announce", "resume", "scale", "zonePenalty" }) do
        settings[#settings + 1] = key .. "=" .. tostring(ns.db and ns.db[key])
    end
    add("Settings: %s", table.concat(settings, " "))

    -- Ready quests
    local ready = ns.QuestScanner:Get()
    add("")
    add("Ready to turn in: %d", #ready)
    for _, q in ipairs(ready) do
        add("  [%s] %s (%d) -> %s", tostring(q.level or "?"), q.title or "?", q.questID,
            location(ns.TurnInLocator:Locate(q.questID)))
    end

    -- Route
    add("")
    add("Stops: %d", #nav.route)
    for i, stop in ipairs(nav.route) do
        local ids = {}
        for k, e in ipairs(stop.entries) do ids[k] = e.questID end
        add("  %d. %s%s -- %s%s  quests: %s", i, stop.skipped and "(skipped) " or "", stop.label,
            ("%s (%d) %.1f, %.1f [%s]"):format(ns.GetMapName(stop.mapID), stop.mapID, stop.mapX * 100, stop.mapY * 100,
                stop.source),
            stop.leg and ("  leg %d yd"):format(stop.leg) or "", table.concat(ids, ","))
    end
    if #nav.unlocated > 0 then
        add("No location for:")
        for _, q in ipairs(nav.unlocated) do add("  %s (%d)", q.title or "?", q.questID) end
    end
    return table.concat(out, "\n")
end
