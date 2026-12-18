-- Forever Run Tracker: farming a rare drop (runs, drops, gold and time per run), what each run
-- loots, and entries against the instance limit.
-- See DESIGN.md at the repo root for the plan and what the Forever client does.
--
-- /runs                    instance entries in the last hour, the last run, and the farm target
-- /runs farm [item link]   farm that item: count runs and drops from now on
-- /runs farm               stop farming
-- /runs table              show or hide the run table

local DB_VERSION = 1
local LIMIT = 5 -- new instances per hour per account, confirmed on Forever
local HOUR = 3600

local function out(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff[Runs]|r " .. msg) end

-- SavedVariables is account-wide: the instance limit is per account.
local function db()
  ForeverRunTrackerDB = ForeverRunTrackerDB or {}
  local d = ForeverRunTrackerDB
  d.version = DB_VERSION
  -- Each entry is a run: { at = time(), instance = name, instanceID = id,
  --   loot = { [itemID] = count }, bosses = { [boss name] = { [itemID] = count } },
  --   coin = copper gained inside, inside = seconds spent inside over all visits }
  d.entries = d.entries or {}
  -- Per character, since instances are: d.open[playerGUID][name] = { seen = time last seen inside,
  -- run = index of its entry }, for dungeons entered since their last reset.
  d.open = d.open or {}
  d.encounters = d.encounters or {} -- [encounterID] = name, kept so a /reload doesn't lose them
  if type(d.minimap) ~= "table" then d.minimap = {} end
  d.minimap.angle = tonumber(d.minimap.angle) or 160 -- the button's position on the minimap edge, in degrees
  -- d.farm = { itemID = id, link = item link } while farming an item, else nil. Runs made or
  -- continued while farming are marked with entry.farm = itemID, so farming an item again later
  -- picks its runs back up.
  if type(d.farm) ~= "table" or not tonumber(d.farm.itemID) then d.farm = nil end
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
-- "You receive loot: ", compared as plain text: Forever's lines don't follow the stock format
-- exactly, and this leaves out "You receive item: " (quest rewards, crafting).
local LOOT_PREFIX = ((LOOT_ITEM_SELF or ""):gsub("%%%d+%$s", "%%s")):match("^(.-)%%s")
if not LOOT_PREFIX or LOOT_PREFIX == "" then LOOT_PREFIX = "You receive loot: " end

local current -- the run of the dungeon you're in this visit, or nil
local lastMoney -- GetMoney() when last seen, to count coin gained inside a run
local enteredAt -- time() this visit to the current run started
local atMerchant = false -- selling to a vendor isn't coin: the loot's vendor value already counts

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
  current = nil
  local _, kind = IsInInstance()
  if kind ~= "party" then return end
  local name, _, _, _, _, _, _, instanceID = GetInstanceInfo()
  if not name then return end
  local d, now = db(), time()
  local open = openFor(d)
  -- A re-entry doesn't count, and continues its run. An open dungeon not visited for an hour has
  -- probably been expired by the server without a reset message, so it counts again.
  local o = open[name]
  if type(o) == "table" and now - o.seen < HOUR and d.entries[o.run] then
    o.seen = now
    current = d.entries[o.run]
  else
    current = { at = now, instance = name, instanceID = instanceID }
    d.entries[#d.entries + 1] = current
    open[name] = { seen = now, run = #d.entries }
    out(("New instance: %s. %s."):format(name, status(now)))
  end
  if d.farm and not current.farm then current.farm = d.farm.itemID end -- a run counts for one target
  lastMoney = GetMoney and GetMoney()
  enteredAt = now
end

-- Zoning out (a /reload or logout too): the visit's time goes on the run, and nothing more belongs
-- to it until the next PLAYER_ENTERING_WORLD.
local function onLeavingWorld()
  if not current then return end
  local now = time()
  current.inside = (current.inside or 0) + math.max(0, now - enteredAt)
  -- Seen until now, so a run over an hour long still continues when you step out and back in.
  local o = openFor(db())[current.instance]
  if type(o) == "table" then o.seen = now end
  current = nil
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

-- itemID and count from "You receive loot: |c..|Hitem:4306:..|h[Silk Cloth]|h|rx2", or nil.
local function parseLoot(msg)
  if msg:sub(1, #LOOT_PREFIX) ~= LOOT_PREFIX then return end
  local id = tonumber(msg:match("|Hitem:(%d+)"))
  if not id then return end
  return id, tonumber(msg:match("|h|?r?x(%d+)")) or 1
end

-- Whether a run got the item, from loot lines or boss loot.
local function hasItem(run, id)
  if run.loot and run.loot[id] then return true end
  for _, loot in pairs(run.bosses or {}) do
    if loot[id] then return true end
  end
  return false
end

-- Runs made or continued while farming this target, and how many of them dropped it.
local function farmStats(farm)
  local runs, drops = 0, 0
  for _, e in ipairs(db().entries) do
    if e.farm == farm.itemID then
      runs = runs + 1
      if hasItem(e, farm.itemID) then drops = drops + 1 end
    end
  end
  return runs, drops
end

-- "[Blueprint: Expert Campfire]: 23 runs, 1 drop (4.3%)"
local function farmLine(farm)
  local runs, drops = farmStats(farm)
  local s = ("%s: %d run%s, %d drop%s"):format(farm.link, runs, runs == 1 and "" or "s",
    drops, drops == 1 and "" or "s")
  if runs > 0 then s = s .. (" (%.1f%%)"):format(100 * drops / runs) end
  return s
end

-- Records loot on the current run with add(run), announcing the farm target the first time it shows
-- up in the run, whichever event brings it.
local function recordLoot(id, add)
  local farm = db().farm
  local isNew = farm and id == farm.itemID and current.farm == farm.itemID and not hasItem(current, id)
  add(current)
  if isNew then out(("%s dropped! %s."):format(farm.link, farmLine(farm))) end
end

local function onLoot(msg)
  local id, count = parseLoot(msg)
  if not id or not current then return end
  recordLoot(id, function(run)
    run.loot = run.loot or {}
    run.loot[id] = (run.loot[id] or 0) + count
  end)
end

-- Boss loot is counted per boss on the run, separately from loot, so it doesn't matter whether this
-- comes before or after the CHAT_MSG_LOOT line for the same item.
local function onEncounterLoot(encounterID, itemID, _, quantity, playerName)
  -- Skip someone else's, in a group. Forever gives the looter as "Name Surname" ("Tester Stoneforge")
  -- where UnitName("player") is just "Tester"; strip a "-Realm" suffix too.
  local looter, me = (playerName or ""):gsub("%-.*$", ""), UnitName("player") or ""
  if looter ~= me and looter:sub(1, #me + 1) ~= me .. " " then return end
  if not current or not itemID then return end
  local boss = db().encounters[encounterID] or ("encounter " .. tostring(encounterID))
  recordLoot(itemID, function(run)
    run.bosses = run.bosses or {}
    run.bosses[boss] = run.bosses[boss] or {}
    run.bosses[boss][itemID] = (run.bosses[boss][itemID] or 0) + (tonumber(quantity) or 1)
  end)
end

-- Coin: every increase in your money while inside counts (looted coin, mostly). Decreases, such as
-- a repair, don't subtract, and sales at a merchant don't add. A last reading of 0 may be the
-- client not having the balance yet at login, so it's not used as a baseline.
local function onMoney()
  local now = GetMoney and GetMoney()
  if not now then return end
  if current and not atMerchant and lastMoney and lastMoney > 0 and now > lastMoney then
    current.coin = (current.coin or 0) + (now - lastMoney)
  end
  lastMoney = now
end

-- Each item's count in a run: from loot lines, or from boss loot when that's higher (a boss item
-- whose loot line was missed), so nothing is counted twice.
local function itemCounts(run)
  local counts = {}
  for id, n in pairs(run.loot or {}) do counts[id] = n end
  local boss = {}
  for _, loot in pairs(run.bosses or {}) do
    for id, n in pairs(loot) do boss[id] = (boss[id] or 0) + n end
  end
  for id, n in pairs(boss) do counts[id] = math.max(counts[id] or 0, n) end
  return counts
end

-- Vendor value of a run's loot, in copper, worked out when shown, and whether it's complete. An item
-- the client hasn't cached yet counts 0 this time; asking for it loads it for next time.
-- Items looked up that the client hadn't loaded yet; the table redraws when one of them loads.
local unloaded = {}

local function vendorValue(run)
  local total, complete = 0, true
  for id, n in pairs(itemCounts(run)) do
    local ok, price = pcall(function() return select(11, C_Item.GetItemInfo(id)) end)
    if ok and tonumber(price) then
      total = total + price * n
    else
      complete, unloaded[id] = false, true
    end
  end
  return total, complete
end

-- An item's name, or "item 4306" while the client hasn't cached it.
local function itemName(id)
  local ok, name = pcall(function() return (C_Item.GetItemInfo(id)) end)
  if ok and name then return name end
  unloaded[id] = true
  return "item " .. id
end

-- "3g 12s 40c", leaving out leading zero units.
local function money(copper)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  if g > 0 then return ("%dg %ds %dc"):format(g, s, c) end
  if s > 0 then return ("%ds %dc"):format(s, c) end
  return ("%dc"):format(c)
end

-- A run's item count, boss item count, and gold (coin plus vendor value) as text: "3g 12s 40c", with
-- a "+" when some items' prices aren't loaded yet, so it's at least that much. Also the gold in copper
-- and whether it's complete, for totals.
local function runStats(run)
  local items, fromBosses = 0, 0
  for _, n in pairs(itemCounts(run)) do items = items + n end
  for _, loot in pairs(run.bosses or {}) do
    for _, n in pairs(loot) do fromBosses = fromBosses + n end
  end
  local value, complete = vendorValue(run)
  local gold = (run.coin or 0) + value
  return items, fromBosses, money(gold) .. (complete and "" or "+"), gold, complete
end

-- Seconds spent inside a run over all its visits, this one included while inside, or nil for a run
-- saved before this was recorded.
local function duration(run)
  if run ~= current then return run.inside end
  return (run.inside or 0) + math.max(0, time() - enteredAt)
end

-- "Last run: Krol'dok Stronghold, 8:12, 34 items, 1 from bosses, worth 3g 12s 40c."
local function lastRun()
  local entries = db().entries
  local run = entries[#entries]
  if not run then return end
  local items, fromBosses, gold = runStats(run)
  local took = duration(run)
  return ("Last run: %s, %s%d items, %d from bosses, worth %s."):format(run.instance,
    took and clock(took) .. ", " or "", items, fromBosses, gold)
end

local function setFarm(arg)
  local d = db()
  if arg == "" then
    d.farm = nil
    out("Not farming anything.")
    return
  end
  -- The first item link, with its color code if it has one; any other text is ignored.
  local link = arg:match("|c[^|]*|Hitem:.-|h%[.-%]|h|r") or arg:match("|Hitem:.-|h%[.-%]|h")
  local id = link and tonumber(link:match("|Hitem:(%d+)"))
  if not id then
    out("Usage: /runs farm [item link] (shift-click the item), or /runs farm to stop.")
    return
  end
  d.farm = { itemID = id, link = link }
  -- Set inside a dungeon, the run you're in counts, unless it already counts for another target.
  if current and not current.farm then current.farm = id end
  out(("Farming %s. %s."):format(link, farmLine(d.farm)))
end

-- What /runs prints and the button's tooltip shows.
local function summary()
  local lines = { status(time()) .. "." }
  lines[#lines + 1] = lastRun()
  local farm = db().farm
  if farm then lines[#lines + 1] = farmLine(farm) .. "." end
  return lines
end

-- Run table: a movable window listing the farm target's runs, or the last runs when not farming,
-- with a totals row and the most looted items. Closed with its X or Escape.

local TABLE_ROWS = 15 -- rows shown, the latest; the totals and top loot cover every run listed
local LAST_RUNS = 10 -- runs listed when not farming
local COLUMNS = { -- header, width, alignment
  { "#", 24, "RIGHT" }, { "Time", 64, "LEFT" }, { "Dungeon", 170, "LEFT" }, { "Duration", 52, "RIGHT" },
  { "Items", 40, "RIGHT" },
  { "Boss loot", 56, "RIGHT" }, { "Gold", 90, "RIGHT" }, { "Target", 70, "RIGHT" },
}
local YELLOW = "|cffffd100"

local tableFrame

-- The runs the table lists, oldest first, and its title.
local function tableRuns()
  local d = db()
  local runs = {}
  if d.farm then
    for _, e in ipairs(d.entries) do
      if e.farm == d.farm.itemID then runs[#runs + 1] = e end
    end
    return runs, "Farming " .. d.farm.link
  end
  for i = math.max(1, #d.entries - LAST_RUNS + 1), #d.entries do runs[#runs + 1] = d.entries[i] end
  return runs, "Last runs"
end

-- "Top loot: Silk Cloth x110, Mageweave Cloth x30", the five items looted most.
local function topLoot(loot)
  local ids = {}
  for id in pairs(loot) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b) return loot[a] > loot[b] or (loot[a] == loot[b] and a < b) end)
  local parts = {}
  for i = 1, math.min(5, #ids) do parts[i] = ("%s x%d"):format(itemName(ids[i]), loot[ids[i]]) end
  return "Top loot: " .. (#parts > 0 and table.concat(parts, ", ") or "none")
end

-- The table's title, its rows of cells (the latest TABLE_ROWS runs, then totals) and the top loot line.
local function tableContent()
  local runs, title = tableRuns()
  local farm = db().farm
  local rows, loot = {}, {}
  local items, fromBosses, gold, complete, drops = 0, 0, 0, true, 0
  -- For gold per hour: only runs with a duration.
  local timed, timedGold, timedComplete = 0, 0, true
  for i, run in ipairs(runs) do
    local n, b, text, copper, ok = runStats(run)
    items, fromBosses, gold, complete = items + n, fromBosses + b, gold + copper, complete and ok
    local took = duration(run)
    if took then
      timed, timedGold, timedComplete = timed + took, timedGold + copper, timedComplete and ok
    end
    local got = farm and hasItem(run, farm.itemID)
    if got then drops = drops + 1 end
    for id, c in pairs(itemCounts(run)) do loot[id] = (loot[id] or 0) + c end
    if i > #runs - TABLE_ROWS then
      -- The weekday for the last week, the date before that.
      local when = date(time() - run.at < 6 * 86400 and "%a %H:%M" or "%d %b", run.at)
      rows[#rows + 1] = { i, when, run.instance, took and clock(took) or "", n, b, text, got and "yes" or "" }
    end
  end
  if #runs > TABLE_ROWS then title = ("%s (latest %d of %d shown)"):format(title, TABLE_ROWS, #runs) end
  local target = ""
  if farm and #runs > 0 then target = ("%d (%.1f%%)"):format(drops, 100 * drops / #runs) end
  rows[#rows + 1] = { "", "", ("Total, %d run%s"):format(#runs, #runs == 1 and "" or "s"),
    timed > 0 and clock(timed) or "", items,
    fromBosses, money(gold) .. (complete and "" or "+"), target }
  local notes = topLoot(loot)
  if timed >= 60 then -- less than a minute in, the rate means little
    notes = ("Gold per hour: %s%s\n%s"):format(money(math.floor(timedGold * HOUR / timed)),
      timedComplete and "" or "+", notes)
  end
  return title, rows, notes
end

local ROW_HEIGHT = 14
local TOP = 36 -- below the title bar

-- The font string for row r (1 is the header), column c. Made the first time a row is needed, then
-- reused. One per cell, single-line: a cell too long for its column is cut short with "...", and
-- can't push other rows out of line.
local function cell(r, c)
  local cells = tableFrame.cells
  cells[r] = cells[r] or {}
  local fs = cells[r][c]
  if not fs then
    fs = tableFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", tableFrame.x[c], -TOP - (r - 1) * ROW_HEIGHT)
    fs:SetWidth(COLUMNS[c][2])
    fs:SetJustifyH(COLUMNS[c][3])
    fs:SetWordWrap(false)
    cells[r][c] = fs
  end
  return fs
end

-- Fills the window: the header, the rows (the last one the totals), then the top loot line.
local function drawTable()
  local f = tableFrame
  unloaded = {}
  local title, rows, loot = tableContent()
  f.title:SetText(title)
  for c in ipairs(COLUMNS) do
    cell(1, c):SetText(YELLOW .. COLUMNS[c][1] .. "|r")
    for r, row in ipairs(rows) do
      local text = tostring(row[c])
      cell(r + 1, c):SetText(r == #rows and YELLOW .. text .. "|r" or text)
    end
  end
  for r = #rows + 2, #f.cells do -- rows left over from a longer list
    for c in ipairs(COLUMNS) do f.cells[r][c]:SetText("") end
  end
  f.rowCount = #rows + 1
  local bottom = TOP + f.rowCount * ROW_HEIGHT + 10
  f.loot:ClearAllPoints()
  f.loot:SetPoint("TOPLEFT", 16, -bottom)
  f.loot:SetText(loot)
  f:SetHeight(bottom + f.loot:GetStringHeight() + 16)
end

local function createTable()
  local f = CreateFrame("Frame", "ForeverRunTrackerTable", UIParent, "BasicFrameTemplateWithInset")
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  UISpecialFrames[#UISpecialFrames + 1] = "ForeverRunTrackerTable" -- Escape closes it
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOP", 0, -5)
  f.cells, f.x = {}, {}
  local x = 16
  for i, c in ipairs(COLUMNS) do
    f.x[i] = x
    x = x + c[2] + 8
  end
  f:SetWidth(x + 8)
  f.loot = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.loot:SetWidth(x - 16)
  f.loot:SetJustifyH("LEFT")
  f:Hide()
  return f
end

-- Redraws an open table half a second after the first of a burst of changes (an AoE loot, items
-- loading), so a burst costs one redraw.
local drawPending = false
local function requestDraw()
  if drawPending or not (tableFrame and tableFrame:IsShown()) then return end
  drawPending = true
  C_Timer.After(0.5, function()
    drawPending = false
    if tableFrame:IsShown() then drawTable() end
  end)
end

local function toggleTable()
  tableFrame = tableFrame or createTable()
  if tableFrame:IsShown() then
    tableFrame:Hide()
  else
    drawTable()
    tableFrame:Show()
  end
end

SLASH_FRT1 = "/runs"
SlashCmdList.FRT = function(msg)
  local cmd, arg = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "farm" then
    setFarm(arg)
    if tableFrame and tableFrame:IsShown() then drawTable() end
    return
  end
  if cmd == "table" then return toggleTable() end
  for _, line in ipairs(summary()) do out(line) end
end

-- Minimap button: left-click toggles the run table, shift-left-click prints /runs to chat,
-- right-click reloads (which writes the saved data to disk), drag moves it around the minimap edge.

local button

local function placeButton()
  local a = math.rad(db().minimap.angle)
  local r = Minimap:GetWidth() / 2 + 10
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function dragUpdate(self)
  -- OnDragStop can be skipped (the minimap hidden mid-drag): stop once the button is released.
  if not IsMouseButtonDown("LeftButton") then
    self:SetScript("OnUpdate", nil)
    return
  end
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  db().minimap.angle = math.deg(math.atan2(py / scale - my, px / scale - mx))
  placeButton()
end

local refreshing = false

local function drawTooltip()
  GameTooltip:ClearLines()
  GameTooltip:AddLine("Forever Run Tracker")
  for _, line in ipairs(summary()) do GameTooltip:AddLine(line, 1, 1, 1) end
  GameTooltip:AddLine("Left-click: run table. Shift-click: print to chat.", 0.6, 0.6, 0.6)
  GameTooltip:AddLine("Right-click: /reload (saves data). Drag: move.", 0.6, 0.6, 0.6)
  GameTooltip:Show()
end

-- Redraws the tooltip every second while it's shown for the button, so the next-slot countdown
-- stays current. It stops as soon as the tooltip is hidden (OnLeave, or anything else) or taken by
-- another frame, and never re-shows it. One loop at most; a local timer, nothing asks the server.
local function refresh()
  if not (GameTooltip:IsShown() and GameTooltip:IsOwned(button)) then
    refreshing = false
    return
  end
  drawTooltip()
  C_Timer.After(1, refresh)
end
local function createButton()
  local b = CreateFrame("Button", "ForeverRunTrackerMinimapButton", Minimap)
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(20, 20)
  bg:SetPoint("CENTER")
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\Spell_Fire_Fire") -- a campfire
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER")
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnClick", function(_, mouse)
    if mouse == "RightButton" then
      ReloadUI() -- allowed from a click
    elseif IsShiftKeyDown() then
      SlashCmdList.FRT("")
    else
      toggleTable()
    end
  end)
  b:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", dragUpdate) end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    drawTooltip()
    if not refreshing then
      refreshing = true
      C_Timer.After(1, refresh)
    end
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  button = b
  placeButton()
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "CHAT_MSG_SYSTEM", "CHAT_MSG_LOOT",
  "ENCOUNTER_START", "ENCOUNTER_END", "ENCOUNTER_LOOT_RECEIVED", "PLAYER_MONEY",
  "PLAYER_LEAVING_WORLD", "MERCHANT_SHOW", "MERCHANT_CLOSED", "GET_ITEM_INFO_RECEIVED" }) do
  pcall(events.RegisterEvent, events, e) -- an event this client lacks is skipped
end
events:SetScript("OnEvent", function(_, event, ...)
  if event == "PLAYER_LOGIN" then
    db()
    createButton()
  elseif event == "PLAYER_ENTERING_WORLD" then
    onEnteringWorld()
  elseif event == "CHAT_MSG_SYSTEM" then
    onSystemMessage((...))
  elseif event == "CHAT_MSG_LOOT" then
    onLoot((...))
  elseif event == "ENCOUNTER_START" or event == "ENCOUNTER_END" then
    local id, name = ...
    if id and name then db().encounters[id] = name end
  elseif event == "ENCOUNTER_LOOT_RECEIVED" then
    onEncounterLoot(...)
  elseif event == "PLAYER_MONEY" then
    onMoney()
  elseif event == "PLAYER_LEAVING_WORLD" then
    onLeavingWorld()
  elseif event == "MERCHANT_SHOW" or event == "MERCHANT_CLOSED" then
    atMerchant = event == "MERCHANT_SHOW"
  end
  -- Keep an open table current as runs and loot come in, and as item names and prices load.
  if event == "PLAYER_ENTERING_WORLD" or event == "CHAT_MSG_LOOT" or event == "ENCOUNTER_LOOT_RECEIVED"
    or event == "PLAYER_MONEY" then
    requestDraw()
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    -- Only an item the table is waiting on, and only once it has loaded: items load all the time
    -- (bags, the auction house), and one that never loads fails again on every lookup.
    local id, success = ...
    if success and unloaded[id] then requestDraw() end
  end
end)

-- Exposed for tests.
ForeverRunTracker = { patternFrom = patternFrom, parseLoot = parseLoot }
