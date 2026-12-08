-- Forever Run Tracker: dungeon entries against the instance limit, and what bosses drop.
-- See DESIGN.md at the repo root for the plan and what the Forever client does.
--
-- /runs   show instance entries in the last hour and when the next slot frees up

local DB_VERSION = 1
local LIMIT = 5 -- new instances per hour per account, confirmed on Forever
local HOUR = 3600

local function out(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff[Runs]|r " .. msg) end

-- SavedVariables is account-wide: the instance limit is per account.
local function db()
  ForeverRunTrackerDB = ForeverRunTrackerDB or {}
  local d = ForeverRunTrackerDB
  d.version = DB_VERSION
  d.entries = d.entries or {} -- { at = time(), instance = name, instanceID = id }, oldest first
  d.open = d.open or {} -- [name] = true for dungeons entered since their last reset
  return d
end

-- Turns a client format string like "%s has been reset." into an anchored pattern that captures
-- each %s, escaping the rest so '.' and friends match literally.
local function patternFrom(fmt)
  local p = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", "(.+)")
  return "^" .. p .. "$"
end

local RESET_PATTERN = patternFrom(INSTANCE_RESET_SUCCESS or "%s has been reset.")
local LIMIT_TEXT = TRANSFER_ABORT_TOO_MANY_INSTANCES or "You have entered too many instances recently."

-- Entries in the last hour, and the time of the oldest of them (nil if none).
local function recent(now)
  local n, oldest = 0, nil
  for _, e in ipairs(db().entries) do
    if now - e.at < HOUR then
      n = n + 1
      oldest = oldest or e.at
    end
  end
  return n, oldest
end

local function clock(seconds)
  return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

-- "4 of 5 this hour, next slot in 12:40"
local function status(now)
  local n, oldest = recent(now)
  local s = ("%d of %d this hour"):format(n, LIMIT)
  if oldest then s = s .. ", next slot in " .. clock(oldest + HOUR - now) end
  return s
end

local function onEnteringWorld()
  local _, kind = IsInInstance()
  if kind ~= "party" then return end
  local name, _, _, _, _, _, _, instanceID = GetInstanceInfo()
  local d = db()
  if not name or d.open[name] then return end -- a re-entry doesn't count
  d.open[name] = true
  local now = time()
  d.entries[#d.entries + 1] = { at = now, instance = name, instanceID = instanceID }
  out(("New instance: %s. %s."):format(name, status(now)))
end

local function onSystemMessage(msg)
  local reset = msg:match(RESET_PATTERN)
  if reset then
    db().open[reset] = nil
  elseif msg == LIMIT_TEXT then
    local now = time()
    local n, oldest = recent(now)
    if not oldest then
      out("Instance limit reached; next slot unknown (no entries recorded in the last hour).")
    elseif n < LIMIT then
      out(("Instance limit reached; next slot in %s, but only %d of %d entries were recorded, so it may be off.")
        :format(clock(oldest + HOUR - now), n, LIMIT))
    else
      out(("Instance limit reached; next slot in %s."):format(clock(oldest + HOUR - now)))
    end
  end
end

SLASH_FRT1 = "/runs"
SlashCmdList.FRT = function()
  out(status(time()) .. ".")
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "CHAT_MSG_SYSTEM" }) do
  pcall(events.RegisterEvent, events, e) -- an event this client lacks is skipped
end
events:SetScript("OnEvent", function(_, event, ...)
  if event == "PLAYER_LOGIN" then
    db()
  elseif event == "PLAYER_ENTERING_WORLD" then
    onEnteringWorld()
  elseif event == "CHAT_MSG_SYSTEM" then
    onSystemMessage((...))
  end
end)

-- Exposed for tests.
ForeverRunTracker = { recent = recent, patternFrom = patternFrom }
