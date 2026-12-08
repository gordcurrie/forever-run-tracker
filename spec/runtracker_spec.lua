-- Tests for addon/ForeverRunTracker, run against the stubbed client in spec/wow.lua.
-- Run: make test (busted).

local wow = require("spec.wow")

local ADDON = "addon/ForeverRunTracker/ForeverRunTracker.lua"
local LIMIT_TEXT = "You have entered too many instances recently."

local function boot()
  local env = wow.new()
  env.INSTANCE_RESET_SUCCESS = "%s has been reset."
  env.TRANSFER_ABORT_TOO_MANY_INSTANCES = LIMIT_TEXT
  wow.load(env, ADDON, "ForeverRunTracker")
  wow.fire(env, "PLAYER_LOGIN")
  return env
end

-- Zones into a dungeon (instanceID 8th, as on Forever), or out to the world with no name.
local function enter(env, name, id)
  env.instance = name and { name, "party", 0, "", 0, 0, false, id or 3039, 0, nil, false } or nil
  wow.fire(env, "PLAYER_ENTERING_WORLD", false, false)
end

local function lastChat(env)
  local chat = wow.chatText(env)
  return chat[#chat]
end

describe("ForeverRunTracker", function()
  it("sets up its saved data and the /runs command", function()
    local env = boot()
    assert.equal(1, env.ForeverRunTrackerDB.version)
    assert.same({}, env.ForeverRunTrackerDB.entries)
    assert.same({}, env.ForeverRunTrackerDB.open)
    assert.equal("/runs", env.SLASH_FRT1)
  end)

  describe("entries", function()
    it("records a new instance with its instanceID and prints the count", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold", 3039)
      assert.same({ { at = env.now, instance = "Krol'dok Stronghold", instanceID = 3039 } },
        env.ForeverRunTrackerDB.entries)
      assert.equal("[Runs] New instance: Krol'dok Stronghold. 1 of 5 this hour, next slot in 60:00.", lastChat(env))
    end)

    it("doesn't count re-entering a dungeon that wasn't reset, even after another one", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      enter(env, nil)
      enter(env, "Stratholme", 329)
      enter(env, "Krol'dok Stronghold") -- also what a /reload inside fires
      assert.equal(2, #env.ForeverRunTrackerDB.entries)
    end)

    it("counts the same dungeon again after it was reset", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      enter(env, nil)
      wow.fire(env, "CHAT_MSG_SYSTEM", "Krol'dok Stronghold has been reset.")
      enter(env, "Krol'dok Stronghold")
      assert.equal(2, #env.ForeverRunTrackerDB.entries)
    end)

    it("ignores the world, raids and other system messages", function()
      local env = boot()
      enter(env, nil)
      env.instance = { "Molten Core", "raid", 9, "", 40, 0, false, 409 }
      wow.fire(env, "PLAYER_ENTERING_WORLD", false, false)
      wow.fire(env, "CHAT_MSG_SYSTEM", "Iskwew Opaskisikew has gone offline.")
      assert.same({}, env.ForeverRunTrackerDB.entries)
    end)
  end)

  describe("/runs", function()
    it("shows entries in the last hour and when the oldest frees its slot", function()
      local env = boot()
      env.ForeverRunTrackerDB.entries = {
        { at = env.now - 4000, instance = "Stratholme" },
        { at = env.now - 2840, instance = "Scholomance" },
        { at = env.now - 1200, instance = "Stratholme" },
      }
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] 2 of 5 this hour, next slot in 12:40.", lastChat(env))
    end)

    it("shows no next slot with no recent entries", function()
      local env = boot()
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] 0 of 5 this hour.", lastChat(env))
    end)
  end)

  describe("the limit message", function()
    local function entries(env, n)
      for i = 1, n do
        env.ForeverRunTrackerDB.entries[i] = { at = env.now - 3000 + (i - 1) * 60, instance = "Krol'dok Stronghold" }
      end
    end

    it("prints the next free slot", function()
      local env = boot()
      entries(env, 5)
      wow.fire(env, "CHAT_MSG_SYSTEM", LIMIT_TEXT)
      assert.equal("[Runs] Instance limit reached; next slot in 10:00.", lastChat(env))
    end)

    it("flags missed entries when fewer than the limit were recorded", function()
      local env = boot()
      entries(env, 2)
      wow.fire(env, "CHAT_MSG_SYSTEM", LIMIT_TEXT)
      assert.equal("[Runs] Instance limit reached; next slot in 10:00, but only 2 of 5 entries were recorded, so it may be off.",
        lastChat(env))
    end)

    it("says the next slot is unknown with no recent entries", function()
      local env = boot()
      wow.fire(env, "CHAT_MSG_SYSTEM", LIMIT_TEXT)
      assert.equal("[Runs] Instance limit reached; next slot unknown (no entries recorded in the last hour).", lastChat(env))
    end)
  end)

  it("builds patterns from client strings, escaping magic characters", function()
    local env = boot()
    local p = env.ForeverRunTracker.patternFrom("%s has been reset.")
    assert.equal("Krol'dok Stronghold", ("Krol'dok Stronghold has been reset."):match(p))
    assert.is_nil(("Krol'dok Stronghold has been reset!"):match(p))
    assert.is_nil(("Krol'dok Stronghold has been reset. Again."):match(p))
  end)
end)
