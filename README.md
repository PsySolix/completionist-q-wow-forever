# Completionist Q

A WoW: Forever addon that plans **one short route through all your quest turn-ins** and guides you stop by stop.

1. Reads the quest log for quests that are ready to turn in.
2. Finds each turn-in location (the game's own quest POIs first, bundled data as fallback).
3. Orders the stops into a short route (nearest-neighbour + 2-opt + Or-opt). Quests handed in at the same NPC become one stop.
4. Hands the route to a travel planner and moves on when you turn in, not just when you arrive.

Guidance providers, picked automatically (or chosen in Settings):

| Provider | What you get |
|---|---|
| [Shortest Path Forever](https://www.curseforge.com/wow/addons/shortest-path-forever) | Full multi-leg travel (flights, boats, portals) through every stop, numbered pins, "Stop 2 of 5". Uses its public `ShortestPathForever.API.NavigateRoute`. |
| TomTom | Straight-line arrow to the current stop. |
| Built-in map pin | The game's own user waypoint and super-track arrow. No dependencies. |

## Screenshots

> **Preview renders, not in-game captures.** The client can't run where this was built. Each image is drawn from what the real addon code displays: it runs against a fake WoW API with a sample quest log, and is then rendered with Blizzard's UI art and lookalike fonts. They will be replaced with real screenshots after in-game testing. How they're made: [tools/screenshots](tools/screenshots/README.md).

| Route in progress | Before starting |
|---|---|
| <img src="docs/screenshots/window-route.png" width="412" alt="Main window during a route: the current stop is highlighted in gold with the turn-in icon, two quests share one stop, one stop is skipped and one quest has no known location"> | <img src="docs/screenshots/window-preview.png" width="412" alt="Main window before starting: the planned order with numbered stops and distances"> |
| The current stop is highlighted, quests at one NPC share a stop, skipped stops are dimmed at the bottom, and quests without a location are listed apart. | The planned order with distances between stops. Skip is disabled until the route starts. |

| Stop tooltip | Stop menu (right-click) |
|---|---|
| <img src="docs/screenshots/tooltip-stop.png" width="560" alt="Tooltip beside the window listing both quests handed in at the stop, with level colours, the coordinates and the location source"> | <img src="docs/screenshots/menu-stop.png" width="412" alt="Context menu on a stop with Go here next, Skip and Show on map"> |
| Every quest handed in at the stop, with level colours, the coordinates and where the location came from. | Go here next, Skip / Un-skip, Show on map. |

| Nothing to turn in | Guidance cleared |
|---|---|
| <img src="docs/screenshots/window-empty.png" width="412" alt="Empty state: Nothing to turn in, with all buttons disabled"> | <img src="docs/screenshots/window-lost.png" width="412" alt="Status line in orange: guidance was cleared or replaced, press Start to resume"> |
| The empty state. | Cleared or replaced in Shortest Path Forever: the route is kept and Start resumes it. |

**Settings** (Options > AddOns > Completionist Q)

<img src="docs/screenshots/settings.png" width="725" alt="Settings panel: waypoint method dropdown, three checkboxes and a window scale slider">

| Minimap addon drawer | Chat |
|---|---|
| <img src="docs/screenshots/compartment.png" width="460" alt="Addon compartment entry with a tooltip showing 8 quests ready to turn in"> | <img src="docs/screenshots/chat.png" width="496" alt="Chat output of /cq ready and next-stop announcements"> |
| The ready count at a glance. Click toggles the window; right-click opens settings. | `/cq ready` lists each quest's turn-in location and its source. The route announces each new stop. |

## Usage

- `/cq` toggles the window (or click it in the minimap's addon drawer; right-click opens settings).
- **Start route** / **Stop**, **Skip** (current stop moves to the end), **Recalculate** (plan again from where you stand, skipped stops included).
- Click a stop to go there next. Right-click a stop for Skip / Un-skip / Show on map.
- `/cq ready` prints the ready quests with their resolved locations and source (good for bug reports).
- `/cq start | stop | skip | recalc | config`

## Design notes

**Performance**
- Event-driven, with no `OnUpdate`. `QUEST_LOG_UPDATE` storms only mark the scan dirty. A coalesced refresh (0.3 s) runs only while a route is active or the window is open. `READY_CHANGED` fires only when the set of ready quests really changed.
- The scanner uses `C_QuestLog.GetQuestIDForLogIndex` and calls `GetInfo` (which allocates a table) only for quests that are ready.
- Turn-in locations are cached per quest. `GetQuestsOnMap` is memoised per planning pass, so many quests on one map cost one call.
- The planner precomputes a flat cost matrix; 40 stops solve in a few milliseconds.
- An unchanged route is never resubmitted to Shortest Path Forever (that would trigger a replan).
- The UI is created on first open. Rows are pooled by the ScrollBox and set their scripts once. The only timer is a 1 s distance ticker, which exists only while the window is open and a route runs.

**UI**
- Native templates only: `ButtonFrameTemplate` (portrait hidden), `WowScrollBoxList` + `MinimalScrollBar`, `UIPanelButtonTemplate`, `MenuUtil` context menus, `GameTooltip` helpers, the 11.0.2+ `Settings` API, and the TOC addon compartment.
- Movable and clamped, closes with Escape, position saved per account, scale setting.
- One clear current stop (gold accent plus the turn-in icon). Skipped stops are dimmed at the bottom. Quests without a known location are listed apart with a hint, not silently dropped. An explicit empty state.
- The status line says which provider is guiding, and whether guidance was cleared, replaced or is waiting for combat to end.

**Forever specifics** (verified against Blizzard's `forever` UI source, build 1.60.1)
- `## Interface: 16001`.
- `GetQuestUiMapID(questID, ignoreWaypoint)` takes two arguments on Forever.
- None of the quest, map or super-track APIs used here return secret values.

## Data sources

`Data/TurnIns.lua` is generated by `tools/build_turnins.py` from a neutral JSON file. It is currently empty: the live client POIs do the work. The planned source is QuestieDB, which is GPL-3.0; this addon is GPL-3.0-or-later partly so that data can be bundled. Record the source and licence in the generated header.

## Development

```
lua5.1 tests/run.lua            # or: pip install lupa && python3 tools/run_tests.py
luacheck .
```

The tests run outside the game against a small fake of the WoW API (`tests/wowmock.lua`):
- route quality is checked against brute force;
- the flow is covered end to end: quest log → scanner → locator → planner → navigator → Shortest Path Forever / map pin, including combat retry and cleared guidance;
- a UI smoke test builds the window with permissive mocks.

Layout and feel still need the real client: see [docs/TESTING.md](docs/TESTING.md).

```
Core/Init.lua            namespace, events, coalescing, saved vars, slash, compartment
Modules/QuestScanner.lua ready-to-turn-in quests
Modules/TurnInLocator.lua quest -> turn-in location (poi > db > start pin > waypoint)
Modules/RoutePlanner.lua pure-Lua solver (no WoW API)
Modules/Waypoints.lua    providers: Shortest Path Forever, TomTom, built-in pin
Modules/Navigator.lua    route state, skip/go-next/recalculate, advance on QUEST_TURNED_IN
UI/MainFrame.lua         the window
UI/Settings.lua          settings panel
Data/TurnIns.lua         generated fallback data
```

## Releasing

Push a `v*` tag and `.github/workflows/release.yml` tests, packages and uploads to CurseForge (WoW Forever game version, from `## Interface: 16001`). One-time setup and troubleshooting: [docs/CURSEFORGE.md](docs/CURSEFORGE.md).

## Licence

GPL-3.0-or-later. See [LICENSE](LICENSE).
