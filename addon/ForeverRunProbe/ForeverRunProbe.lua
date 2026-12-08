-- Forever Run Probe: a temporary addon that answers the open questions in DESIGN.md before the real
-- tracking is written. It prints what it sees to chat and saves it to ForeverRunProbeDB.
--
-- 1. The instance limit and its error text: logs UI_ERROR_MESSAGE and CHAT_MSG_SYSTEM, and the
--    client's own strings mentioning "too many instances" or "has been reset".
-- 2. The loot API: which loot functions exist, and what each loot slot returns.
-- 3. Boss kills: logs ENCOUNTER_START/END and BOSS_KILL.
-- 4. GetInstanceInfo(): every return value, on each PLAYER_ENTERING_WORLD.
--
-- /frprobe        show the API summary and how many events are logged
-- /frprobe clear  clear the event log
--
-- Remove this addon once the answers are in DESIGN.md.

-- AoE farming loots ~10 corpses a minute at ~3 entries each; 5000 keeps a long session.
local MAX_LOG = 5000

-- Events logged every time they fire. With RegisterAllEvents, an event whose name matches
-- WATCH_PATTERNS is logged too, once a session and without echoing, to catch events we don't know
-- about (a transfer-abort event, say) without flooding the log with LOOT_SLOT_CLEARED and the like.
local EVENTS = {
  "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "UI_ERROR_MESSAGE", "CHAT_MSG_SYSTEM",
  "LOOT_READY", "LOOT_OPENED", "ENCOUNTER_START", "ENCOUNTER_END", "BOSS_KILL",
}
local NAMED = {}
for _, e in ipairs(EVENTS) do NAMED[e] = true end
local WATCH_PATTERNS = { "INSTANCE", "TRANSFER", "ENCOUNTER", "BOSS", "LOOT" }

-- API whose presence answers question 2 (and helps with question 1).
local API = {
  "GetNumLootItems", "GetLootSlotLink", "GetLootSlotInfo", "GetLootSourceInfo", "GetLootInfo",
  "C_Loot", "C_LootHistory", "GetInstanceInfo", "IsInInstance", "ResetInstances",
  "GetNumSavedInstances", "GetSavedInstanceInfo", "RequestRaidInfo",
}

-- Client strings that are likely the limit or reset messages.
local STRING_PATTERNS = { "[Tt]oo many instances", "has been reset" }

local function out(msg) DEFAULT_CHAT_FRAME:AddMessage("|cffffcc00[Probe]|r " .. msg) end

local function db()
  ForeverRunProbeDB = ForeverRunProbeDB or {}
  local d = ForeverRunProbeDB
  d.log = d.log or {} -- { at, event, args }, oldest first
  return d
end

local function pack(...) return { n = select("#", ...), ... } end

-- "1=a 2=b ..." keeping position, so nil returns stay visible.
local function fmt(t)
  local parts = {}
  for i = 1, t.n do parts[#parts + 1] = i .. "=" .. tostring(t[i]) end
  return table.concat(parts, " ")
end

-- Calls a global function if it exists and formats what it returns, or says why it couldn't.
local function show(name, ...)
  local f = _G[name]
  if type(f) ~= "function" then return "missing" end
  local r = pack(pcall(f, ...))
  if not r[1] then return "error: " .. tostring(r[2]) end
  return fmt(pack(select(2, unpack(r, 1, r.n))))
end

local function record(event, text, quiet)
  local log = db().log
  log[#log + 1] = { at = time(), event = event, args = text }
  while #log > MAX_LOG do table.remove(log, 1) end
  if not quiet then out(event .. ": " .. text) end
end

-- What each API name is: a function, a table (with its function names), or missing.
local function apiSummary()
  local s = {}
  for _, name in ipairs(API) do
    local v = _G[name]
    if type(v) == "table" then
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = tostring(k) end
      table.sort(keys)
      s[name] = "table: " .. table.concat(keys, ", ")
    else
      s[name] = v == nil and "missing" or type(v)
    end
  end
  return s
end

local function clientStrings()
  local found = {}
  for k, v in pairs(_G) do
    if type(k) == "string" and type(v) == "string" then
      for _, p in ipairs(STRING_PATTERNS) do
        if v:find(p) then found[k] = v end
      end
    end
  end
  return found
end

local function onLogin()
  local d = db()
  d.build = show("GetBuildInfo")
  d.api = apiSummary()
  d.strings = clientStrings()
  local n = 0
  for _ in pairs(d.strings) do n = n + 1 end
  out(("Logging. %d client strings mention the limit or a reset; /frprobe for the API summary."):format(n))
end

-- The event's own args (isInitialLogin, isReloadingUi) tell a zone-in from a login or /reload.
local function onEnteringWorld(...)
  record("PLAYER_ENTERING_WORLD", ("args: %s | IsInInstance: %s | GetInstanceInfo: %s"):format(
    fmt(pack(...)), show("IsInInstance"), show("GetInstanceInfo")))
end

-- With auto-loot, LOOT_READY fires but LOOT_OPENED may not (the first run saw none), so slots are
-- read on both. Loot is saved without echoing: AoE farming loots too often to print it all.
local function onLoot(event, ...)
  local ok, count = pcall(_G.GetNumLootItems) -- false if the function is missing
  count = ok and tonumber(count) or 0
  -- The target and mouseover may not be the corpse being looted; GetLootSourceInfo is the real source.
  record(event, ("args: %s | GetNumLootItems: %s | target: %s %s | mouseover: %s %s"):format(
    fmt(pack(...)), show("GetNumLootItems"), show("UnitName", "target"), show("UnitGUID", "target"),
    show("UnitName", "mouseover"), show("UnitGUID", "mouseover")), true)
  for i = 1, count do
    record("LOOT_SLOT", ("%d link: %s | info: %s | source: %s"):format(i,
      show("GetLootSlotLink", i), show("GetLootSlotInfo", i), show("GetLootSourceInfo", i)), true)
  end
end

local function matchesPattern(event)
  for _, p in ipairs(WATCH_PATTERNS) do
    if event:find(p) then return true end
  end
  return false
end

local seen = {} -- events and UI errors already logged this session, for the once-only ones

-- On Forever, an event registered both ways is delivered twice, so register by name only when
-- RegisterAllEvents isn't available.
local frame = CreateFrame("Frame")
if not (frame.RegisterAllEvents and pcall(frame.RegisterAllEvents, frame)) then
  for _, e in ipairs(EVENTS) do
    pcall(frame.RegisterEvent, frame, e) -- an event this client lacks is skipped
  end
end

frame:SetScript("OnEvent", function(_, event, ...)
  if event == "PLAYER_LOGIN" then
    onLogin()
  elseif event == "PLAYER_ENTERING_WORLD" then
    onEnteringWorld(...)
  elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
    onLoot(event, ...)
  elseif event == "UI_ERROR_MESSAGE" then
    -- Combat errors ("Out of range") repeat constantly: save each distinct one once a session,
    -- quietly. Any error mentioning instances is always saved and echoed.
    local msg = tostring(select(2, ...))
    local aboutInstances = msg:lower():find("instance") ~= nil
    if aboutInstances or not seen[msg] then
      seen[msg] = true
      record(event, fmt(pack(...)), not aboutInstances)
    end
  elseif NAMED[event] then
    -- Chat events already show in chat, so save them without echoing.
    record(event, fmt(pack(...)), event:find("^CHAT_MSG_") ~= nil)
  elseif matchesPattern(event) and not seen[event] then
    seen[event] = true
    record(event, fmt(pack(...)), true)
  end
end)

SLASH_FRPROBE1 = "/frprobe"
SlashCmdList.FRPROBE = function(msg)
  local d = db()
  if msg:lower():match("^%s*(.-)%s*$") == "clear" then
    d.log = {}
    out("Log cleared.")
    return
  end
  out("Build: " .. tostring(d.build))
  for _, name in ipairs(API) do out(name .. ": " .. tostring(d.api and d.api[name])) end
  for k, v in pairs(d.strings or {}) do out(k .. ' = "' .. v .. '"') end
  out(("%d events logged. /reload to save them to ForeverRunProbeDB."):format(#d.log))
end
