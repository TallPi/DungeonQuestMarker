# Changelog

## 1.1.0
- **New: dungeon quest window.** Lists your dungeon quests by dungeon, in level order, in the same style as Turn-In Tracker.
  - Active dungeon quests, and quests leading to one, with finished ones first.
  - Dungeon quests you haven't started yet (needs Questie). If one needs earlier quests first, the first quest you can take is listed instead.
- Click a quest to open the map at the quest giver, objective, dungeon entrance or turn-in. Shift-click (or the right-click menu) pins it on the map, using TomTom if it's installed.
- **Dungeons to show:** a checkbox list in the options menu to pick which dungeons and raids appear, with Show all / Hide all.
- Fold dungeons by clicking their heading. Options for grey dungeons, raid quests and how far above your level to look.
- **Note:** quests you haven't started, and the full *Dungeons to show* list, appear once Questie's quest data has loaded and been read. That can take up to a minute after login or `/reload`. Until then you see your active dungeon quests, and the menu says it's still reading.
- **Battleground quests are marked as PvP** with their own blue icon and their own section, instead of counting as dungeons. Turn them off with `/dqm pvp` or in the options menu.
- **Only raids and dungeons that are live on WoW Forever are listed.** Quests Questie marks as not yet released on Forever are left out.
- The Deeprun Tram is no longer treated as a dungeon.
- Quests that start from an item show where the item comes from ("Item drops from ...", "found in ..." or "sold by ..."), and clicking them shows that spot on the map. Quest givers the map can't place now show their name instead of "?".
- The window is the same width as Turn-In Tracker.
- "Other dungeon quests" (quests that can't be placed in a dungeon) is always listed last.
- New in-game icon, the same as the logo.
- New commands: `/dqm pvp`, `/dqm window`, `/dqm show`, `/dqm hide`, `/dqm unpin`, `/dqm reset`.

## 1.0.0 - Initial release
- Icon in front of dungeon quests in the quest log, Questie's tracker, Questie's tooltips and map icons, and Questie's Journey.
- A faded icon for quests that lead to or follow a dungeon quest in the same chain (needs Questie).
- A separate red icon for raid quests and their chains.
- Hovering a marked quest in the quest log says which dungeon it is, or which dungeon quest it leads to or follows.
- `/dqm` to turn each part on or off.
