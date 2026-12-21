# What's Here

A small list window for **WoW: Forever** that answers "what can I do around here?":

- **Turn in**: every quest in your log that is ready to hand in, in any zone, with the NPC (or object) and zone. Quests you can turn in in the zone you are standing in are listed first and flagged with a pulsing **?** in the title bar, even when the window is folded.
- **Quest goals**: for quests still in progress, the nearest place in your zone to do them (the mob to kill, the object to use, the creature that drops the item, the spot to explore), with your progress.
- **Rewards**: turn-in rows show the reward items as icons and the money; the tooltip lists every reward with money and XP.
- **Saved**: right-click any quest row to save it. Saved quests stay at the top in every zone and point to their nearest goal, or to the turn-in NPC once the quest is done. They are saved per character and drop off when you turn the quest in or abandon it.
- **Trainers**: profession trainers in your current zone, but only for professions you have and only when they can teach you something right now (a new rank or recipes).
- **Recipes**: vendors in your current zone that sell a recipe you don't know yet and have the skill for.
- **Vendor search**: type part of an item name in the search box ("razor arrow", "flux", "vial") to see where to buy it: the nearest vendor for your faction, measured across zone borders, with the other vendors in the tooltip.
- **All vendors here**: click a search result to get a waypoint to the nearest vendor and see every vendor in your zone that sells it. Vendors you have opened are checked against what they really sell, so wrong database entries disappear after your first visit.
- **Nearest service**: search "stable", "inn", "flight", "repair", "bank" or "auction" for the nearest stable master, innkeeper, flight master, repair vendor, banker or auctioneer for your faction.
- **Shopping**: right-click a search result to keep it in a Shopping section in every zone, with the nearest vendor and how many you have. Searching **arrows**, **bullets**, **drink** or **food** also offers "best for your level", which picks the best one you can use right now and moves up as you level.

Click a row to set a waypoint to that NPC (the built-in map pin, or TomTom as a fallback). Hover for details.

## Install

1. Unzip so that the `WhatsHere` folder ends up in
   `World of Warcraft/_forever_/Interface/AddOns/`.
2. Make sure **QuestieDB** is installed and enabled (required).
3. Restart the game completely. A brand-new addon folder is not picked up by `/reload`.

The window opens by itself the first time.

## Dependencies

| Addon | Needed? | What it adds |
|---|---|---|
| QuestieDB | **Required** | All NPC, quest, item and zone data. |
| NaowhForever + NaowhForever_Professions | Recommended | Knows what each trainer teaches and the skill each recipe needs. Without it, trainers are shown unfiltered ("No training data") and recipes are judged only by whether the item is usable. |
| EllesmereUI + EllesmereUIBlizzardSkin | Optional | Window painted in your EUI theme. Without it, a plain dark window. |
| TomTom | Optional | Waypoint fallback where the built-in map pin can't be placed. |

## Using it

- `/wh` (or `/whatshere`) toggles the window. A key binding is under Key Bindings → AddOns → What's Here, and there is a minimap/broker button if you use a broker display or LibDBIcon.
- Drag the title bar to move the window. Click the title bar or the arrow to fold it down to just the title bar. Drag the corner grip to resize it.
- **Settings** (gear button, right-click the title bar, or `/wh config`): which way the list opens (**down**, **up** with the title bar at the bottom, **right** or **left**), background transparency, which sections to show, and a reset for the window position. Sideways, the folded window is a slim standing tab with the turn-in count, and the list slides out beside it. `/wh open down|up|left|right` also sets the direction.
- The eye button changes transparency quickly: click to step through the levels, or scroll on it for fine control.
- Click a section header to collapse it.
- Right-click a quest row to save it or remove it from Saved.
- When you are within about 60 yards of an NPC in the list, clicking its row also targets it and puts a star raid marker on it (out of combat only). Switch it off in the settings under "Click".
- Type in the search box (or `/wh find <name>`) to search vendor items; Esc or the × clears it and brings the normal list back. Right-click a result to add it to or remove it from Shopping. The search box and the Shopping section can be switched off in the settings.
- Position, size, transparency, and the open or folded state are remembered.
- `/wh reset` puts the window back to its default place and size. `/wh status` shows whether the database index is ready and how many trainers and recipe vendors it found. `/wh perf` shows how much time the addon has used since the last `/wh perf`.

## Known limitations (test release)

- **English (enUS) client only for trainers.** Trainers are recognised by their English titles ("Alchemy Trainer", "Leathercrafter", …).
- Which recipes you already know is read from the game. Until you have opened the profession window once after logging in, a trainer may still be listed even though you know everything they teach.
- Quest progress is matched to goals by name. If the game's objective text doesn't mention the mob or item, that goal stays listed until the whole quest is complete.
- QuestieDB's vendor lists have some mistakes. A vendor wrongly listed for an item is only dropped after you have opened that vendor once (any character, the stock is saved account-wide).
- Vendor search uses the English item names from QuestieDB, and it doesn't know about limited stock (items a vendor only has a few of, restocked over time).
- The star marker finds the NPC by its English name: if two NPCs with the same name stand close by, the nearest one gets it. Your current target is replaced when you click a nearby NPC.
- The data is only as good as QuestieDB and NaowhForever_Professions. If an NPC is missing or misplaced, please report the NPC name and zone.

## Feedback

Please report anything odd: which zone you were in, your level and professions, and what you expected to see. `/wh status` output helps.
