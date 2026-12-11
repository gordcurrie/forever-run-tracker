# Forever Run Tracker

[![Lua](https://github.com/gordcurrie/forever-run-tracker/actions/workflows/lua.yml/badge.svg)](https://github.com/gordcurrie/forever-run-tracker/actions/workflows/lua.yml)

A WoW: Forever addon that tracks dungeon entries against the instance limit and what bosses drop. It's built for farming an item, for example Blueprint: Expert Campfire.

Status: 1.0. It tracks instance entries, drops, gold and time per run, and a farm target, in `/runs`, the minimap button and a run table. The design and what's known about the Forever client are in [DESIGN.md](DESIGN.md).

## Install

1. Download `ForeverRunTracker-<version>.zip` from the [latest release](../../releases/latest).
2. Unzip it into your WoW: Forever `Interface/AddOns` folder, so you have `Interface/AddOns/ForeverRunTracker/ForeverRunTracker.toc`. On a Mac that's usually `/Applications/World of Warcraft/_forever_/Interface/AddOns`.
3. Start the game, or `/reload` if it's running.

The data is saved per account in `WTF/Account/<account>/SavedVariables/ForeverRunTracker.lua`, and only written on `/reload` or logout.

## Use

- `/runs` shows new instances entered in the last hour against Forever's limit of 5, and, at the limit, when the next slot frees up: `3 of 5 this hour (2 free)`, `5 of 5 this hour, next slot in 12:40`.
- Entering a dungeon you haven't been in since its last reset prints the new count. Going back in without a reset doesn't count (tracked per character).
- Items you loot in a dungeon are counted on that run, with boss loot tagged by boss. `/runs` also shows the last run and what it earned (coin looted inside plus the vendor value of the loot): `Last run: Krol'dok Stronghold, 8:12, 34 items, 1 from bosses, worth 3g 12s 40c.`
- `/runs farm [item link]` (shift-click the item) farms that item: `/runs` shows runs and drops while farming it (stopping and farming it again later carries on the count), `[Blueprint: Expert Campfire]: 23 runs, 1 drop (4.3%)`, and a drop prints a line in chat. `/runs farm` stops.
- The minimap button (campfire) shows the same lines in its tooltip. Left-click opens the run table, shift-click prints the lines to chat, right-click does `/reload` (which saves the data), drag moves it.
- The run table (left-click the button, or `/runs table`) lists the farm target's runs, or the last 10 runs when not farming: time, dungeon, duration (time inside), items, boss loot, gold and whether the run dropped the target, with totals, gold per hour (over time inside, so resets and run-backs aren't counted) and the most looted items. Escape closes it.
- When the game refuses an entry ("You have entered too many instances recently."), it prints when the next slot frees up.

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
