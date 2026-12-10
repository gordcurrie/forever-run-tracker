# Forever Run Tracker: design

A small WoW: Forever addon for farming dungeons. It tracks:

1. Entries against the instance limit.
2. What each boss drops.
3. Progress toward one item you're farming.

The motivating case: farming Blueprint: Expert Campfire and running into the instance limit.

## Goals

- **Instance limit.** Show how many new instances you've entered in the last hour, and when the next slot frees up, e.g. `3 of 5 this hour (2 free)`, or at the limit `5 of 5 this hour, next slot in 12:40`.
- **Drops.** Record every item you receive (`CHAT_MSG_LOOT`), tagged with the dungeon and, for boss loot, the boss.
- **Farm target.** Pick one item (`/runs farm [item link]`) and show runs and drops for it, e.g. `Blueprint: Expert Campfire: 23 runs, 1 drop (4.3%)`.

Out of scope for v1: raid lockouts, sharing data between players, any automation.

## What we know about the Forever client

This comes from probing the client while building Forever Gear Check (github.com/gordcurrie/forever-gear-check, README "Probe results"):

- **Client and API.** The client is 1.60.1, Interface `16001` (build 71139 then; build 71309 by the probe below, same Interface). Forever runs a modern client API, not the Classic one. Most classic global functions are missing, and their `C_*` replacements work (`C_Item`, `C_TooltipInfo`, `C_Spell`, `C_Container`, `C_Timer`). Prefer the `C_*` call, and wrap calls in `pcall` when unsure a function exists.
- **Events.** Register them through `pcall`, so an event this client lacks is skipped instead of erroring.
- **Saving.** SavedVariables are written only on `/reload` or logout. A right-click on the minimap button to `/reload` (as Forever Gear Check does) is a nice touch.
- **Errors.** Error messages come through `UI_ERROR_MESSAGE` (`messageType, message`) and system chat through `CHAT_MSG_SYSTEM`.

### Probe results

From a temporary probe addon (added in #2, since removed; see its commit for the code), run on 2026-12-07 (build 71309) in Krol'dok Stronghold, AoE farming solo with auto-loot:

- **Instances.** Inside a dungeon, `GetInstanceInfo()` returns `name, "party", 0, "", 0, 0, false, instanceID, 0, nil, false`. The instanceID is the 8th value (3039 for Krol'dok Stronghold). difficultyID is 0 here but 1 in `ENCOUNTER_END`, so don't key or join anything on difficulty. Outside, `IsInInstance()` is `false, "none"` and the instanceID is 0. Creature GUIDs carry the same instanceID.
- **Resets.** "Krol'dok Stronghold has been reset." arrives in `CHAT_MSG_SYSTEM`. The client string is `INSTANCE_RESET_SUCCESS` (`"%s has been reset."`).
- **The limit.** 5 new instances an hour, as in Classic Era. The 6th entry, at 20:31, was refused with "You have entered too many instances recently." in `CHAT_MSG_SYSTEM` (not `UI_ERROR_MESSAGE`). The client string is `TRANSFER_ABORT_TOO_MANY_INSTANCES`. Entering the same instance again without a reset (20:10) didn't count toward the limit.
- **Boss kills.** `ENCOUNTER_START` and `ENCOUNTER_END` fire for dungeon bosses: `3450, "Slavecrusher Grox", 1, 5, 1` (encounterID, name, difficultyID, groupSize, success).
- **Boss loot.** `ENCOUNTER_LOOT_RECEIVED` fires with `encounterID, itemID, itemLink, quantity, playerName, className`.
- **Loot events.** With auto-loot, `LOOT_READY` fires but `LOOT_OPENED` doesn't. Every item received shows in `CHAT_MSG_LOOT` as "You receive loot: [item]" or "You receive loot: [item]x2".
- **Loot API.** The global loot functions exist: `GetNumLootItems`, `GetLootSlotLink`, `GetLootSlotInfo`, `GetLootSourceInfo`, `GetLootInfo`. `C_Loot` only has `GetLootRollDuration` and `IsLegacyLootModeEnabled`. `C_LootHistory` exists.
- **Zone changes.** `SECURE_TRANSFER_CANCEL` and `INSTANCE_LOCK_STOP` fire on every zone change, so they don't signal the limit.
- **Events.** A frame registered for an event both by name and through `RegisterAllEvents` receives it twice.

## Instance entries

### What counts

The limit counts new instances, not entries. Re-entering the same instance after a wipe doesn't count; a reset (`ResetInstances`, "X has been reset" in system chat) makes the next entry a new instance.

### v1 rule

Keep, per character (instances are per character), the set of dungeons entered since their last reset, by name, with when each was last seen and the index of its run. Then:

- **Entering.** On `PLAYER_ENTERING_WORLD`, when `IsInInstance()` returns `"party"` and the dungeon's name (the 1st value of `GetInstanceInfo()`) isn't in the set, record an entry `{ at, instance = name, instanceID }` and add the name to the set. A name already in the set is a re-entry and doesn't count, even after visiting other dungeons in between, unless it wasn't seen for an hour: the server has probably expired it without a reset message.
- **Resets.** When `CHAT_MSG_SYSTEM` shows "<Dungeon> has been reset.", remove that name from the set. Match it through `INSTANCE_RESET_SUCCESS`, turned into a pattern with its magic characters escaped and `%s` captured, not a hard-coded string.

The set is keyed by name because the reset message gives only the name. Being led into a fresh copy by someone else's reset, by joining a group, or after the server expires an empty instance, isn't caught by this. That's fine for v1; the limit message below flags it when it matters.

### The limit

Forever allows 5 new instances per hour per account (see "Probe results"). So:

- The limit is a constant, 5.
- Entries older than an hour drop off. At the limit, the next free slot is when the (n − 5 + 1)th oldest recent entry turns an hour old (the oldest, with exactly 5).
- When `CHAT_MSG_SYSTEM` shows `TRANSFER_ABORT_TOO_MANY_INSTANCES`, print the time to the next free slot. If fewer than 5 recent entries were recorded, some were missed (see "v1 rule"), so the computed time may be wrong: say so, and with no recent entry at all print "next slot unknown" instead of a time.
- Save account-wide (`SavedVariables`, not `SavedVariablesPerCharacter`), since the limit is per account.

## Drops

Record what you receive, not what the loot window shows. Farming is solo with auto-loot, so what you receive is what dropped, and this avoids reading loot slots and de-duplicating re-opened corpses.

- **Loot.** On `CHAT_MSG_LOOT`, take lines that start with the text of `LOOT_ITEM_SELF` before its `%s` ("You receive loot: "), compared as plain text, not a pattern. That leaves out `LOOT_ITEM_PUSHED_SELF` ("You receive item: ", quest rewards and crafting). Take the itemID from the link (`|Hitem:(%d+)`) and the count from an `x(%d+)` after the link, default 1. Forever's lines don't match the stock `"%sx%d."` format exactly (no trailing period was seen), so don't build a full pattern from the global strings.
- **Stored on the run.** Loot inside a dungeon is added to this visit's run: the entry made on entering, or, on a re-entry, the entry the character's open record points to. Nowhere else: with no run for this visit, loot isn't recorded. `loot = { [itemID] = count }`. AoE farming loots dozens of items a run, so per-run counts stay much smaller than one record per item, and the farm target becomes a lookup on each run. Loot outside dungeons isn't recorded.
- **Boss.** Map encounterID to name from `ENCOUNTER_START`/`ENCOUNTER_END`. Save the map, so names survive a `/reload`. `ENCOUNTER_LOOT_RECEIVED` gives the encounterID, itemID, quantity and player of boss loot: when the player is you (ignoring a "-Realm" suffix), add it to `bosses = { [boss name] = { [itemID] = count } }` on the run. Counted apart from `loot`, it doesn't matter whether it arrives before or after the `CHAT_MSG_LOOT` line, and the same item from trash isn't counted as boss loot. Other loot is trash loot and has no boss.
- **Gold.** A run's worth is its coin plus the vendor value of its loot. Coin is every increase in `GetMoney()` while inside the run (`PLAYER_MONEY`); decreases such as repairs don't subtract, sales while a merchant window is open don't add (the loot's vendor value already counts them), nothing counts between `PLAYER_LEAVING_WORLD` and the next entry, and a 0 balance isn't used as a baseline (the client may not have it yet at login). Vendor value is each item's sell price (`C_Item.GetItemInfo`, 11th value; the global `GetItemInfo` is missing on Forever) times its count (the higher of its loot-line and boss-loot counts), worked out when shown, so it needs no saving and fills in once the client has cached the item; until then the worth is shown with a "+".
- **Groups.** In a group, items others loot or win aren't counted. Fine for v1, which is for solo farming.

## Farm target

- `/runs farm <item link>` sets the target (itemID and link); `/runs farm` alone clears it. Saved account-wide. Runs made while farming are marked with the item's ID, so farming an item again picks its runs back up instead of starting from 0. A run counts for one target: the first one it was marked with stays. Runs saved before this were marked with the time their target was set instead, and don't count for any item.
- A run counts when it's made or continued (re-entered) while farming, in any dungeon, or is the run you're in when you set the target: it's marked with the target's id. Marking avoids comparing times, which goes wrong for runs continued across the moment the target was set, and when the clock moves. A drop is a counted run whose loot or boss loot includes the target.
- Show it in `/runs` and in the button's tooltip: `[Blueprint: Expert Campfire]: 23 runs, 1 drop (4.3%)`.
- When the target drops, print one line: `[item] dropped! [item]: 23 runs, 1 drop (4.3%).`, once per run.

## Saved data

Every run is kept; `entries` is never trimmed. The run table, the farm target's runs and drop rate, and top loot all read the full history, and `open` points at runs by their index in `entries`, so removing runs would also mean renumbering those. A run with its loot is about 300 bytes saved (19 runs came to 6.8 KB), so 10,000 runs is about 3 MB, which loads fine. Drawing the table walks every farm run, but at most twice a second and only while it's open. If the file ever gets too big, the way out is to keep a per-dungeon summary of old runs and drop their loot, not to delete runs.

## UI

- **Start small.** The `/runs` command plus a minimap button (campfire icon; left-click opens the run table, shift-click prints `/runs`, right-click reloads, drag to move) with a tooltip carrying the same lines. While shown, the tooltip redraws every second for the countdown (a local timer, no server calls). No hide toggle in v1.
- **Button.** The button pattern (angle saved in the DB, `GetCursorPosition` drag maths) is in Forever Gear Check's `addon/ForeverGearCheck/ForeverGearCheck.lua` (`createMinimapButton`).
- **Run table.** A movable window (`BasicFrameTemplateWithInset`; X or Escape closes it) opened by left-clicking the button or `/runs table`. It lists the farm target's runs, or the last 10 runs when not farming: #, time, dungeon, items, boss loot, gold, and whether the run dropped the target. A run's duration is its time inside, added up over its visits (`inside`, added to on PLAYER_LEAVING_WORLD, which also fires on /reload and logout), plus the current visit while inside. Time outside, between runs or between re-entries, doesn't count. The totals row adds them up, and a "Gold per hour" line goes over the runs that have one, once they add up to a minute (runs saved before `inside` existed show a blank and are left out). After a crash nothing since the last save is kept anyway, so there's no need to save the time more often. Only the latest 15 rows are shown, but the totals row and the "Top loot" line (the five items looted most) cover every listed run. Each cell is its own single-line font string (made as rows are needed, then reused), so a cell too long for its column is cut short with "..." instead of wrapping and pushing the rows below out of line. A multi-line string per column doesn't work: with word wrap off, the client shows only its first line. It redraws when it opens and, while open, on new runs, loot, money, and item info loading (`GET_ITEM_INFO_RECEIVED`, only for items it shows that weren't loaded), once per half second at most, so an AoE loot burst costs one redraw.

## Blizzard's UI Add-On Policy

This only reads game state and records it. No automation:

- no auto-reset
- no auto-loot beyond the client's own option
- no messages sent for the player

Nothing runs on a timer that asks the server for data.

## Testing

- **Tools.** busted specs against `spec/wow.lua`, a stub client that runs the addon in a sandbox and lets tests fire events and read chat output. Extend the stub as the addon uses more API (`GetInstanceInfo` and `IsInInstance` are there already).
- **Lint.** luacheck with Lua 5.1 rules (`.luacheckrc`). Add each new WoW global to `read_globals`.
- **Commands.** `make test lint` locally. CI runs both on pull requests (`.github/workflows/lua.yml`).
- **In game.** `make addon` installs to `/Applications/World of Warcraft/_forever_/Interface/AddOns` (set `WOW_DIR` for another install); then `/reload`.

## Open questions

The in-game questions are answered in "Probe results". One is left:

1. **Daily cap.** Classic Era also caps instances at 30 a day. Unverified on Forever; if it exists, the limit message shows up with fewer than 5 recent entries.
