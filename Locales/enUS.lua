local _, ns = ...

-- Missing keys fall back to the key itself, so untranslated strings still read.
local L = setmetatable({}, { __index = function(t, k) rawset(t, k, k); return k end })
ns.L = L

L.ADDON_TITLE = "Completionist Q"
L.FRAME_TITLE = "Turn-in Route"

-- Summary / states
L.SUMMARY = "%d |4stop:stops; · %d |4quest:quests;"
L.SUMMARY_DIST = "%d |4stop:stops; · %d |4quest:quests; · ~%s"
L.SUMMARY_SKIPPED = "%d |4stop:stops; skipped"
L.EMPTY_TITLE = "Nothing to turn in"
L.EMPTY_BODY = "Quests you complete show up here,\nordered into one short route."
L.ROUTE_DONE = "All turn-ins done."
L.UNLOCATED_HEADER = "No known location"
L.UNLOCATED_HINT = "The game gave no turn-in point for this quest. Open it in the quest log to find the NPC."

-- Buttons
L.START = "Start route"
L.STOP = "Stop"
L.SKIP = "Skip"
L.RECALCULATE = "Recalculate"
L.RECALCULATE_TIP = "Plan again from where you stand, including skipped stops."
L.SKIP_TIP = "Skip the current stop for now. It moves to the end of the list."

-- Rows
L.SKIPPED = "Skipped"
L.CURRENT = "Next"
L.MORE_COUNT = "+%d more"
L.MORE_LABEL = "%s (+%d more)"
L.QUEST_FALLBACK = "Quest %d"
L.JOIN = "%s  ·  %s"
L.OTHER_CONTINENT = "other continent"
L.YARDS = "%d yd"
L.KYARDS = "%.1fk yd"
L.SOURCE_POI = "Location from the quest log map"
L.SOURCE_QDB = "Location from QuestieDB (may be approximate)"
L.SOURCE_DB = "Location from bundled data (may be approximate)"
L.SOURCE_START = "Location of the quest giver (turn-in is usually here)"
L.SOURCE_WAYPOINT = "Next waypoint toward the turn-in"
L.CLICK_HINT = "|cff00ff00Left-click|r go here next   |cff00ff00Right-click|r options"
L.MENU_GO_NEXT = "Go here next"
L.MENU_SKIP = "Skip"
L.MENU_UNSKIP = "Un-skip"
L.MENU_SHOW_MAP = "Show on map"

-- Status line
L.STATUS_IDLE = "Ready"
L.STATUS_GUIDING = "Guiding with %s"
L.STATUS_LOST = "Guidance was cleared or replaced. Press Start to resume."
L.STATUS_COMBAT = "Waiting for combat to end…"
L.STATUS_NO_PROVIDER = "No waypoint method available."
L.STATUS_REFUSED = "%s refused the route."
L.STATUS_REFUSED_WHY = "(%s)"
L.STATUS_ALL_SKIPPED = "Only skipped stops are left. Recalculate brings them back."

-- Providers
L.PROVIDER_AUTO = "Automatic"
L.PROVIDER_SPF = "Shortest Path Forever"
L.PROVIDER_TOMTOM = "TomTom"
L.PROVIDER_NATIVE = "Map pin (built-in)"
L.PROVIDER_NOT_LOADED = "%s |cff9d9d9d(not loaded)|r"

-- Chat
L.CHAT_NEXT = "Next turn-in: %s (%s)"
L.CHAT_DONE = "All turn-ins done."
L.CHAT_REFUSED = "%s refused the route%s. Is it switched on in its settings?"
L.CHAT_ONLY_SKIPPED = "Only skipped stops are left. Press Recalculate to bring them back."
L.CONFIG_IN_COMBAT = "Settings can't be opened during combat."
L.CHAT_READY_HEADER = "Quests ready to turn in (%d):"
L.CHAT_NONE_READY = "No quests are ready to turn in."
L.HELP = "Commands: /cq (toggle window), /cq start, /cq stop, /cq skip, /cq recalc, /cq ready, /cq config, /cq report, "
    .. "/cq minimap (show or hide the minimap button), /cq version"

-- Bug report window
L.REPORT_TITLE = "Completionist Q report"
L.REPORT_HINT = "Copy this (Ctrl+C) into a bug report. It lists your ready quests and where each location came from, "
    .. "and has no character name."

-- Settings
L.SETTING_PROVIDER = "Waypoint method"
L.SETTING_PROVIDER_TIP = "How each leg is guided. Automatic prefers Shortest Path Forever, then TomTom, then the built-in map pin."
L.SETTING_AUTORECALC = "Update route when quests change"
L.SETTING_AUTORECALC_TIP = "When a quest becomes ready (or stops being ready) during a route, plan again. The current stop stays first."
L.SETTING_ANNOUNCE = "Announce next stop in chat"
L.SETTING_ANNOUNCE_TIP = "Print one chat line when the route moves to a new stop."
L.SETTING_RESUME = "Resume route after reload"
L.SETTING_RESUME_TIP = "If a route was running when you logged out or reloaded, start it again."
L.SETTING_SCALE = "Window scale"
L.SETTING_MINIMAP = "Show minimap button"
L.SETTING_MINIMAP_TIP = "A round button on the minimap's edge: click toggles the window, right-click opens settings, drag moves it. "
    .. "The entry in the minimap's addon drawer stays either way."

-- Compartment tooltip
L.COMPARTMENT_READY = "%d |4quest:quests; ready to turn in"
L.COMPARTMENT_HINT = "|cff00ff00Click|r toggle window   |cff00ff00Right-click|r settings"

-- Minimap button
L.MINIMAP_DRAG_HINT = "|cff00ff00Drag|r move around the minimap"
L.MINIMAP_SHOWN = "Minimap button shown."
L.MINIMAP_HIDDEN = "Minimap button hidden. /cq minimap brings it back."
