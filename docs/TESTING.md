# In-game test plan (WoW: Forever client)

The code is unit-tested outside the game. Everything below needs the real client. Report anything odd with the output of `/cq ready`, plus a screenshot.

## Setup

Install the addon without CurseForge, switch it on and turn on Lua errors as described in the README: [Install and test without CurseForge](../README.md#install-and-test-without-curseforge).

Run the whole checklist with **only Completionist Q** enabled, then repeat the route sections with Shortest Path Forever, with TomTom, and with QuestieDB (and Questie) enabled. Switch addons at the character select screen.

## 1. Loading

- [ ] The addon list shows "Completionist Q" under the *Quests* category, with the map icon, and is not marked out of date (Interface 16001).
- [ ] No Lua errors at login or on `/reload`.
- [ ] The minimap addon drawer has an entry. Hover shows the ready count. Click toggles the window; right-click opens settings.
- [ ] A round map-icon button sits on the minimap's edge (lower left), with the gold ring, drawn above the minimap's border and not hidden behind it. Hover shows the same tooltip plus a drag hint; left-click toggles the window, right-click opens settings.
- [ ] Drag the button: it slides around the minimap's edge and follows the cursor all the way round. `/reload`: it is where you dropped it.
- [ ] With a square-minimap addon (SexyMap, ElvUI, Leatrix Plus "square minimap") if available: the button runs along the square's edges and corners, not inside the map.
- [ ] Settings > "Show minimap button" off hides it at once; `/cq minimap` brings it back and says so in chat (the setting follows). Hidden, then `/reload`: it stays hidden. The drawer entry stays either way.

## 2. Scanner and locator (main VERIFY items)

Have at least 3 completed quests in the log, ideally in two zones, two of them at the same NPC.
- [ ] `/cq ready` lists exactly the completed quests. Each shows a zone, coordinates and a source in brackets.
- [ ] Note how many say `[poi]` vs `[start]` / `[waypoint]` / `?`. `poi` is expected for most. Anything else means the live API didn't give a turn-in point, which tells us how much the bundled data is needed.
- [ ] Coordinates match the "?" turn-in icon on the world map.
- [ ] Repeat with a turn-in in a city (sub-map) and inside a cave if possible.

## 3. Window and UI

- [ ] `/cq` opens the window: title, summary line ("3 stops · 4 quests · ~1.2k yd"), status line, list, three buttons.
- [ ] Rows are readable, with no overlapping text. Long quest names truncate cleanly.
- [ ] Two quests at one NPC show as one row ("Quest A +1 more"). The tooltip lists both with level colours.
- [ ] Quests without a location appear at the bottom with "?" and "No known location".
- [ ] With nothing completed, the empty state shows and Start is disabled.
- [ ] Drag to move, `/reload`: position is kept. Escape closes. The scale setting works.
- [ ] Open and close during combat: no errors.

## 4. Guidance with Shortest Path Forever

- [ ] Start route: SPF shows "Stop 1 of N", numbered pins, and a route line through the stops in the same order as the window.
- [ ] Arriving at a stop does **not** skip it (stops are held). Turn in: the route moves to the next stop within about a second.
- [ ] At a shared NPC, turning in one of two quests keeps the stop. Turning in the second advances.
- [ ] The game's own "?" pins for routed quests are hidden while the route is drawn (SPF `handins`).
- [ ] Complete a new quest mid-route: it gets inserted, and the current stop stays first.
- [ ] Skip: the current stop goes to the bottom (dimmed) and SPF moves on. Recalculate brings it back.
- [ ] Clear the journey from SPF's own tracker: the status line says guidance was cleared, and Start resumes.
- [ ] Start a route while in combat: the status says "Waiting for combat to end…" and guidance starts after combat.
- [ ] The last turn-in prints "All turn-ins done." and SPF's route is cleared.

## 5. Guidance without SPF

- [ ] TomTom only: the arrow points to the current stop and moves on after the turn-in. No stray TomTom waypoints remain after Stop.
- [ ] Neither addon: the built-in map pin and super-track arrow are set. Placing your own map pin, then finishing the route, keeps your pin.

## 6. Reload and resume

- [ ] With a route running, `/reload`: within a few seconds it resumes ("Resume route after reload" setting on). Try it also right after a fresh login, where the quest log loads slowly: it should still resume (it retries for 15 seconds).
- [ ] With the setting off, it does not resume.
- [ ] Turn in everything, `/reload`: nothing resumes and nothing is printed.

## 6b. Re-planning, skipping, errors

- [ ] Mid-route, complete one more quest: it is slotted into the list, and the order of the other stops does not change (unless the new order is much shorter).
- [ ] Skip the only stop: the status says only skipped stops are left (not "All turn-ins done"). Press Start: the stop comes back.
- [ ] Right-click a stop → Skip, then (route stopped) click the dimmed row: it starts at that stop.
- [ ] In Shortest Path Forever, switch Journeys off and Start: the status says it did not accept the route, with a hint.
- [ ] Start a route in combat with the built-in pin as the method: nothing is placed until combat ends. Stop in combat: the pin is removed afterwards.
- [ ] `/cq version` prints the version; `/cq report` opens a box with the report selected. Ctrl+C then paste into a text editor: check it has no character name.
- [ ] Change the window scale in settings: the window's top-left corner stays put.
- [ ] Install QuestieDB (and Questie), then complete a quest whose turn-in marker is missing on the map: `/cq ready` shows `[questiedb]` for it, with the right NPC.
- [ ] Log in with a route running and QuestieDB + Questie installed: it resumes even though Questie takes a while to become ready (up to about a minute); a quest located only through QuestieDB joins the route once Questie is ready, without pressing anything.
- [ ] Log in right after the client starts (slow quest log): quests whose names show as "Quest 1234" at first get their real name within a few seconds, in the window and in Shortest Path Forever's tracker.
- [ ] Switch Journeys off in Shortest Path Forever, Start, then switch them on again within about ten seconds: the route is picked up without pressing Start (it is offered again a few times).
- [ ] Any Lua error at all (BugSack or the red popup) is a bug: copy it. The traceback shows which event handler it came from.

## 7. Performance

- [ ] With the window closed and no route running, `/cq` should cost nothing. Check with an addon CPU profiler, or `/run UpdateAddOnMemoryUsage() print(GetAddOnMemoryUsage("CompletionistQ"))` before and after a few minutes of questing. Memory should stay flat.
- [ ] Looting quest items quickly (QUEST_LOG_UPDATE storm) during a route causes no hitching.

## 8. Real screenshots

- [ ] Take in-game screenshots of the same scenes as `docs/screenshots/` (route, preview, tooltip, menu, empty, guidance cleared, only skipped stops left, route refused, report, settings, compartment, chat). Replace the preview renders with them, and drop the "Preview renders" note from the README.
