-- Tests for addon/ForeverRunTracker, run against the stubbed client in spec/wow.lua.
-- Run: make test (busted).

local wow = require("spec.wow")

local ADDON = "addon/ForeverRunTracker/ForeverRunTracker.lua"

local function boot()
  local env = wow.new()
  wow.load(env, ADDON, "ForeverRunTracker")
  wow.fire(env, "PLAYER_LOGIN")
  return env
end

describe("ForeverRunTracker", function()
  it("sets up its saved data and the /runs command", function()
    local env = boot()
    assert.equal(1, env.ForeverRunTrackerDB.version)
    assert.same({}, env.ForeverRunTrackerDB.entries)
    assert.equal("/runs", env.SLASH_FRT1)
  end)

  it("counts entries in the last hour", function()
    local env = boot()
    env.ForeverRunTrackerDB.entries = {
      { at = env.now - 4000, instance = "Stratholme" },
      { at = env.now - 1200, instance = "Scholomance" },
    }
    env.SlashCmdList.FRT("")
    assert.equal("[Runs] 1 instance entries in the last hour.", wow.chatText(env)[1])
  end)
end)
