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

## Existing addons (search snippets only)

- ForeverQuest is a Questie-like tracker with `/fq nearest`. Waypoint Tracker has an arrow, a finder and `/way`. `/path` (a different addon from SPF) routes farming spawns and appears to target TBC.
- None was found that orders many quest turn-ins into one route. "Forever 5m4rtWay" and "Dungeon Assistant" may overlap and are worth a look.
