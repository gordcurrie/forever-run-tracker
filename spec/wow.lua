-- Minimal WoW client stub for testing the addon outside the game.
--
-- wow.new() returns a sandbox environment with the WoW API the addon uses. wow.load(env, path) runs
-- an addon file in that sandbox, the way the client does (globals go to the sandbox, not the test's
-- _G). The sandbox records chat output, frames, registered events and timers, so tests can drive and
-- inspect the addon. Add stubs here as the addon uses more of the API.
--
-- Works on Lua 5.1 (what WoW runs, and what CI uses) and 5.4.

local M = {}

-- Generic frame: records scripts, events (or RegisterAllEvents) and shown state; other methods are no-ops.
local function newWidget(env, kind, name)
  local w = { kind = kind, name = name, scripts = {}, events = {}, shown = true }
  local methods = {
    SetScript = function(self, k, f) self.scripts[k] = f end,
    GetScript = function(self, k) return self.scripts[k] end,
    RegisterEvent = function(self, e)
      if env.__unknownEvents[e] then error("unknown event " .. e) end
      self.events[e] = true
    end,
    RegisterAllEvents = function(self) self.allEvents = true end,
    Show = function(self) self.shown = true end,
    Hide = function(self) self.shown = false end,
    IsShown = function(self) return self.shown end,
  }
  return setmetatable(w, { __index = function(_, k) return methods[k] or function() end end })
end

function M.new()
  local env = setmetatable({}, { __index = _G })
  env._G = env
  env.unpack = unpack or table.unpack -- a Lua 5.1 global WoW has; missing on 5.4
  env.chat, env.frames, env.timers, env.__unknownEvents = {}, {}, {}, {}
  env.now = 1796412970
  env.time = function() return env.now end
  env.date = function() return "2026-12-07 14:00:00" end
  env.SlashCmdList = {}
  env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) env.chat[#env.chat + 1] = msg end }
  env.CreateFrame = function(kind, name)
    local w = newWidget(env, kind, name)
    env.frames[#env.frames + 1] = w
    if name then env[name] = w end
    return w
  end
  env.C_Timer = { After = function(_, f) env.timers[#env.timers + 1] = f end }
  env.GetBuildInfo = function() return "1.60.1", "71139", "Dec 4 2026", 16001 end
  -- Outside an instance by default; tests set env.instance = { name, type, ..., instanceID }.
  env.IsInInstance = function()
    if env.instance then return true, env.instance[2] end
    return false, "none"
  end
  env.GetInstanceInfo = function()
    if env.instance then return env.unpack(env.instance) end
    return "Eastern Kingdoms", "none"
  end
  return env
end

-- Runs an addon file in the sandbox, passing the addon name and namespace like the client does.
function M.load(env, path, addonName, ns)
  local f = assert(io.open(path, "r"))
  local src = f:read("*a")
  f:close()
  local chunk
  if setfenv then -- Lua 5.1
    chunk = assert(loadstring(src, "@" .. path))
    setfenv(chunk, env)
  else
    chunk = assert(load(src, "@" .. path, "t", env))
  end
  chunk(addonName, ns or {})
end

-- Delivers an event to every frame registered for it, as the client does.
function M.fire(env, event, ...)
  local delivered = false
  for _, f in ipairs(env.frames) do
    if f.events[event] or f.allEvents then
      f.scripts.OnEvent(f, event, ...)
      delivered = true
    end
  end
  assert(delivered, "no addon registered " .. event)
end

-- Runs pending C_Timer callbacks, including ones they schedule.
function M.runTimers(env)
  while #env.timers > 0 do table.remove(env.timers, 1)() end
end

-- Chat messages with color codes removed.
function M.chatText(env)
  local out = {}
  for _, m in ipairs(env.chat) do out[#out + 1] = (m:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  return out
end

return M
