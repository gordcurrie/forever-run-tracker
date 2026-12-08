-- Tests for addon/ForeverRunProbe, the temporary probe, run against the stub client in spec/wow.lua.

local wow = require("spec.wow")

local ADDON = "addon/ForeverRunProbe/ForeverRunProbe.lua"

local function boot(setup)
  local env = wow.new()
  if setup then setup(env) end
  wow.load(env, ADDON, "ForeverRunProbe")
  wow.fire(env, "PLAYER_LOGIN")
  return env
end

local function lastLog(env)
  local log = env.ForeverRunProbeDB.log
  return log[#log]
end

describe("ForeverRunProbe", function()
  it("records the API summary and the client's limit strings at login", function()
    local env = boot(function(e)
      e.TRANSFER_ABORT_TOO_MANY_INSTANCES = "You have entered too many instances recently."
      e.C_Loot = { GetLootRollDuration = function() end }
    end)
    local d = env.ForeverRunProbeDB
    assert.equal("1=1.60.1 2=71139 3=Dec 4 2026 4=16001", d.build)
    assert.equal("function", d.api.GetInstanceInfo)
    assert.equal("missing", d.api.GetLootSourceInfo)
    assert.equal("table: GetLootRollDuration", d.api.C_Loot)
    assert.equal("You have entered too many instances recently.", d.strings.TRANSFER_ABORT_TOO_MANY_INSTANCES)
  end)

  it("logs every GetInstanceInfo return on entering the world, keeping nils in place", function()
    local env = boot()
    env.instance = { "Stratholme", "party", 1, "Normal", 5, 0, false, 329, n = 8 }
    wow.fire(env, "PLAYER_ENTERING_WORLD", false, false)
    assert.equal("args: 1=false 2=false | IsInInstance: 1=true 2=party | GetInstanceInfo: 1=Stratholme 2=party 3=1 4=Normal 5=5 6=0 7=false 8=329",
      lastLog(env).args)
  end)

  it("logs each loot slot on LOOT_READY, without echoing", function()
    local env = boot(function(e)
      e.GetNumLootItems = function() return 1 end
      e.GetLootSlotLink = function() return "[Blueprint: Expert Campfire]" end
      e.GetLootSlotInfo = function() return "icon", "Blueprint: Expert Campfire", 1 end
      e.UnitName = function() return "Baron Rivendare" end
    end)
    local chatted = #env.chat
    wow.fire(env, "LOOT_READY", true)
    assert.equal(chatted, #env.chat)
    local log = env.ForeverRunProbeDB.log
    assert.equal("LOOT_READY", log[#log - 1].event)
    assert.equal("args: 1=true | GetNumLootItems: 1=1 | target: 1=Baron Rivendare missing | mouseover: 1=Baron Rivendare missing", log[#log - 1].args)
    assert.equal("1 link: 1=[Blueprint: Expert Campfire] | info: 1=icon 2=Blueprint: Expert Campfire 3=1 | source: missing",
      lastLog(env).args)
  end)

  it("logs errors and encounters to chat, and system chat without echoing it", function()
    local env = boot()
    wow.fire(env, "UI_ERROR_MESSAGE", 1, "You have entered too many instances recently.")
    wow.fire(env, "ENCOUNTER_END", 1122, "Baron Rivendare", 1, 5, 1)
    local chat = wow.chatText(env)
    assert.equal("[Probe] ENCOUNTER_END: 1=1122 2=Baron Rivendare 3=1 4=5 5=1", chat[#chat])
    assert.equal("[Probe] UI_ERROR_MESSAGE: 1=1 2=You have entered too many instances recently.", chat[#chat - 1])
    local before = #chat
    wow.fire(env, "CHAT_MSG_SYSTEM", "Stratholme has been reset.")
    assert.equal(before, #wow.chatText(env))
    assert.equal("1=Stratholme has been reset.", lastLog(env).args)
  end)

  it("saves each other UI error once a session, without echoing it", function()
    local env = boot()
    local logged, chatted = #env.ForeverRunProbeDB.log, #env.chat
    for _ = 1, 3 do wow.fire(env, "UI_ERROR_MESSAGE", 50, "Out of range.") end
    assert.equal(logged + 1, #env.ForeverRunProbeDB.log)
    assert.equal(chatted, #env.chat)
  end)

  it("saves unknown pattern-matched events once a session, without echoing them", function()
    local env = boot()
    local logged, chatted = #env.ForeverRunProbeDB.log, #env.chat
    wow.fire(env, "TRANSFER_ABORTED", 1, "TOO_MANY_INSTANCES")
    wow.fire(env, "TRANSFER_ABORTED", 1, "TOO_MANY_INSTANCES")
    wow.fire(env, "UNIT_HEALTH", "player")
    assert.equal(logged + 1, #env.ForeverRunProbeDB.log)
    assert.equal("TRANSFER_ABORTED", lastLog(env).event)
    assert.equal(chatted, #env.chat)
  end)

  it("caps the log and clears it on /frprobe clear", function()
    local env = boot()
    for i = 1, 5010 do wow.fire(env, "CHAT_MSG_SYSTEM", "msg " .. i) end
    assert.equal(5000, #env.ForeverRunProbeDB.log)
    assert.equal("1=msg 5010", lastLog(env).args)
    env.SlashCmdList.FRPROBE(" Clear ")
    assert.same({}, env.ForeverRunProbeDB.log)
  end)
end)
