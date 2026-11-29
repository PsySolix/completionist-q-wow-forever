# Changelog

## Unreleased

First version.

- Finds the quests in your log that are ready to turn in and plans one short route through all of them. Quests handed in at the same NPC become one stop.
- Guides you stop by stop with Shortest Path Forever (full travel planning), TomTom, or the built-in map pin, and moves on when you turn the quest in.
- Window with the ordered stops, tooltips, a right-click menu (go here next, skip, show on map), Start / Skip / Recalculate, a settings page and an entry in the minimap addon drawer.
- A classic round button on the minimap's edge, next to the drawer entry: click toggles the window, right-click opens settings, drag moves it around the minimap. Hide it in settings or with `/cq minimap`.
- Turn-in locations come from the game's own quest markers, and from QuestieDB too when it is installed.
- A route in progress is not reshuffled when your quest log changes, and it resumes after a reload.
- `/cq report` gives a copyable snapshot for bug reports; `/cq version` prints the version.
