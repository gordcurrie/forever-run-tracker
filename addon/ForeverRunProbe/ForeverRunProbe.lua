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

local MAX_LOG = 500

-- Events logged by name. With RegisterAllEvents, any event whose name matches WATCH_PATTERNS is
-- logged too, to catch events we don't know about (a transfer-abort event, say).
local EVENTS = {
  "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "UI_ERROR_MESSAGE", "CHAT_MSG_SYSTEM",
  "LOOT_OPENED", "ENCOUNTER_START", "ENCOUNTER_END", "BOSS_KILL", "UPDATE_INSTANCE_INFO",
}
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

local function onEnteringWorld()
  record("PLAYER_ENTERING_WORLD", ("IsInInstance: %s | GetInstanceInfo: %s"):format(
    show("IsInInstance"), show("GetInstanceInfo")))
end

local function onLootOpened(...)
  local ok, count = pcall(_G.GetNumLootItems) -- false if the function is missing
  count = ok and tonumber(count) or 0
  record("LOOT_OPENED", ("args: %s | GetNumLootItems: %s | target: %s %s"):format(
    fmt(pack(...)), show("GetNumLootItems"), show("UnitName", "target"), show("UnitGUID", "target")))
  for i = 1, count do
    record("LOOT_SLOT", ("%d link: %s | info: %s | source: %s"):format(i,
      show("GetLootSlotLink", i), show("GetLootSlotInfo", i), show("GetLootSourceInfo", i)))
  end
end

local function watched(event)
  for _, e in ipairs(EVENTS) do
    if e == event then return true end
  end
  for _, p in ipairs(WATCH_PATTERNS) do
    if event:find(p) then return true end
  end
  return false
end

local frame = CreateFrame("Frame")
for _, e in ipairs(EVENTS) do
  pcall(frame.RegisterEvent, frame, e) -- an event this client lacks is skipped
end
if frame.RegisterAllEvents then pcall(frame.RegisterAllEvents, frame) end

frame:SetScript("OnEvent", function(_, event, ...)
  if not watched(event) then return end
  if event == "PLAYER_LOGIN" then
    onLogin()
  elseif event == "PLAYER_ENTERING_WORLD" then
    onEnteringWorld()
  elseif event == "LOOT_OPENED" then
    onLootOpened(...)
  else
    -- Chat events already show in chat, so save them without echoing.
    record(event, fmt(pack(...)), event:find("^CHAT_MSG_") ~= nil)
  end
end)

SLASH_FRPROBE1 = "/frprobe"
SlashCmdList.FRPROBE = function(msg)
  local d = db()
  if msg == "clear" then
    d.log = {}
    out("Log cleared.")
    return
  end
  out("Build: " .. tostring(d.build))
  for _, name in ipairs(API) do out(name .. ": " .. tostring(d.api and d.api[name])) end
  for k, v in pairs(d.strings or {}) do out(k .. ' = "' .. v .. '"') end
  out(("%d events logged. /reload to save them to ForeverRunProbeDB."):format(#d.log))
end
