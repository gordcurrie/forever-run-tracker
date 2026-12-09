-- luacheck config for the WoW addon. WoW runs Lua 5.1.
std = "lua51"
max_line_length = false

-- Globals the addon defines: SavedVariables and slash command registration.
globals = {
  "ForeverRunTrackerDB",
  "ForeverRunTracker", -- helpers exposed for tests
  "SLASH_FRT1",
  "SlashCmdList",
  "UISpecialFrames", -- the addon adds its window, so Escape closes it
}

-- WoW API the addon reads. Add new ones here when luacheck flags them; a flagged name that isn't a
-- real API is usually a typo.
read_globals = {
  "CreateFrame", "DEFAULT_CHAT_FRAME", "C_Timer", "time", "date",
  "GetBuildInfo", "IsInInstance", "GetInstanceInfo",
  "INSTANCE_RESET_SUCCESS", "TRANSFER_ABORT_TOO_MANY_INSTANCES", "UnitGUID",
  "LOOT_ITEM_SELF", "UnitName", "GetMoney", "C_Item",
  "Minimap", "GameTooltip", "GetCursorPosition", "ReloadUI", "IsMouseButtonDown", "IsShiftKeyDown",
  "UIParent",
}

-- Tests: busted globals; the WoW stub sandbox uses both Lua 5.1 and 5.4 APIs.
files["spec"] = { std = "max+busted" }
