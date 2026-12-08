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
  d.entries = d.entries or {} -- { at = time(), instance = name, instanceID = id }
  -- Per character, since instances are: d.open[playerGUID][name] = when last seen inside, for
  -- dungeons entered since their last reset.
  d.open = d.open or {}
  return d
end

local function openFor(d)
  local who = UnitGUID("player") or "?"
  d.open[who] = d.open[who] or {}
  return d.open[who]
end

-- Turns a client format string like "%s has been reset." into an anchored pattern that captures
-- each %s, escaping the rest so '.' and friends match literally.
local function patternFrom(fmt)
  fmt = fmt:gsub("%%%d+%$s", "%%s") -- positional "%1$s", used by some locales
  local p = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", "(.+)")
  return "^" .. p .. "$"
end

local RESET_PATTERN = patternFrom(INSTANCE_RESET_SUCCESS or "%s has been reset.")
local LIMIT_TEXT = TRANSFER_ABORT_TOO_MANY_INSTANCES or "You have entered too many instances recently."

-- Times of the entries in the last hour, oldest first.
local function recentTimes(now)
  local t = {}
  for _, e in ipairs(db().entries) do
    if now - e.at < HOUR then t[#t + 1] = e.at end
  end
  table.sort(t) -- don't trust list order: the system clock can go backwards
  return t
end

-- Seconds until a slot frees up, for t (recentTimes) at or over the limit: the entry that has to
-- age out is the (n - LIMIT + 1)th oldest.
local function untilFree(now, t)
  return t[#t - LIMIT + 1] + HOUR - now
end

local function clock(seconds)
  return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

-- "3 of 5 this hour (2 free)" or "5 of 5 this hour, next slot in 12:40"
local function status(now)
  local t = recentTimes(now)
  local s = ("%d of %d this hour"):format(#t, LIMIT)
  if #t < LIMIT then return s .. (" (%d free)"):format(LIMIT - #t) end
  return s .. ", next slot in " .. clock(untilFree(now, t))
end

local function onEnteringWorld()
  local _, kind = IsInInstance()
  if kind ~= "party" then return end
  local name, _, _, _, _, _, _, instanceID = GetInstanceInfo()
  if not name then return end
  local open, now = openFor(db()), time()
  -- A re-entry doesn't count. An open dungeon not visited for an hour has probably been expired by
  -- the server without a reset message, so it counts again.
  local seen = open[name]
  open[name] = now
  if seen and now - seen < HOUR then return end
  local d = db()
  d.entries[#d.entries + 1] = { at = now, instance = name, instanceID = instanceID }
  out(("New instance: %s. %s."):format(name, status(now)))
end

local function onSystemMessage(msg)
  local reset = msg:match(RESET_PATTERN)
  if reset then
    openFor(db())[reset] = nil
  elseif msg == LIMIT_TEXT then
    local now = time()
    local t = recentTimes(now)
    if #t == 0 then
      out("Instance limit reached; next slot unknown (no entries recorded in the last hour).")
    elseif #t < LIMIT then
      -- Entries were missed; the oldest recorded one is the best guess.
      out(("Instance limit reached; next slot in %s, but only %d of %d entries were recorded, so it may be off.")
        :format(clock(t[1] + HOUR - now), #t, LIMIT))
    else
      out(("Instance limit reached; next slot in %s."):format(clock(untilFree(now, t))))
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
ForeverRunTracker = { patternFrom = patternFrom }
