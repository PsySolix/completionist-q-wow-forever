# UI review (2026-11-29)

A review of the main window, tooltip, menu, status line, settings and minimap drawer entry. It is based on the code in `UI/` and the preview renders in `docs/screenshots/`. Nothing here is implemented yet: this is a list to pick from.

## What already works well

- **It looks native.** It uses Blizzard's own frame, list, button, menu and settings templates, so it fits next to the quest log and the map.
- **One clear current stop.** A gold accent and the turn-in icon mark it, and it is always first.
- **It never hides anything.** Skipped stops stay in the list, dimmed at the bottom. Quests without a location get their own rows and a hint. The empty state says what will appear there.
- **An honest status line.** It says who is guiding, and whether guidance was cleared, replaced, refused, is waiting for combat to end, or only skipped stops are left.
- **Cheap to run.** The window is created on first open and rows are pooled. The only timer is the distance ticker, and it runs only while it is visible.

## Findings, most useful first

| # | Finding | Why it matters | Suggestion | Effort |
|---|---|---|---|---|
| 1 | **No compact mode during a route.** The window is 340×440 and is the only view. | While travelling you only need the next stop. The full window covers the world and gets closed, and then the distance and status are gone too. | A collapsible one-line tracker: `Next: The Defias Brotherhood · 60 yd · 1/5` with Skip and Expand buttons. Remember the collapsed state. | M |
| 2 | **No key bindings.** | Skip and next stop are frequent actions during a route. | `Bindings.xml`: Toggle window, Skip, Start/Stop, Recalculate. | S |
| 3 | **Distances are per leg, in yards only.** The summary shows a total in yards. | Yards don't tell you how long the route takes. With Shortest Path Forever installed, real travel time is available. | Show an ETA in minutes from SPF `Estimate` when present, and `Stop 2 of 5` in the status line. Keep yards as the fallback. | M |
| 4 | **No reward information.** | Players prioritise turn-ins by reward. Roadbook shows XP per turn-in and in total. | XP and money per stop in the tooltip, and totals in the summary. Optionally, value item rewards through Flipper Forever's public `FlipperForever.API.GetValue(itemID)` when it is installed, and mark the most valuable choice. | M |
| 5 | **The status line cuts off long text.** It doesn't wrap, so "refused the route (reason)" loses the reason; the full text is only in chat. | The reason is the useful part. | Allow two lines, or show the full status in a tooltip on the status line. | S |
| 6 | **Low-contrast sub-lines.** Zone and distance use `GameFontDisableSmall`: grey on a dark background. | Hard to read at a 0.7–0.8 scale and on bright screens. | A lighter grey (for example `GameFontHighlightSmall` at 70% alpha) for zone and distance. Keep `Disable` for skipped rows only, so skipped stops still stand out. | S |
| 7 | **"No known location" rows do nothing.** Clicking them has no effect. | The player still has to find the NPC. | Left-click opens the quest in the quest log. Right-click gives "Show quest giver on map" when a start pin exists. | S |
| 8 | **No grouping by zone.** | Long routes cross several zones, and the zone repeats on every row. | Zone header rows, or a subtle zone colour strip, when the route covers 2 or more zones. | M |
| 9 | **The window can't be resized.** The list height is fixed. | Seven stops fill it; long routes need scrolling, and short routes leave empty space. | A resize grip with minimum and maximum bounds. Save the size with the position. | S |
| 10 | **Start and Stop share one button that changes its label.** | The route's state is not visible at a glance from the button. | Keep one button but change its colour or icon too (for example a stop square while running). The status line already helps here. | S |
| 11 | **The minimap drawer tooltip shows only a count.** | Hovering could answer "where next?" without opening the window. | List the next three stops and the total distance or ETA. | S |
| 12 | **The order can't be changed by hand except with "Go here next".** | Players sometimes want to batch a town visit. | Drag to reorder, or "Move up/down" in the right-click menu. Keep the current stop pinned. | M |

Effort: **S** is a few lines to an hour. **M** is a new widget or a data source.

## Suggested order

1. Quick wins: findings 2, 5, 6, 7, 9 and 11, all small.
2. The compact tracker (1). This is the biggest change to how the addon feels during a route.
3. ETA and progress (3), then rewards (4), which can use Flipper Forever when it is installed.
4. Zone grouping (8) and manual reordering (12), if players ask for them.

Each change needs a screenshot scene in `tools/screenshots` and a line in `docs/TESTING.md`, as the existing ones have.
