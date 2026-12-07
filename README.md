# Forever Run Tracker

A WoW: Forever addon that tracks dungeon entries against the instance limit and what bosses drop. It's built for farming an item, for example Blueprint: Expert Campfire.

Status: skeleton. The plan is in [DESIGN.md](DESIGN.md).

## Use

- `/runs` shows instance entries in the last hour.

## Develop

```sh
make test     # busted specs (spec/), against the stub client in spec/wow.lua
make lint     # luacheck, Lua 5.1 rules
make addon    # lint, then copy addon/* to the WoW AddOns folder; /reload in game
```

- **Tools.** luacheck and busted come from luarocks: `luarocks install luacheck 1.2.0-1` and `luarocks install busted 2.3.0-1`.
- **WoW folder.** `make addon` defaults to `/Applications/World of Warcraft/_forever_`. Set `WOW_DIR=/path/to/_forever_` (or `FRT_WOW_DIR`) for another install.
- **Saving.** WoW writes SavedVariables (`ForeverRunTrackerDB`) only on `/reload` or logout.
