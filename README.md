# Dungeon Quest Marker

![Dungeon Quest Marker](art/screenshots/1-dungeon-window.png)

**See at a glance which quests in your log are dungeon quests, or lead to one, and every dungeon quest you can still pick up.**

A World of Warcraft addon for WoW Forever (Classic-style client, interface 16001).

## Icons

| Icon | Meaning |
| --- | --- |
| ![](Media/Dungeon.png) gold | A dungeon quest |
| ![](Media/DungeonChain.png) silver | Part of a dungeon quest chain: it leads to, or follows, a dungeon quest |
| ![](Media/Raid.png) red | A raid quest (its chain gets a dark grey icon) |
| ![](Media/Pvp.png) blue | A battleground (PvP) quest: Alterac Valley, Warsong Gulch, Arathi Basin |

## Where the icons show

- **The quest log.** Hover a marked quest to see which dungeon it is for, or which dungeon quest it leads to or follows.
- **Questie** (optional): the tracker, tooltips and map icons, and the Journey.

Without Questie, only quests the game itself tags as Dungeon or Raid are marked, and chains aren't detected.

## Dungeon quest window

A small window, styled like Turn-In Tracker, that lists your dungeon quests by dungeon, in level order:

- **Active:** dungeon quests in your quest log, and quests in your log that lead to one. Finished ones come first, marked *Ready to turn in*.
- **Not started** (needs Questie): dungeon quests you can pick up, with the quest giver and zone. Quests that start from an item say where the item comes from, for example *Item drops from Hakkar - The Temple of Atal'Hakkar*. If a dungeon quest needs earlier quests first, the first one you can take is listed instead, with a silver icon.

| Action | What it does |
| --- | --- |
| Left-click a quest | Open the map at the quest giver (not started), the objective or dungeon entrance (active), or the turn-in (finished) |
| Shift-click a quest | Pin that spot on the map (uses TomTom if you have it) |
| Right-click a quest | Menu: show on map, pin, remove pin, focus |
| Click a dungeon heading | Fold or unfold that dungeon |
| **All / Active** button | Show or hide quests you haven't started |
| Right-click the title bar | Options: which dungeons to show, grey dungeons, raid quests, how many levels ahead to look, pin on click, lock |

> **Give it a moment after logging in.** The full list of quests you haven't started, and the full *Dungeons to show* list, appear once Questie has loaded its quest data and the addon has read it. That can take up to a minute after login or `/reload`. Until then the window shows your active dungeon quests, and the menu says it's still reading.

Dungeons whose quests are grey to you are hidden by default, and quests up to 3 levels above you are listed (in grey, with the level you need).

## How quests are picked

- **Dungeon quest:** tagged Dungeon (Questie's corrected tags, or the game's own), or listed under a dungeon in the quest log.
- **Chain quest:** Questie's quest data links each quest to the ones it needs and the ones that follow it. Up to 6 steps ahead and 12 steps back are checked for a dungeon quest.

Only content that's live on WoW Forever is listed: quests Questie marks as not yet released on Forever (for example raids from later phases) are left out, so a raid only appears once Forever has opened it. The Deeprun Tram isn't treated as a dungeon.

## Commands

- `/dqm` - help and current settings
- `/dqm log` - quest log icons on/off
- `/dqm questie` - Questie icons on/off
- `/dqm chain` - chain marking on/off
- `/dqm raid` - raid quest marking on/off
- `/dqm pvp` - battleground (PvP) quest marking on/off
- `/dqm status` - shows whether Questie data is in use
- `/dqm window` - show or hide the dungeon quest window (also `/dqm show`, `/dqm hide`)
- `/dqm unpin` - remove the map pin
- `/dqm reset` - move the window back to its starting place

## License

MIT, see [LICENSE](LICENSE).
