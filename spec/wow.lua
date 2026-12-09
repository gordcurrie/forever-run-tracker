-- Minimal WoW client stub for testing the addon outside the game.
--
-- wow.new() returns a sandbox environment with the WoW API the addon uses. wow.load(env, path) runs
-- an addon file in that sandbox, the way the client does (globals go to the sandbox, not the test's
-- _G). The sandbox records chat output, frames, registered events and timers, so tests can drive and
-- inspect the addon. Add stubs here as the addon uses more of the API.
--
-- Works on Lua 5.1 (what WoW runs, and what CI uses) and 5.4.

local M = {}

-- Methods the stub accepts and ignores. Any other method not defined below raises an error, so a
-- call the stub doesn't model fails loudly instead of silently doing nothing; add it here (or model
-- it) when the addon starts using it.
local NO_OPS = {
  "SetSize", "SetFrameStrata", "SetFrameLevel", "SetTexture", "ClearAllPoints", "SetHighlightTexture",
  "RegisterForClicks", "RegisterForDrag", "SetWidth", "SetHeight", "SetJustifyH", "SetClampedToScreen",
  "SetMovable", "EnableMouse", "StartMoving", "StopMovingOrSizing",
}

-- Generic frame/widget: records scripts, events, shown state, position and tooltip lines.
local function newWidget(env, kind, name)
  local w = { kind = kind, name = name, scripts = {}, events = {}, shown = true, lines = {} }
  local methods = {
    SetScript = function(self, k, f) self.scripts[k] = f end,
    GetScript = function(self, k) return self.scripts[k] end,
    RegisterEvent = function(self, e)
      if env.__unknownEvents[e] then error("unknown event " .. e) end
      self.events[e] = true
    end,
    Show = function(self) self.shown = true end,
    Hide = function(self) self.shown = false end, -- like the client, keeps the owner
    IsShown = function(self) return self.shown end,
    CreateTexture = function() return newWidget(env, "Texture") end,
    CreateFontString = function() return newWidget(env, "FontString") end,
    SetText = function(self, text)
      if self.noWrap and tostring(text):find("\n") then
        error("single-line FontString given more lines; the client shows only the first", 2)
      end
      self.text = text
    end,
    SetWordWrap = function(self, wrap) self.noWrap = not wrap end,
    GetText = function(self) return self.text end,
    GetStringHeight = function() return 0 end,
    -- SetPoint(point, relativeTo, relativePoint, x, y), or SetPoint(point, x, y) relative to the parent.
    SetPoint = function(self, _, a, b, x, y)
      if type(a) == "number" then x, y = a, b end
      self.point = { x = x, y = y }
    end,
    GetWidth = function() return 140 end,
    GetCenter = function() return 100, 100 end,
    GetEffectiveScale = function() return 1 end,
    -- GameTooltip
    SetOwner = function(self, owner) self.owner, self.lines = owner, {} end,
    IsOwned = function(self, owner) return self.owner == owner end,
    ClearLines = function(self) self.lines = {} end,
    AddLine = function(self, text) self.lines[#self.lines + 1] = text end,
  }
  for _, m in ipairs(NO_OPS) do methods[m] = methods[m] or function() end end
  return setmetatable(w, { __index = function(_, k)
    local m = methods[k]
    -- WoW methods are capitalized; lowercase keys are the stub's own fields, which may be unset.
    if not m and type(k) == "string" and k:match("^%u") then
      error(("stub %s has no method %s; add it to spec/wow.lua"):format(kind, k), 2)
    end
    return m
  end })
end

function M.new()
  local env = setmetatable({}, { __index = _G })
  env._G = env
  env.unpack = unpack or table.unpack -- a Lua 5.1 global WoW has; missing on 5.4
  env.math = setmetatable({ atan2 = math.atan2 or math.atan }, { __index = math }) -- same for atan2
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
  env.UIParent = newWidget(env, "UIParent")
  env.UISpecialFrames = {}
  env.Minimap = newWidget(env, "Minimap")
  env.GameTooltip = newWidget(env, "GameTooltip")
  env.cursor = { 100, 100 }
  env.GetCursorPosition = function() return env.cursor[1], env.cursor[2] end
  env.mouseDown = true
  env.IsMouseButtonDown = function() return env.mouseDown end
  env.shiftDown = false
  env.IsShiftKeyDown = function() return env.shiftDown end
  env.reloads = 0
  env.ReloadUI = function() env.reloads = env.reloads + 1 end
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
    if f.events[event] then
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

-- Runs the C_Timer callbacks pending now, but not ones they schedule: one tick of a repeating timer.
function M.tick(env)
  local due = env.timers
  env.timers = {}
  for _, f in ipairs(due) do f() end
end

-- Chat messages with color codes removed.
function M.chatText(env)
  local out = {}
  for _, m in ipairs(env.chat) do out[#out + 1] = (m:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  return out
end

return M
