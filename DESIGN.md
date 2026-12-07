# Forever Run Tracker: design

A small WoW: Forever addon for farming dungeons. It tracks:

1. Entries against the instance limit.
2. What each boss drops.
3. Progress toward one item you're farming.

The motivating case: farming Blueprint: Expert Campfire and running into the instance limit.

## Goals

- **Instance limit.** Show how many new instances you've entered in the last hour, and when the next slot frees up, e.g. `4 of 5 this hour, next slot in 12:40`.
- **Drops.** Record every item in each loot window, tagged with the dungeon and the boss.
- **Farm target.** Pick one item (`/runs farm [item link]`) and show runs and drops for it, e.g. `Blueprint: Expert Campfire: 23 runs, 1 drop (4.3%)`.

Out of scope for v1: raid lockouts, sharing data between players, any automation.

## What we know about the Forever client

This comes from probing the client while building Forever Gear Check (github.com/gordcurrie/forever-gear-check, README "Probe results"):

- **Client and API.** The client is 1.60.1 (build 71139), Interface `16001`. Forever runs a modern client API, not the Classic one. Most classic global functions are missing, and their `C_*` replacements work (`C_Item`, `C_TooltipInfo`, `C_Spell`, `C_Container`, `C_Timer`). Prefer the `C_*` call, and wrap calls in `pcall` when unsure a function exists.
- **Events.** Register them through `pcall`, so an event this client lacks is skipped instead of erroring.
- **Saving.** SavedVariables are written only on `/reload` or logout. A right-click on the minimap button to `/reload` (as Forever Gear Check does) is a nice touch.
- **Errors.** Error messages come through `UI_ERROR_MESSAGE` (`messageType, message`) and system chat through `CHAT_MSG_SYSTEM`.

## Instance entries

### What counts

The limit counts new instances, not entries. Re-entering the same instance after a wipe doesn't count; a reset (`ResetInstances`, "X has been reset" in system chat) makes the next entry a new instance.

### v1 rule

Record an entry on `PLAYER_ENTERING_WORLD` when `IsInInstance()` returns `"party"` and the zone is either:

- **a different dungeon** from your last entry (by `GetInstanceInfo()` instanceID), or
- **the same dungeon after it was reset**, which `CHAT_MSG_SYSTEM` reports as "<Dungeon> has been reset."

Being led into a fresh copy by someone else's reset, or by joining a group, isn't caught by this. That's fine for v1; the error message below corrects the count when it matters.

### The limit

Classic Era allows 5 new instances per hour per account; **Forever's number is unconfirmed**. So:

- Make the limit a setting (default 5).
- Watch `UI_ERROR_MESSAGE` and `CHAT_MSG_SYSTEM` for the "too many instances" text.
  - When it fires, record that the limit was hit at that count. That tells us Forever's real number.
  - Capture the exact text the first time; it isn't known yet.
- Entries older than an hour drop off. The next free slot is at the oldest recent entry plus 60 minutes.
- Save account-wide (`SavedVariables`, not `SavedVariablesPerCharacter`), since the limit is per account.

## Drops

- **Loot.** On `LOOT_OPENED`, read every slot. `GetNumLootItems()` and `GetLootSlotLink(i)` work if this client has them; `C_Loot` if it doesn't, so probe first. Record `{ at, instance, boss, items = { itemID, ... } }`.
- **Boss.** Tag the loot with the boss from `ENCOUNTER_END` (`encounterID, encounterName, difficultyID, groupSize, success`) when it fired within the last minute or so, otherwise from the loot source (`GetLootSourceInfo`, if present) or the target name.
- **Counting each kill once.** The same corpse can be opened twice. Key kills by encounter and instance entry.

## Farm target

- `/runs farm <item link>` sets the target; `/runs farm` alone clears it.
- A run is an instance entry (above). A drop is the target appearing in any recorded loot during that run.
- Show it in `/runs` and in the button's tooltip.

## UI

- **Start small.** The `/runs` command plus a minimap button (left-click prints `/runs`, right-click reloads, drag to move) with a tooltip carrying the same lines.
- **Button.** The button pattern (angle saved in the DB, `GetCursorPosition` drag maths) is in Forever Gear Check's `addon/ForeverGearCheck/ForeverGearCheck.lua` (`createMinimapButton`).
- **Later.** A movable frame, if the tooltip isn't enough.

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

## Open questions to settle in game

1. **The limit.** Forever's limit and its exact error text. Hit it once with the addon logging `UI_ERROR_MESSAGE` and `CHAT_MSG_SYSTEM`.
2. **Loot API.** Which loot functions exist: `GetLootSlotLink` vs `C_Loot`, and `GetLootSourceInfo`.
3. **Boss kills.** Whether `ENCOUNTER_END` fires for dungeon bosses on Forever.
4. **Instance IDs.** `GetInstanceInfo()` return values on this client (which position the instanceID is in).

A small probe, printing these to chat, is the quickest way to answer them before writing the real tracking.
