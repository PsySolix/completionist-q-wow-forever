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

| Only skipped stops left | Route refused |
|---|---|
| <img src="docs/screenshots/window-skipped.png" width="407" alt="Window with every stop dimmed and an orange status line: only skipped stops are left, Recalculate brings them back"> | <img src="docs/screenshots/window-refused.png" width="407" alt="Window with a red status line: Shortest Path Forever refused the route"> |
| Everything left is skipped. The window says so instead of claiming the route is done. Recalculate or Start brings the stops back. | The provider did not accept the route (for example Journeys are switched off in Shortest Path Forever). The chat line explains what to check. |

**Bug report** (`/cq report`)

<img src="docs/screenshots/report.png" width="587" alt="Report window: a selected, copyable text with versions, providers, ready quests with where each location came from, and the planned route">

**Settings** (Options > AddOns > Completionist Q)

<img src="docs/screenshots/settings.png" width="725" alt="Settings panel: waypoint method dropdown, three checkboxes and a window scale slider">

| Minimap addon drawer | Chat |
|---|---|
| <img src="docs/screenshots/compartment.png" width="460" alt="Addon compartment entry with a tooltip showing 8 quests ready to turn in"> | <img src="docs/screenshots/chat.png" width="496" alt="Chat output of /cq ready and next-stop announcements"> |
| The ready count at a glance. Click toggles the window; right-click opens settings. | `/cq ready` lists each quest's turn-in location and its source. The route announces each new stop. |

## Usage

- `/cq` toggles the window (or click it in the minimap's addon drawer; right-click opens settings).
- The round button on the minimap's edge does the same; drag it to move it around the minimap. Hide it in settings or with `/cq minimap` (again to bring it back).
- **Start route** / **Stop**, **Skip** (current stop moves to the end), **Recalculate** (plan again from where you stand, skipped stops included).
- Click a stop to go there next. Right-click a stop for Skip / Un-skip / Show on map.
- `/cq ready` prints the ready quests with their resolved locations and source.
- `/cq report` opens a selectable snapshot (versions, providers, every ready quest with where its location came from, the planned route) to paste into a bug report. It contains no character name.
- `/cq start | stop | skip | recalc | config | minimap | version`

## Install and test without CurseForge

You do not need CurseForge, a release or the packager to try the addon. It only has to sit in the game's AddOns folder in a folder called exactly `CompletionistQ`, so that `AddOns/CompletionistQ/CompletionistQ.toc` exists.

**1. Find the AddOns folder.** On the live WoW: Forever client it is `World of Warcraft/_forever_/Interface/AddOns/` (`_classic_beta_` on the beta; this is what Shortest Path Forever's README says too). If you are not sure where the game is installed, open the Battle.net app, pick the game, then Options → Show in Explorer.

**2. Put the files there.** Pick one:

| Way | Steps |
|---|---|
| **Download from GitHub** | Repository page → Code → Download ZIP (sign in first: the repository is private). Unzip it, rename the folder `completionist-q-wow-forever-<branch>` to `CompletionistQ`, and move it into AddOns. Make sure there is no extra folder level. |
| **Clone with git** (best for testing a lot) | In the AddOns folder: `git clone https://github.com/PsySolix/completionist-q-wow-forever.git CompletionistQ` (you will be asked to sign in). Update later with `git pull`, then `/reload` in game. |
| **Clean zip from a checkout** | `git archive --prefix=CompletionistQ/ --format=zip -o CompletionistQ.zip HEAD`, then unzip it into AddOns. Only the addon files are included (no tests, tools or docs). It contains what is committed, so commit first. |
| **Packaged zip from GitHub** | Actions tab → *Package (no upload)* → Run workflow → download the `CompletionistQ` artifact and unzip it into AddOns. The version number is filled in. Or push a tag such as `v0.1.0-beta1`: the *Release* workflow tests and packages it and attaches the zip to a GitHub release. It skips CurseForge while no project ID and token are set up. |
| **Symlink (developing)** | Point AddOns/CompletionistQ at your checkout so edits show up after `/reload`. macOS/Linux: `ln -s /path/to/checkout "/path/to/AddOns/CompletionistQ"`. Windows: `mklink /J "C:\...\AddOns\CompletionistQ" "C:\path\to\checkout"`. |

**3. Switch it on.** Start the game (or `/reload` if it is running). At the character select screen open AddOns and tick *Completionist Q*. If it is marked out of date, tick *Load out of date AddOns*: the TOC says interface 16001, the build the addon was written against. See which one your client is with `/dump (select(4, GetBuildInfo()))`.

**4. First checks.** Turn on Lua errors with `/console scriptErrors 1`, then:

- `/cq version` prints `dev` for an unpackaged copy, or the version for a packaged zip.
- `/cq` opens the window. `/cq ready` lists your finished quests with where each turn-in location came from.
- `/cq report` opens a copyable snapshot. Paste it into a bug report.
- Then the checklist in [docs/TESTING.md](docs/TESTING.md).

**5. Try each guidance method.** Shortest Path Forever, TomTom and QuestieDB are all optional. At the character select screen, switch them off and on in the AddOns list and run the same route again:

| Enabled | What to expect |
|---|---|
| only Completionist Q | the built-in map pin and arrow; locations from the game's quest markers |
| + TomTom | an arrow to the current stop |
| + Shortest Path Forever | the whole route with numbered pins, flights and boats |
| + QuestieDB (and Questie) | quests without a quest marker get a location from QuestieDB: `/cq ready` shows `[questiedb]` |

**Reset.** Settings are saved when you log out. To start clean, close the game and delete `WTF/Account/<ACCOUNT>/SavedVariables/CompletionistQ.lua` (shared settings) and `WTF/Account/<ACCOUNT>/<Realm>/<Character>/SavedVariables/CompletionistQ.lua` (the route to resume).

**Without the game.** The logic is tested outside it: `python3 tools/run_tests.py` (needs `pip install lupa`) or `lua5.1 tests/run.lua`. That covers planning, the flow from quest log to guidance, event ordering and the UI code against a fake client, but not how it looks or feels: only the game can tell you that.

## Design notes

**Performance**
- Event-driven, with no idle `OnUpdate` (one exists only while you drag the minimap button). `QUEST_LOG_UPDATE` storms only mark the scan dirty. A coalesced refresh (0.3 s) runs only while a route is active or the window is open. `READY_CHANGED` fires only when the set of ready quests really changed.
- The scanner uses `C_QuestLog.GetQuestIDForLogIndex` and calls `GetInfo` (which allocates a table) only for quests that are ready.
- Turn-in locations are cached per quest. `GetQuestsOnMap` is memoised per planning pass, so many quests on one map cost one call.
- The planner precomputes a flat cost matrix and runs nearest-neighbour, 2-opt and Or-opt, plus a few randomised restarts (fewer on long routes, so 40 stops stay around 10 ms). The restarts use a fixed seed: the same stops always give the same route.
- A change in the quest log does not reshuffle a running route. The current order is kept, new stops slot in at their cheapest place, and the route only changes when a fresh solve saves about 30 seconds of walking or 10% of the route.
- An unchanged route is never resubmitted to Shortest Path Forever (that would trigger a replan).
- The UI is created on first open. Rows are pooled by the ScrollBox and set their scripts once. The only timer is a 1 s distance ticker, which exists only while the window is open and a route runs.

**UI**
- Native templates only: `ButtonFrameTemplate` (portrait hidden), `WowScrollBoxList` + `MinimalScrollBar`, `UIPanelButtonTemplate`, `MenuUtil` context menus, `GameTooltip` helpers, the 11.0.2+ `Settings` API, the TOC addon compartment, and a classic minimap button made from Blizzard's own minimap art.
- Movable and clamped, closes with Escape, position saved per account, scale setting.
- One clear current stop (gold accent plus the turn-in icon). Skipped stops are dimmed at the bottom. Quests without a known location are listed apart with a hint, not silently dropped. An explicit empty state.
- The status line says which provider is guiding, and whether guidance was cleared, replaced, refused (with the reason), is waiting for combat to end, or only skipped stops are left.

**Reliability**
- A handler that errors does not stop the ones after it, so one bug cannot keep the route from advancing. The error still reaches your error handler (BugSack and the like).
- Waypoints and super-tracking are never written from addon code during combat (they taint the map). The route waits for combat to end, and says so.
- A route saved at logout is resumed once the quest log has loaded: it keeps trying for 15 seconds instead of giving up on the first empty log.

**Forever specifics** (verified against Blizzard's `forever` UI source, build 1.60.1)
- `## Interface: 16001`.
- `GetQuestUiMapID(questID, ignoreWaypoint)` takes two arguments on Forever.
- None of the quest, map or super-track APIs used here return secret values.
- Every client function, event and template name the addon uses is checked to exist in that source; see Development.

## Data sources

Turn-in locations come from, in order:

1. **The game's own quest map markers** (`C_QuestLog.GetQuestsOnMap`): the turn-in marker of each completed quest. This needs no data file and follows Forever's own changes.
2. **QuestieDB, read at runtime, if it is installed.** The addon reads the quest's finisher and spawn points through QuestieDB's public API (the same way Shortest Path Forever does) and picks the spawn nearest you, for your faction. It waits until Questie has applied its own corrections. Nothing is copied: QuestieDB's licence is unsettled ("all rights reserved" unless a contributor has agreed otherwise) and its authors ask addons not to bundle or snapshot it.
3. **`Data/TurnIns.lua`**, a small bundled table. It is empty. It exists for hand-checked rows only (for example a dungeon entrance the other sources lack), generated by `tools/build_turnins.py`.
4. The quest's start marker, then the game's next-waypoint hint.

Quests with no location are listed apart in the window, not dropped.

## Development

```
lua5.1 tests/run.lua            # or: pip install lupa && python3 tools/run_tests.py
luacheck .
```

The tests run outside the game against a small fake of the WoW API (`tests/wowmock.lua`):
- route quality is checked against brute force, plus determinism, multi-start and keep-the-order behaviour;
- the flow is covered end to end: quest log → scanner → locator (including a fake QuestieDB) → planner → navigator → Shortest Path Forever / map pin, with combat retry, cleared guidance, resume after login, refused routes and event-order edge cases;
- the UI smoke test builds every window with strict widgets: a misspelled widget method fails the test;
- the tests load the addon in exactly the TOC's order, and a test fails if an addon file is missing from the TOC (or listed but absent), which the game would otherwise silently skip;
- **every client function, event, template and table member name the addon uses must be listed in `tests/verified_api.lua`**, which is only written after each name has been found somewhere in Blizzard's own Forever UI source. Adding or misspelling an API call fails the tests until it is verified:

```
git clone --depth 1 --branch forever https://github.com/Gethe/wow-ui-source.git
python3 tools/verify_api.py wow-ui-source       # needs lupa and ripgrep
```

This is a typo and removal check: it proves the name exists in Blizzard's source, not that the object we call it on has it, nor that arguments and return values are right (those were read against the API documentation by hand). The limits are listed in `tools/verify_api.py`.

Layout and feel still need the real client: see [docs/TESTING.md](docs/TESTING.md). Ideas for the next UI round are in [docs/UI_REVIEW.md](docs/UI_REVIEW.md).

```
Core/Init.lua              namespace, events (error-isolated), coalescing, saved vars, slash, compartment
Modules/QuestScanner.lua   ready-to-turn-in quests
Modules/QuestieSource.lua  optional runtime read of QuestieDB
Modules/TurnInLocator.lua  quest -> turn-in location (poi > QuestieDB > bundled > start pin > waypoint)
Modules/RoutePlanner.lua   pure-Lua solver and keep-the-order refinement (no WoW API)
Modules/Waypoints.lua      providers: Shortest Path Forever, TomTom, built-in pin
Modules/Navigator.lua      route state, skip/go-next/recalculate, advance on QUEST_TURNED_IN, resume
Modules/Report.lua         the /cq report text
UI/MainFrame.lua           the window
UI/ReportFrame.lua         the report window
UI/MinimapButton.lua       the round button on the minimap's edge (drag to move)
UI/Settings.lua            settings panel
Data/TurnIns.lua           small bundled table (empty)
tests/api_scan.lua         lists the client names the addon uses (shared by the test and the verifier)
tools/                     test runner, API verifier, data generator, screenshot pipeline
```

## Releasing

Push a `v*` tag and `.github/workflows/release.yml` tests, packages and uploads to CurseForge (WoW Forever game version, from `## Interface: 16001`). One-time setup and troubleshooting: [docs/CURSEFORGE.md](docs/CURSEFORGE.md).

## Licence

GPL-3.0-or-later. See [LICENSE](LICENSE).
