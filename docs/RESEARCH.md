# Research notes (2026-11-29)

These notes resolve the items marked VERIFY in the original brief. "Confirmed" means it was read in source code: Blizzard's UI via the Gethe/wow-ui-source `forever` branch (build 1.60.1.71139), or the addon's own repository. Items checked only through search snippets are marked as such. curseforge.com, warcraft.wiki.gg and wowinterface.com were not reachable from the build environment.

## Shortest Path Forever: integration API (confirmed, commit 9d18e2a)

- Global `ShortestPathForever.API`, `version = 2`, `minor = 15`.
  - Callers must accept versions 1 and 2, reject later versions, and check that each function exists. Docs: `docs/api.md`; types: `types/API.lua`.
- `NavigateRoute(owner, stops, options)` guides through 1–64 stops **in the order given**.
  - A stop is `{map, x, y, title?, tooltip?, kind?, hold?, radius?, handins?, npc?, questID(s)?, z?}`, with 0–1 coordinates.
  - `hold = true` waits for the owner to resubmit instead of advancing on arrival. We use this so turn-ins drive progress.
  - `handins` hides the game's own pins for those quests.
  - `npc` (an integer NPC id) marks that NPC's nameplate.
  - Returns `false` in combat, without replacing guidance.
- `Cancel(owner)`, `CurrentStop(owner)`, `Ended(owner)` (`arrived` / `cleared` / `replaced` / `cancelled` / `skipped`), `Subscribe(cb)`, `ObserveStops`.
- `Estimate(fromMap|"player", x, y, toMap, x, y)` returns travel seconds; it is cached for 5 s. `EstimateWalks` is asynchronous. Both are candidates for a real cost matrix later.
- SPF already orders stops internally (`Journey/StopOrder.lua`: Held-Karp up to 8 stops, then nearest-next plus directed 2-opt). This is not exposed and is only used by its own "Journey stops" UI. Quest turn-ins are not batched into a route.
- When TomTom is absent, SPF installs a `TomTom` stand-in that holds **one** waypoint. This is why the TomTom provider steps aside when SPF's API is present and TomTom itself isn't loaded.
- `/way` is claimed only when free; `/path way` always works.

## Forever client facts (confirmed in Blizzard source unless noted)

- `## Interface: 16001`.
  - Used by SPF, Questie (`Questie_Forever.toc`) and several others.
  - Multi-flavour TOC suffix `_Camelot` (also `_Forever` per wiki search snippets). A single TOC with 16001 is enough.
- BigWigsMods packager maps interface `16???` to game type `forever` (CurseForge game id 88568) and supports `#@version-forever@` blocks.
- `C_QuestLog`: `IsComplete`, `ReadyForTurnIn` (nilable), `GetInfo`, `GetNumQuestLogEntries`, `GetQuestIDForLogIndex`, `GetNextWaypoint`, `GetQuestsOnMap` (QuestPOIMapInfo with `isQuestStart`).
- `C_Map`: `GetWorldPosFromMapPos`, `SetUserWaypoint`, `CanSetUserWaypointOnMap`. `C_SuperTrack` is present.
- No quest, map or super-track API carries secret-return flags; they only have `SecretArguments = "AllowedWhenUntainted"`.
- `GetQuestUiMapID(questID, ignoreWaypoint)` takes two arguments on Forever (from SPF's code comment).
- Turn-in lookup that works on Forever (from SPF's shipped code):
  1. `GetQuestUiMapID(id, true)`, then `(id, false)`;
  2. `GetQuestsOnMap(map)`, taking the POI with `not isQuestStart`;
  3. otherwise the start pin;
  4. otherwise `GetNextWaypoint`, which can be stale for completed quests.

## UI APIs (confirmed present on the forever branch)

- `ButtonFrameTemplate` + `ButtonFrameTemplate_HidePortrait`, `UIPanelButtonTemplate`, `WowScrollBoxList`, `MinimalScrollBar`.
- `CreateScrollBoxListLinearView`: `SetElementInitializer` accepts a frame type such as "Button" when an extent is set.
- `ScrollUtil.InitScrollBoxListWithScrollBar`, `MenuUtil.CreateContextMenu`.
- `Settings.RegisterAddOnSetting(category, variable, variableKey, variableTbl, type, name, default)` (the 11.0.2+ form). `Settings.OpenToCategory` takes `category:GetID()`.
- Addon compartment TOC fields `AddonCompartmentFunc` / `OnEnter` / `OnLeave`, `IconTexture`, `Category`.

## Existing addons that route turn-ins (corrected 2026-11-29)

The first version of this file said no addon orders turn-ins into a route. That was wrong. READMEs read directly on GitHub:

- **Roadbook** (Koslowsky1337/Roadbook): builds a turn-in round from the quest log and orders it by travel time: walking (straight line x 1.3), known flights, boats, Hearthstone, mage teleports; detours for undiscovered flight masters; XP per turn-in and in total. Requires TomTom and QuestieDB.
- **ReadyQuests** (jeferson-jcosta/Milkshakson-ReadyQuests): a tracker built around what can be turned in now, with a Route button through every turn-in, nearest first, reward-upgrade arrows, and dungeon/chain tags. Replaces the tracker.
- **Adventure Guide Forever** (cjber/adventure-guide-forever): journeys including hand-in stops, sent to Shortest Path Forever with `handins`; requires QuestieDB.
- **Commissions Forever** sends repeatable-commission finishers to Shortest Path Forever as one route.
- Snippet only (unconfirmed): "Quest Turn In Route Forever", "ForeverQuest" (nearest / turn-ins-first modes), "Polestar" (a detour budget for hand-ins on the way).

Where this addon differs: turn-in locations come from the game's own quest markers first (no data addon needed); no hard dependencies; the provider can be Shortest Path Forever, TomTom or the built-in pin; each stop is held until the quest is actually turned in. Where it is behind: Roadbook's time-based cost model (flights, boats, teleports). Using Shortest Path Forever's `Estimate` for that is the next planned step.

Not found (search snippets only, unconfirmed): Waypoint Tracker has a 3D arrow, a finder and `/way`; `/path` routes farming spawns and appears to target TBC.

## QuestieDB: licence and how to read it (2026-11-29)

- Both Questie's and QuestieDB's `LICENSE.md` say to treat their content as "all rights reserved" when in doubt: only contributors who agreed are under GPLv3. QuestieDB's API docs advise against bundling a copy or deriving data from a snapshot. Shortest Path Forever's `THIRD_PARTY.md` says "QuestieDB carries no licence; nothing is copied".
- So this addon does not bundle it. `Modules/QuestieSource.lua` reads it at runtime through the public API when it is installed (contract 2 or newer): `LibQuestieDB.Quest.Get(id, "finishedBy")` gives `{ {npcIDs}, {objectIDs} }`, `Npc.GetAll(id, {"spawns", "friendlyToFaction"})` / `Object.GetAll` give spawns by area id, and the `ZoneDB` private tables (Lua source strings) map area ids to uiMapIDs.
- Questie applies corrections after it starts; the reader waits for `Questie.API.isReady`.
- In a research prototype on the raw Forever data, 93% of 4,244 quests resolved to a finisher with map and coordinates (155 are dungeon areas, 91 have no finisher, 66 no spawn). About 46% of turn-ins have a follow-up quest from the same NPC (not used yet).

## Travel-time ordering: findings for the next step

From Shortest Path Forever's source and a toy simulation (random flight networks, 150-200 instances per size; the direction of the effects matters more than the exact numbers):
- `Estimate` is synchronous (0.5-2.5 ms cold, cached 5 s, 256 entries), `EstimateWalks` is asynchronous. A full directed matrix for 40 stops is about 1,600 calls: too much, so cluster by zone and estimate between cluster representatives, spread over frames.
- On straight-line costs the heuristic is 1.2-1.9% worse than optimal on average (worst about 20%); on real costs 0.2-0.5%, and with 8 restarts within 0.01%. Held-Karp adds almost nothing once costs are real.
- Planning a return to a hub saves 1.2-1.7% of total time but delays the last turn-in by about 14%: keep the route open.
