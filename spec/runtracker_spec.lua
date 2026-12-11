-- Tests for addon/ForeverRunTracker, run against the stubbed client in spec/wow.lua.
-- Run: make test (busted).

local wow = require("spec.wow")

local ADDON = "addon/ForeverRunTracker/ForeverRunTracker.lua"
local LIMIT_TEXT = "You have entered too many instances recently."

local function boot(setup)
  local env = wow.new()
  env.INSTANCE_RESET_SUCCESS = "%s has been reset."
  env.TRANSFER_ABORT_TOO_MANY_INSTANCES = LIMIT_TEXT
  env.UnitGUID = function() return env.playerGUID end
  env.playerGUID = "Player-1-A"
  env.LOOT_ITEM_SELF = "You receive loot: %s."
  env.UnitName = function() return "Tester" end -- the looter in boss loot events is "Tester Stoneforge"
  if setup then setup(env) end
  wow.load(env, ADDON, "ForeverRunTracker")
  wow.fire(env, "PLAYER_LOGIN")
  return env
end

-- Zones into a dungeon (instanceID 8th, as on Forever), or out to the world with no name.
local function enter(env, name, id)
  wow.fire(env, "PLAYER_LEAVING_WORLD") -- the client fires it on every zone change
  env.instance = name and { name, "party", 0, "", 0, 0, false, id or 3039, 0, nil, false } or nil
  wow.fire(env, "PLAYER_ENTERING_WORLD", false, false)
end

-- Loot lines as Forever sends them (from the probe).
local SILK = "You receive loot: |cnIQ1:|Hitem:4306::::::::60:1486:::::::::|h[Silk Cloth]|h|rx2"
local SCEPTER = "You receive loot: |cnIQ3:|Hitem:274995::::::::60:1486::1::1:28:6326:::::|h[Slavecrusher Scepter]|h|r"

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
      enter(env, nil)
      env.now = env.now + 3600
      enter(env, "Krol'dok Stronghold")
      assert.equal(2, #env.ForeverRunTrackerDB.entries)
    end)

    it("continues a run over an hour long when you step out and back in", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      env.now = env.now + 3900
      enter(env, nil)
      enter(env, "Krol'dok Stronghold")
      assert.equal(1, #env.ForeverRunTrackerDB.entries)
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
      local before = #env.chat
      env.SlashCmdList.FRT("")
      return wow.chatText(env)[before + 1] -- the status line, before "Last run"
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

  describe("drops", function()
    local function run(env) return env.ForeverRunTrackerDB.entries[#env.ForeverRunTrackerDB.entries] end

    it("parses Forever's loot lines, and only your own loot", function()
      local env = boot()
      local parse = env.ForeverRunTracker.parseLoot
      assert.same({ 4306, 2 }, { parse(SILK) })
      assert.same({ 274995, 1 }, { parse(SCEPTER) })
      assert.is_nil(parse("You receive item: |cnIQ1:|Hitem:4306::::|h[Silk Cloth]|h|r"))
      assert.is_nil(parse("Iskwew receives loot: |cnIQ1:|Hitem:4306::::|h[Silk Cloth]|h|r"))
    end)

    it("adds loot to the current run", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      assert.same({ [4306] = 4, [274995] = 1 }, run(env).loot)
    end)

    it("adds loot after a re-entry to the same run, and ignores loot outside dungeons", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      enter(env, nil)
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      assert.equal(1, #env.ForeverRunTrackerDB.entries)
      assert.same({ [4306] = 2 }, run(env).loot)
    end)

    it("adds loot only to this visit's run, not an older run of the same dungeon", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      env.instance = { nil, "party" } -- no name: no entry, so nowhere to put loot
      wow.fire(env, "PLAYER_ENTERING_WORLD", false, false)
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      assert.same({ [274995] = 1 }, run(env).loot)
    end)

    it("keeps each character's loot on its own run", function()
      local env = boot()
      local entries = env.ForeverRunTrackerDB.entries
      enter(env, "Krol'dok Stronghold") -- A's run
      env.playerGUID = "Player-1-B"
      enter(env, "Krol'dok Stronghold") -- B's run, the newest entry
      env.playerGUID = "Player-1-A"
      enter(env, "Krol'dok Stronghold") -- A re-enters its own instance
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      assert.same({ [4306] = 2 }, entries[1].loot)
      assert.is_nil(entries[2].loot)
    end)

    it("counts boss loot per boss, separately from the same item from trash", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SILK) -- trash
      wow.fire(env, "ENCOUNTER_END", 3450, "Slavecrusher Grox", 1, 5, 1)
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 4306, "[Silk Cloth]", 1, "Tester Stoneforge", "PALADIN")
      wow.fire(env, "CHAT_MSG_LOOT", "You receive loot: |cnIQ1:|Hitem:4306::::|h[Silk Cloth]|h|r")
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3451, 274995, "[Slavecrusher Scepter]", 1, "Tester Stoneforge-Forever", "PALADIN")
      assert.same({ [4306] = 3 }, run(env).loot)
      assert.same({ ["Slavecrusher Grox"] = { [4306] = 1 }, ["encounter 3451"] = { [274995] = 1 } }, run(env).bosses)
    end)

    it("remembers boss names across a /reload", function()
      local env = boot()
      wow.fire(env, "ENCOUNTER_START", 3450, "Slavecrusher Grox", 1, 5)
      local saved = env.ForeverRunTrackerDB
      env = boot(function(e) e.ForeverRunTrackerDB = saved end)
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 274995, "[Slavecrusher Scepter]", 1, "Tester Stoneforge", "PALADIN")
      assert.same({ ["Slavecrusher Grox"] = { [274995] = 1 } }, run(env).bosses)
    end)

    it("ignores boss loot that went to someone else", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 274995, "[Slavecrusher Scepter]", 1, "Iskwew", "DRUID")
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 274995, "[Slavecrusher Scepter]", 1, "Testerwen Ash", "DRUID")
      assert.is_nil(run(env).bosses)
    end)

    it("handles a positional loot string", function()
      local env = boot(function(e) e.LOOT_ITEM_SELF = "You receive loot: %1$s." end)
      assert.same({ 4306, 2 }, { env.ForeverRunTracker.parseLoot(SILK) })
    end)

    it("shows the last run in /runs", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 274995, "[Slavecrusher Scepter]", 1, "Tester Stoneforge", "PALADIN")
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] Last run: Krol'dok Stronghold, 0:00, 3 items, 1 from bosses, worth 0c+.", lastChat(env))
    end)
  end)

  describe("farm target", function()
    local LINK = "|cnIQ3:|Hitem:274995::::::::60:1486::1::1:28:6326:::::|h[Slavecrusher Scepter]|h|r"
    local SHOWN = LINK:gsub("|r", "") -- as wow.chatText shows it

    local function farm(env, arg)
      env.SlashCmdList.FRT("farm " .. (arg or ""))
      return lastChat(env)
    end

    -- A run of Krol'dok after a reset, looting the given lines.
    local function runWith(env, ...)
      enter(env, nil)
      wow.fire(env, "CHAT_MSG_SYSTEM", "Krol'dok Stronghold has been reset.")
      enter(env, "Krol'dok Stronghold")
      for _, line in ipairs({ ... }) do wow.fire(env, "CHAT_MSG_LOOT", line) end
      env.now = env.now + 600
    end

    it("sets, shows and clears the target", function()
      local env = boot()
      assert.equal("[Runs] Farming " .. SHOWN .. ". " .. SHOWN .. ": 0 runs, 0 drops.", farm(env, LINK))
      assert.same({ itemID = 274995, link = LINK }, env.ForeverRunTrackerDB.farm)
      assert.equal("[Runs] Not farming anything.", farm(env))
      assert.is_nil(env.ForeverRunTrackerDB.farm)
    end)

    it("picks the same item's runs back up after stopping, and keeps other items apart", function()
      local env = boot()
      farm(env, LINK)
      runWith(env, SILK)
      enter(env, nil)
      farm(env) -- stop
      runWith(env, SILK) -- not farming: not counted
      enter(env, nil)
      -- another item starts at 0
      assert.matches(": 0 runs, 0 drops%.$", farm(env, "|cnIQ1:|Hitem:4306::::::::60:1486:::::::::|h[Silk Cloth]|h|r"))
      enter(env, nil)
      env.now = env.now + 600
      assert.equal("[Runs] Farming " .. SHOWN .. ". " .. SHOWN .. ": 1 run, 0 drops (0.0%).", farm(env, LINK))
      runWith(env, SCEPTER)
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] " .. SHOWN .. ": 2 runs, 1 drop (50.0%).", lastChat(env))
    end)

    it("keeps a run on its first target when the target changes during it", function()
      local env = boot()
      farm(env, LINK)
      enter(env, "Krol'dok Stronghold")
      farm(env, "|cnIQ1:|Hitem:4306::::::::60:1486:::::::::|h[Silk Cloth]|h|r")
      enter(env, nil)
      enter(env, "Krol'dok Stronghold") -- continues the run
      assert.equal(274995, env.ForeverRunTrackerDB.entries[1].farm)
      assert.equal("[Runs] Farming " .. SHOWN .. ". " .. SHOWN .. ": 1 run, 0 drops (0.0%).", farm(env, LINK))
    end)

    it("drops a saved target without an item", function()
      local env = boot(function(e) e.ForeverRunTrackerDB = { farm = { link = LINK, id = 5 } } end)
      assert.is_nil(env.ForeverRunTrackerDB.farm)
    end)

    it("explains usage without an item link", function()
      local env = boot()
      assert.equal("[Runs] Usage: /runs farm [item link] (shift-click the item), or /runs farm to stop.", farm(env, "campfire"))
      assert.is_nil(env.ForeverRunTrackerDB.farm)
    end)

    it("counts runs since the target was set, and runs that dropped it", function()
      local env = boot()
      runWith(env, SCEPTER) -- before the target: not counted
      enter(env, nil)
      farm(env, LINK)
      runWith(env, SILK)
      runWith(env, SCEPTER, SILK)
      runWith(env)
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] " .. SHOWN .. ": 3 runs, 1 drop (33.3%).", lastChat(env))
    end)

    it("keeps only the item link from the command", function()
      local env = boot()
      farm(env, LINK .. " please")
      assert.equal(LINK, env.ForeverRunTrackerDB.farm.link)
    end)

    it("set inside a continued run, counts only that run, not later ones elsewhere", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      enter(env, nil)
      env.now = env.now + 600
      enter(env, "Stratholme", 329)
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER) -- before the target: not counted
      enter(env, nil)
      enter(env, "Krol'dok Stronghold") -- continues the first run
      farm(env, LINK)
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] " .. SHOWN .. ": 1 run, 0 drops (0.0%).", lastChat(env))
    end)

    it("counts a run started before the target when you go back into it", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      enter(env, nil)
      farm(env, LINK)
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      assert.equal("[Runs] " .. SHOWN .. " dropped! " .. SHOWN .. ": 1 run, 1 drop (100.0%).", lastChat(env))
    end)

    it("counts and announces a target seen only in boss loot, once", function()
      local env = boot()
      farm(env, LINK)
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 274995, LINK, 1, "Tester Stoneforge", "PALADIN")
      assert.equal("[Runs] " .. SHOWN .. " dropped! " .. SHOWN .. ": 1 run, 1 drop (100.0%).", lastChat(env))
      local before = #env.chat
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      assert.equal(before, #env.chat)
    end)

    it("counts the run you're in when set inside a dungeon", function()
      local env = boot()
      enter(env, "Krol'dok Stronghold")
      env.now = env.now + 300
      farm(env, LINK)
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] " .. SHOWN .. ": 1 run, 1 drop (100.0%).", lastChat(env))
    end)

    it("announces a drop once per run", function()
      local env = boot()
      farm(env, LINK)
      runWith(env, SILK)
      enter(env, nil)
      wow.fire(env, "CHAT_MSG_SYSTEM", "Krol'dok Stronghold has been reset.")
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      assert.equal("[Runs] " .. SHOWN .. " dropped! " .. SHOWN .. ": 2 runs, 1 drop (50.0%).", lastChat(env))
      local before = #env.chat
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER)
      assert.equal(before, #env.chat)
    end)
  end)

  describe("gold", function()
    local function run(env) return env.ForeverRunTrackerDB.entries[#env.ForeverRunTrackerDB.entries] end

    local function goldEnv()
      return boot(function(e)
        e.money = 50000
        e.GetMoney = function() return e.money end
        -- sell prices: Silk Cloth 25c, Slavecrusher Scepter 1g 2s 3c
        local prices = { [4306] = 25, [274995] = 10203 }
        e.C_Item = { GetItemInfo = function(id)
          return "item", nil, 1, 1, 1, "", "", 20, "", 0, prices[id]
        end }
      end)
    end

    local function gain(env, copper)
      env.money = env.money + copper
      wow.fire(env, "PLAYER_MONEY")
    end

    it("counts coin gained inside a run, not outside, and not spending", function()
      local env = goldEnv()
      gain(env, 999) -- outside
      enter(env, "Krol'dok Stronghold")
      gain(env, 215)
      gain(env, 1000)
      gain(env, -500) -- a repair
      enter(env, nil)
      gain(env, 777) -- outside again
      assert.equal(1215, run(env).coin)
    end)

    it("adds the vendor value of the loot, and shows it in /runs", function()
      local env = goldEnv()
      enter(env, "Krol'dok Stronghold")
      gain(env, 215)
      wow.fire(env, "CHAT_MSG_LOOT", SILK) -- 2 x 25c
      wow.fire(env, "CHAT_MSG_LOOT", SCEPTER) -- 10203c
      env.SlashCmdList.FRT("")
      -- 215 + 50 + 10203 = 10468
      assert.equal("[Runs] Last run: Krol'dok Stronghold, 0:00, 3 items, 0 from bosses, worth 1g 4s 68c.", lastChat(env))
    end)

    it("counts an item the client hasn't cached yet as 0", function()
      local env = goldEnv()
      env.C_Item.GetItemInfo = function() return nil end
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] Last run: Krol'dok Stronghold, 0:00, 2 items, 0 from bosses, worth 0c+.", lastChat(env))
    end)

    it("doesn't count sales at a merchant, or money while zoning out", function()
      local env = goldEnv()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "MERCHANT_SHOW")
      gain(env, 500)
      wow.fire(env, "MERCHANT_CLOSED")
      gain(env, 100)
      wow.fire(env, "PLAYER_LEAVING_WORLD")
      gain(env, 300)
      assert.equal(100, run(env).coin)
    end)

    it("doesn't take a 0 balance at login as the baseline", function()
      local env = goldEnv()
      env.money = 0
      enter(env, "Krol'dok Stronghold")
      env.money = 5000000 -- the real balance arrives
      wow.fire(env, "PLAYER_MONEY")
      gain(env, 215)
      assert.equal(215, run(env).coin)
    end)

    it("values a boss item whose loot line was missed, without counting twice", function()
      local env = goldEnv()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 274995, "[Slavecrusher Scepter]", 1, "Tester Stoneforge", "PALADIN")
      wow.fire(env, "ENCOUNTER_LOOT_RECEIVED", 3450, 4306, "[Silk Cloth]", 2, "Tester Stoneforge", "PALADIN")
      wow.fire(env, "CHAT_MSG_LOOT", SILK) -- 2 Silk, the same as the boss's
      env.SlashCmdList.FRT("")
      -- 10203 + 2 x 25 = 10253
      assert.equal("[Runs] Last run: Krol'dok Stronghold, 0:00, 3 items, 3 from bosses, worth 1g 2s 53c.", lastChat(env))
    end)

    it("formats silver and copper without empty gold", function()
      local env = goldEnv()
      enter(env, "Krol'dok Stronghold")
      gain(env, 1203)
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] Last run: Krol'dok Stronghold, 0:00, 0 items, 0 from bosses, worth 12s 3c.", lastChat(env))
    end)
  end)

  describe("minimap button", function()
    local function button(env) return env.ForeverRunTrackerMinimapButton end

    it("sits on the minimap edge at the saved angle", function()
      local env = boot()
      local p = button(env).point
      -- 160 degrees, radius 140 / 2 + 10 = 80
      assert.near(math.cos(math.rad(160)) * 80, p.x, 1e-9)
      assert.near(math.sin(math.rad(160)) * 80, p.y, 1e-9)
    end)

    it("moves around the edge when dragged, and saves the angle", function()
      local env = boot()
      local b = button(env)
      b.scripts.OnDragStart(b)
      env.cursor = { 100, 180 } -- straight above the minimap's center (100, 100)
      b.scripts.OnUpdate(b)
      b.scripts.OnDragStop(b)
      assert.near(90, env.ForeverRunTrackerDB.minimap.angle, 1e-9)
      assert.near(80, b.point.y, 1e-9)
      assert.is_nil(b.scripts.OnUpdate)
    end)

    it("stops following the cursor once released, even without OnDragStop", function()
      local env = boot()
      local b = button(env)
      b.scripts.OnDragStart(b)
      env.mouseDown = false
      env.cursor = { 100, 180 }
      b.scripts.OnUpdate(b)
      assert.is_nil(b.scripts.OnUpdate)
      assert.equal(160, env.ForeverRunTrackerDB.minimap.angle)
    end)

    it("falls back to the default angle when the saved one is missing", function()
      local env = boot(function(e) e.ForeverRunTrackerDB = { minimap = {} } end)
      assert.equal(160, env.ForeverRunTrackerDB.minimap.angle)
    end)

    it("shows the /runs lines in its tooltip, refreshed every second while hovered", function()
      local env = boot()
      local b, tip = button(env), env.GameTooltip
      enter(env, "Krol'dok Stronghold")
      b.scripts.OnEnter(b)
      assert.same({
        "Forever Run Tracker",
        "1 of 5 this hour (4 free).",
        "Last run: Krol'dok Stronghold, 0:00, 0 items, 0 from bosses, worth 0c.",
        "Left-click: run table. Shift-click: print to chat.",
        "Right-click: /reload (saves data). Drag: move.",
      }, tip.lines)
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      wow.tick(env)
      assert.equal("Last run: Krol'dok Stronghold, 0:00, 2 items, 0 from bosses, worth 0c+.", tip.lines[3])
      b.scripts.OnLeave(b)
      wow.tick(env) -- the refresh stops on leaving, though the client keeps the tooltip's owner
      assert.same({}, env.timers)
    end)

    it("stops refreshing, without re-showing, when something else hides the tooltip", function()
      local env = boot()
      local b, tip = button(env), env.GameTooltip
      b.scripts.OnEnter(b)
      tip:Hide() -- other UI code; the owner stays the button
      wow.tick(env)
      assert.is_false(tip:IsShown())
      assert.same({}, env.timers)
    end)

    it("falls back to the default angle when the saved button data is malformed", function()
      local env = boot(function(e) e.ForeverRunTrackerDB = { minimap = true } end)
      assert.equal(160, env.ForeverRunTrackerDB.minimap.angle)
    end)

    it("runs one refresh loop however often the mouse comes back", function()
      local env = boot()
      local b = button(env)
      for _ = 1, 3 do
        b.scripts.OnEnter(b)
        b.scripts.OnLeave(b)
      end
      b.scripts.OnEnter(b)
      assert.equal(1, #env.timers)
      wow.tick(env)
      assert.equal(1, #env.timers)
    end)

    it("toggles the run table on left-click, prints on shift-click and reloads on right-click", function()
      local env = boot()
      local b = button(env)
      b.scripts.OnClick(b, "LeftButton")
      assert.is_true(env.ForeverRunTrackerTable:IsShown())
      b.scripts.OnClick(b, "LeftButton")
      assert.is_false(env.ForeverRunTrackerTable:IsShown())
      env.shiftDown = true
      b.scripts.OnClick(b, "LeftButton")
      assert.equal("[Runs] 0 of 5 this hour (5 free).", lastChat(env))
      assert.is_false(env.ForeverRunTrackerTable:IsShown())
      assert.equal(0, env.reloads)
      b.scripts.OnClick(b, "RightButton")
      assert.equal(1, env.reloads)
    end)
  end)

  describe("run table", function()
    local LINK = "|cnIQ3:|Hitem:274995::::::::60:1486::1::1:28:6326:::::|h[Slavecrusher Scepter]|h|r"

    local function tableEnv()
      return boot(function(e)
        local items = { [4306] = { "Silk Cloth", 25 }, [274995] = { "Slavecrusher Scepter", 10203 } }
        e.C_Item = { GetItemInfo = function(id)
          local item = items[id]
          if item then return item[1], nil, 1, 1, 1, "", "", 20, "", 0, item[2] end
        end }
      end)
    end

    -- A run of Krol'dok after a reset, looting the given lines.
    local function runWith(env, ...)
      enter(env, nil)
      wow.fire(env, "CHAT_MSG_SYSTEM", "Krol'dok Stronghold has been reset.")
      enter(env, "Krol'dok Stronghold")
      for _, line in ipairs({ ... }) do wow.fire(env, "CHAT_MSG_LOOT", line) end
      env.now = env.now + 600
    end

    local function open(env)
      env.SlashCmdList.FRT("table")
      return env.ForeverRunTrackerTable
    end

    -- Column c's cells, header first, without color codes.
    local function column(f, c)
      local lines = {}
      for r = 1, f.rowCount do
        lines[r] = f.cells[r][c]:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
      end
      return lines
    end

    it("lists the last 10 runs, with totals and the top loot, when not farming", function()
      local env = tableEnv()
      for _ = 1, 12 do runWith(env, SILK) end
      runWith(env, SCEPTER)
      local f = open(env)
      assert.is_true(f:IsShown())
      assert.equal("Last runs", f.title:GetText())
      local items = column(f, 5)
      assert.equal(12, #items) -- header, 10 runs, totals
      assert.same({ "Items", "2", "2" }, { items[1], items[2], items[3] })
      assert.equal("1", items[11])
      assert.equal("19", items[12])
      assert.equal("Total, 10 runs", column(f, 3)[12])
      assert.equal("Krol'dok Stronghold", column(f, 3)[2])
      assert.equal("1", column(f, 1)[2])
      -- 9 x 2 x 25c + 10203c
      assert.equal("1g 6s 53c", column(f, 7)[12])
      assert.equal("", column(f, 8)[12])
      -- 10 runs of 10 minutes: 10653c an hour and 40 minutes
      assert.equal("Gold per hour: 63s 91c\nTop loot: Silk Cloth x18, Slavecrusher Scepter x1", f.loot:GetText())
    end)

    it("lists the farm target's runs, marking the ones that dropped it", function()
      local env = tableEnv()
      runWith(env, SILK) -- before farming
      enter(env, nil)
      env.SlashCmdList.FRT("farm " .. LINK)
      runWith(env, SILK)
      runWith(env, SILK, SCEPTER)
      local f = open(env)
      assert.equal("Farming " .. LINK, f.title:GetText())
      assert.same({ "Target", "", "yes", "1 (50.0%)" }, column(f, 8))
      assert.same({ "#", "1", "2", "" }, column(f, 1))
    end)

    it("shows the latest 15 runs, with totals over all of them", function()
      local env = tableEnv()
      env.SlashCmdList.FRT("farm " .. LINK)
      for _ = 1, 20 do runWith(env, SILK) end
      local f = open(env)
      assert.equal("Farming " .. LINK .. " (latest 15 of 20 shown)", f.title:GetText())
      local n = column(f, 1)
      assert.equal(17, #n)
      assert.equal("6", n[2])
      assert.equal("Total, 20 runs", column(f, 3)[17])
      assert.equal("0 (0.0%)", column(f, 8)[17])
    end)

    it("updates while open, toggles with /runs table, and closes with Escape", function()
      local env = tableEnv()
      enter(env, "Krol'dok Stronghold")
      local f = open(env)
      assert.equal("0", column(f, 5)[2])
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      wow.runTimers(env)
      assert.equal("2", column(f, 5)[2])
      assert.same({ "ForeverRunTrackerTable" }, env.UISpecialFrames)
      env.SlashCmdList.FRT("farm " .. LINK)
      assert.equal("Farming " .. LINK, f.title:GetText())
      env.SlashCmdList.FRT("TABLE")
      assert.is_false(f:IsShown())
    end)

    it("shows the weekday for the last week's runs and the date for older ones", function()
      local env = tableEnv()
      local formats = {}
      env.date = function(fmt) formats[#formats + 1] = fmt return fmt end
      runWith(env, SILK)
      env.now = env.now + 7 * 86400
      runWith(env, SILK)
      open(env)
      assert.same({ "%d %b", "%a %H:%M" }, formats)
    end)

    it("redraws once for a burst of loot", function()
      local env = tableEnv()
      enter(env, "Krol'dok Stronghold")
      local f = open(env)
      for _ = 1, 5 do wow.fire(env, "CHAT_MSG_LOOT", SILK) end
      assert.equal(1, #env.timers)
      assert.equal("0", column(f, 5)[2])
      wow.runTimers(env)
      assert.equal("10", column(f, 5)[2])
    end)

    it("doesn't redraw while closed", function()
      local env = tableEnv()
      enter(env, "Krol'dok Stronghold")
      wow.fire(env, "CHAT_MSG_LOOT", SILK)
      assert.same({}, env.timers)
    end)

    it("names an item once the client loads it", function()
      local env = tableEnv()
      local getInfo = env.C_Item.GetItemInfo
      env.C_Item.GetItemInfo = function() return nil end
      runWith(env, SILK)
      local f = open(env)
      assert.equal("Gold per hour: 0c+\nTop loot: item 4306 x2", f.loot:GetText())
      env.C_Item.GetItemInfo = getInfo
      wow.fire(env, "GET_ITEM_INFO_RECEIVED", 4306, true)
      wow.runTimers(env)
      assert.equal("Gold per hour: 3s 0c\nTop loot: Silk Cloth x2", f.loot:GetText()) -- 50c in 10 minutes
    end)

    it("adds up each run's time inside over its visits, and leaves out runs without one", function()
      local env = tableEnv()
      env.ForeverRunTrackerDB.entries[1] = { at = env.now - 9000, instance = "Stratholme", coin = 50000 } -- no left
      enter(env, "Krol'dok Stronghold")
      env.now = env.now + 300
      enter(env, nil) -- out for a minute
      env.now = env.now + 60
      enter(env, "Krol'dok Stronghold") -- continues the run
      env.now = env.now + 240
      enter(env, nil)
      env.now = env.now + 1200 -- time outside doesn't count
      local f = open(env)
      assert.same({ "Duration", "", "9:00", "9:00" }, column(f, 4))
      assert.equal("Gold per hour: 0c\nTop loot: none", f.loot:GetText())
      env.SlashCmdList.FRT("")
      assert.equal("[Runs] Last run: Krol'dok Stronghold, 9:00, 0 items, 0 from bosses, worth 0c.", lastChat(env))
    end)

    it("doesn't count time in another run while away from a continued one", function()
      local env = tableEnv()
      enter(env, "Krol'dok Stronghold")
      env.now = env.now + 600
      enter(env, "Stratholme", 329)
      env.now = env.now + 1200
      enter(env, "Krol'dok Stronghold") -- continues the first run
      env.now = env.now + 540
      enter(env, nil)
      assert.same({ "Duration", "19:00", "20:00", "39:00" }, column(open(env), 4))
    end)

    it("shows no rate or total time until runs add up to a minute", function()
      local env = tableEnv()
      env.ForeverRunTrackerDB.entries[1] = { at = env.now - 9000, instance = "Stratholme", coin = 50000 } -- untimed
      local f = open(env)
      assert.equal("", column(f, 4)[3])
      assert.equal("Top loot: none", f.loot:GetText())
      enter(env, "Krol'dok Stronghold")
      env.now = env.now + 59
      env.SlashCmdList.FRT("table")
      env.SlashCmdList.FRT("table")
      assert.equal("Top loot: none", f.loot:GetText())
    end)

    it("blanks rows left over from a longer list", function()
      local env = tableEnv()
      env.SlashCmdList.FRT("farm " .. LINK)
      for _ = 1, 3 do runWith(env, SILK) end
      local f = open(env)
      enter(env, nil)
      env.SlashCmdList.FRT("farm |cnIQ1:|Hitem:4306::::::::60:1486:::::::::|h[Silk Cloth]|h|r") -- no runs yet
      assert.equal(2, f.rowCount) -- header and totals
      assert.equal("", f.cells[3][3]:GetText())
      assert.equal("", f.cells[5][3]:GetText())
    end)

    it("lines each row's cells up, with the top loot line under the last row", function()
      local env = tableEnv()
      for _ = 1, 2 do runWith(env, SILK) end
      local f = open(env)
      for c = 1, 8 do assert.equal(-36 - 2 * 14, f.cells[3][c].point.y) end -- header, run 1, run 2
      assert.equal(f.cells[2][4].point.x, f.cells[4][4].point.x)
      assert.equal(-36 - 4 * 14 - 10, f.loot.point.y) -- under header, 2 runs and totals
    end)

    it("doesn't redraw for other items loading, or for an item that failed to load", function()
      local env = tableEnv()
      env.C_Item.GetItemInfo = function() return nil end
      runWith(env, SILK)
      open(env)
      wow.fire(env, "GET_ITEM_INFO_RECEIVED", 2589, true) -- not in the table
      wow.fire(env, "GET_ITEM_INFO_RECEIVED", 4306, false)
      assert.same({}, env.timers)
    end)

    it("names items the client hasn't cached by ID", function()
      local env = tableEnv()
      env.C_Item.GetItemInfo = function() return nil end
      runWith(env, SILK)
      assert.equal("Gold per hour: 0c+\nTop loot: item 4306 x2", open(env).loot:GetText())
    end)
  end)

  it("stub client: a no-wrap font string refuses more than one line, as the client shows only the first", function()
    local env = wow.new()
    local fs = env.CreateFrame("Frame"):CreateFontString()
    fs:SetWordWrap(false)
    assert.has_error(function() fs:SetText("a\nb") end,
      "single-line FontString given more lines; the client shows only the first")
  end)

  it("stub client: an unmodelled frame method fails loudly", function()
    local env = wow.new()
    assert.has_error(function() env.CreateFrame("Frame"):SetAlpha(1) end,
      "stub Frame has no method SetAlpha; add it to spec/wow.lua")
  end)
end)
