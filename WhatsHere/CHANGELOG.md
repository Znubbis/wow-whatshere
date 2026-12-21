# What's Here

## Unreleased
- **Quest rewards on turn-in rows**: quests ready to turn in show their reward items as small icons (greyed if you can't use them, "1 of 3" when you pick one) and the money. Hover for the full list with names in their quality colour, what you choose between and what you always get, money and XP. Can be switched off in the settings ("Quest rewards").
- **Reward totals**: the "Turn in here" and "Turn in elsewhere" headers add up the money and XP of all the quests in them.

## 0.4.0
- **More recipe vendors**: the Recipes section also uses NaowhForever_Professions' list of where recipes are sold, which knows new Forever recipes QuestieDB has no vendor for (35 recipes, for example Qia's Recipe: Savory Stag Sliders in Winterspring). Recipes you have seen at a vendor are added too.
- **Star on the NPC you click**: when you are within about 60 yards of an NPC in the list (trainer, vendor, service, turn-in NPC), clicking its row also targets it and puts a star raid marker on it, so you can spot it in a crowd. Works out of combat only, because WoW only lets this happen from your own click. It can be switched off in the settings ("Target and star a nearby NPC").

## 0.3.0
- **Vendor search**: type in the search box at the top of the list (or `/wh find <name>`) to see which vendors sell an item, nearest first, across zone borders, your faction only. Click a result for a waypoint to the nearest vendor; hover to see the other vendors.
- **Every vendor in the zone**: click an item (or a service like "stable") to set a waypoint to the nearest one and fold out all the others in your zone, nearest first ("+3 more here"). Click again to fold it away.
- **Learns real vendor stock**: when you open a vendor, What's Here remembers what it actually sells. A vendor that QuestieDB lists wrongly (for example Daniel Bartlett in Undercity for Crystal Vial) disappears from the results once you have opened it, and vendors selling something QuestieDB doesn't know about are added. Vendors you have checked are marked "seen selling it".
- **Shopping list**: right-click a search result to add it to Shopping. It stays at the top in every zone and shows the nearest vendor and how many you have.
- **Nearest stable master, innkeeper, flight master, repair, banker or auctioneer**: type "stable", "inn", "flight", "repair", "bank" or "auction" in the search box. Right-click to keep it in Shopping.
- **Best for your level**: searching "arrows", "bullets", "drink" or "food" also offers a category that always picks the best one you can use at your level (Sharp Arrow → Razor Arrow → Jagged Arrow …) from the nearest vendor. Add it to Shopping and it moves up as you level.
- **Settings window** (gear button, right-click the title bar, or `/wh config`): which way the list opens, background transparency, which sections to show, and reset window position.
- **Choose which way the list opens**: down, up, to the right or to the left. Sideways, the folded window becomes a slim standing tab and the list slides out beside it. Folding and resizing keep the title bar where it is.
- **Recipe prices** in the list: per recipe and a total per vendor. The price is exact once you have opened that vendor (it is remembered, including reputation discounts) or when NaowhForever lists it; otherwise it is estimated from the item's sell price and marked with ~.

## 0.2.1
- First release on CurseForge. Same features as 0.2.0.

## 0.2.0
- **Quest goals in your zone**: for quests still in progress, the nearest place to do them (the mob to kill, the object to use, the creature that drops the item, the spot to explore), with your progress.
- **Saved quests** (per character): right-click a quest row to keep it at the top in every zone. It drops off when you turn the quest in or abandon it.
- Hover tooltips open beside the window instead of on top of it.
- `/wh perf` shows how much time the addon uses.
- NPC world positions are looked up once instead of on every refresh.

## 0.1.0
- First test release: quests ready to turn in (all zones), plus trainers and recipe vendors worth visiting in your zone, with click-to-waypoint.
