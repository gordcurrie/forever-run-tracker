-- Tests for addon/ForeverRunTracker, run against the stubbed client in spec/wow.lua.
-- Run: make test (busted).

local wow = require("spec.wow")

local ADDON = "addon/ForeverRunTracker/ForeverRunTracker.lua"
local LIMIT_TEXT = "You have entered too many instances recently."

local function boot()
  local env = wow.new()
  env.INSTANCE_RESET_SUCCESS = "%s has been reset."
  env.TRANSFER_ABORT_TOO_MANY_INSTANCES = LIMIT_TEXT
  env.UnitGUID = function() return env.playerGUID end
  env.playerGUID = "Player-1-A"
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
      assert.equal("[Runs] New instance: Krol'dok Stronghold. 1 of 5 this hour (4 free).", lastChat(env))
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

    it("tracks open dungeons per character", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      env.playerGUID = "Player-1-B" -- an alt gets its own instance
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_SYSTEM", "Krol'dok Stronghold has been reset.")
      env.playerGUID = "Player-1-A" -- the alt's reset doesn't reset A's instance
      enter(env, "Krol'dok Stronghold")
      assert.equal(2, #env.ForeverRunTrackerDB.entries)
    end)

    it("counts an open dungeon again after an hour without a visit", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      env.now = env.now + 1800
      enter(env, "Krol'dok Stronghold") -- a visit keeps it open
      env.now = env.now + 3599
      enter(env, "Krol'dok Stronghold")
      assert.equal(1, #env.ForeverRunTrackerDB.entries)
      env.now = env.now + 3600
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
    local function at(env, ...)
      local entries = {}
      for i, ago in ipairs({ ... }) do entries[i] = { at = env.now - ago, instance = "Stratholme" } end
      env.ForeverRunTrackerDB.entries = entries
      env.SlashCmdList.FRT("")
      return lastChat(env)
    end

    it("shows free slots below the limit", function()
      local env = boot()
      assert.equal("[Runs] 2 of 5 this hour (3 free).", at(env, 4000, 2840, 1200))
      assert.equal("[Runs] 0 of 5 this hour (5 free).", at(env))
    end)

    it("shows when the next slot frees up at the limit, whatever the list order", function()
      local env = boot()
      assert.equal("[Runs] 5 of 5 this hour, next slot in 12:40.", at(env, 600, 2840, 1200, 900, 300))
    end)

    it("over the limit, waits for enough entries to age out", function()
      local env = boot()
      -- 6 recorded: the slot frees when the 2nd oldest (2700 ago) ages out.
      assert.equal("[Runs] 6 of 5 this hour, next slot in 15:00.", at(env, 3000, 2700, 2400, 2100, 1800, 1500))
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
    assert.equal("Stratholme", ("Stratholme has been reset."):match(env.ForeverRunTracker.patternFrom("%1$s has been reset.")))
  end)
end)
