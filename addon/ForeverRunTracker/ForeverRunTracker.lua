-- Forever Run Tracker: dungeon entries against the instance limit, and what bosses drop.
--
-- Skeleton: saved data, events and the /runs command are wired up; the tracking itself is still to
-- build. See DESIGN.md at the repo root for the plan.
--
-- /runs   show instance entries in the last hour

local DB_VERSION = 1

local function out(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff[Runs]|r " .. msg) end

-- SavedVariables is account-wide: the instance limit is per account.
local function db()
  ForeverRunTrackerDB = ForeverRunTrackerDB or {}
  local d = ForeverRunTrackerDB
  d.version = DB_VERSION
  d.entries = d.entries or {} -- { at = time(), instance = name, mapID = id }, oldest first
  return d
end

-- Entries in the last hour.
local function recent(now)
  local n = 0
  for _, e in ipairs(db().entries) do
    if now - e.at < 3600 then n = n + 1 end
  end
  return n
end

SLASH_FRT1 = "/runs"
SlashCmdList.FRT = function()
  out(("%d instance entries in the last hour."):format(recent(time())))
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD" }) do
  pcall(events.RegisterEvent, events, e) -- an event this client lacks is skipped
end
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    db()
  end
  -- PLAYER_ENTERING_WORLD: record a new dungeon instance here (see DESIGN.md, "Instance entries").
end)

-- Exposed for tests.
ForeverRunTracker = { recent = recent }
