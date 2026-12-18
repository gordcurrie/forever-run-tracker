# Forever Run Tracker

A WoW: Forever addon for farming a rare drop. Pick the item you're after and it counts your runs and drops, gives your drop rate, and shows what each run earned and how long it took, so you can tell whether the farm is worth it. It also keeps count of the 5 new instances per hour Forever allows.

Status: 1.0. The design and what's known about the Forever client are in [DESIGN.md](DESIGN.md).

## Install

1. Download `ForeverRunTracker-<version>.zip` from the [latest release](../../releases/latest).
2. Unzip it into your WoW: Forever `Interface/AddOns` folder, so you have `Interface/AddOns/ForeverRunTracker/ForeverRunTracker.toc`. On a Mac that's usually `/Applications/World of Warcraft/_forever_/Interface/AddOns`.
3. Start the game, or `/reload` if it's running.

The data is saved per account in `WTF/Account/<account>/SavedVariables/ForeverRunTracker.lua`, and only written on `/reload` or logout.

## Farm an item

- `/runs farm [item link]` (shift-click the item into chat) sets the item you're farming. The run you're in and every run after count toward it (a run stays with the first item it was counted for), and a drop prints a line in chat. `/runs farm` stops; farming the same item again later carries on the count.
- `/runs` shows the runs and drops so far: `[Blueprint: Expert Campfire]: 23 runs, 1 drop (4.3%)`.
- The run table (left-click the minimap button, or `/runs table`) lists the farm's runs (the latest 15; the totals cover all of them): time, dungeon, duration (time inside), items, boss loot, gold and whether the run dropped the item. Below are the totals, gold per hour (over time inside, so resets and run-backs aren't counted) and the most looted items. Escape closes it.

## Every run

- Items you loot in a dungeon are counted on that run, with boss loot tagged by boss. `/runs` shows the last run and what it earned (coin looted inside plus the vendor value of the loot): `Last run: Krol'dok Stronghold, 8:12, 34 items, 1 from bosses, worth 3g 12s 40c.`
- When you're not farming anything, the run table lists the last 10 runs.

## Instance limit

- `/runs` also shows new instances entered in the last hour against Forever's limit of 5, and, at the limit, when the next slot frees up: `3 of 5 this hour (2 free)`, `5 of 5 this hour, next slot in 12:40`.
- Entering a dungeon you haven't been in since its last reset prints the new count. Going back in without a reset doesn't count (tracked per character).
- When the game refuses an entry ("You have entered too many instances recently."), it prints when the next slot frees up.

## Minimap button

The campfire button shows the `/runs` lines in its tooltip. Left-click opens the run table, shift-click prints the lines to chat, right-click does `/reload` (which saves the data), drag moves it.

## Develop

```sh
make test     # busted specs (spec/), against the stub client in spec/wow.lua
make lint     # luacheck, Lua 5.1 rules
make addon    # lint, then copy addon/* to the WoW AddOns folder; /reload in game
make zip      # on a clean main: lint and test, then build/ForeverRunTracker-<version>.zip from the last commit
```

To release: bump `## Version` in the .toc and merge that, then on main run `make zip`, tag `v<version>`, and publish a GitHub release with the zip attached.

- **Tools.** luacheck and busted come from luarocks: `luarocks install luacheck 1.2.0-1` and `luarocks install busted 2.3.0-1`.
- **WoW folder.** `make addon` defaults to `/Applications/World of Warcraft/_forever_`. Set `WOW_DIR=/path/to/_forever_` (or `FRT_WOW_DIR`) for another install.
- **Saving.** WoW writes SavedVariables (`ForeverRunTrackerDB`) only on `/reload` or logout.

## License

MIT; see [LICENSE](LICENSE).
