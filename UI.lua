local _, ns = ...

--[[
  Window (/fs). Tabs:
    Mobs   every mob you looted: corpses, money, items and gathering per corpse, total per
           kill, and gold per hour at that zone's measured kill rate. Hover: its drops with
           their chance and value.
    Zones  farming time, kills per hour, gold per hour (loot valued when looted).
    Spots  hostile mobs with spawns in your current zone (QuestieDB): level range, spawn
           points, rough location, and your log's value per kill where you have one.
    Dungeons  every instance's expected boss loot per clear (ForeverDB's drop chances x item
           value, solo: you loot everything), per boss, and how much of it was measured in
           Forever. Hover: each boss and its most valuable drops.
  Click a column title to sort. Mouse wheel scrolls.
]]

local ROWS, ROW_H = 18, 18
local win, tabs, list, info
local infoSet -- a row builder wrote its own status line this refresh
local state = { tab = "mobs", sort = { mobs = { "hour", true }, zones = { "hour", true }, spots = { "spawns", true },
                                       dungeons = { "clear", true } } }

local COLUMNS = {
  mobs = {
    { "Mob", 170, "name" }, { "Lvl", 34, "level" }, { "Zone", 120, "zone" }, { "Corpses", 54, "looted" },
    { "Money", 70, "money" }, { "Items", 70, "items" }, { "Gather", 70, "gather" }, { "Per kill", 74, "total" },
    { "Gold/hour", 84, "hour" },
  },
  zones = {
    { "Zone", 200, "name" }, { "Farming time", 90, "seconds" }, { "Kills", 60, "kills" },
    { "Kills/hour", 80, "rate" }, { "Looted", 90, "value" }, { "Gold/hour", 90, "hour" },
  },
  dungeons = {
    { "Instance", 190, "name" }, { "Kind", 60, "kind" }, { "Levels", 60, "level" }, { "Bosses", 54, "bosses" },
    { "Per clear", 90, "clear" }, { "Per boss", 84, "boss" }, { "Measured", 70, "measured" },
  },
  spots = {
    { "Mob", 190, "name" }, { "Level", 60, "level" }, { "Spawns", 60, "spawns" }, { "Where", 80, "where" },
    { "Per kill", 80, "total" }, { "Gold/hour", 90, "hour" }, { "Logged", 70, "looted" },
  },
}

local function Text(parent, font, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  if justify then fs:SetJustifyH(justify) end
  return fs
end

local function Duration(s)
  s = math.floor(s or 0)
  if s >= 3600 then return ("%dh %02dm"):format(s / 3600, s % 3600 / 60) end
  return ("%dm %02ds"):format(s / 60, s % 60)
end

local function ItemName(id)
  local name, _, quality = (C_Item and C_Item.GetItemInfo or GetItemInfo)(id)
  if not name then return "item " .. id end
  local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
  return color and (color.hex .. name .. "|r") or name
end

-- Rows ------------------------------------------------------------------------------------
local function MobRows()
  local rows = {}
  for id, m in pairs(ns.db.mobs) do
    local v = ns:MobValue(m)
    if v then
      local rate = ns:ZoneRate(m.zone)
      local hour = rate and v.total * rate
      local lines = { ("%d kills, %d corpses looted, %d gathered"):format(m.kills, m.looted, m.gathered),
                      "Money per corpse: " .. ns.Money(v.money) }
      local drops = {}
      for item, count in pairs(m.items) do drops[#drops + 1] = { item, count, false } end
      for item, count in pairs(m.gather) do drops[#drops + 1] = { item, count, true } end
      table.sort(drops, function(a, b)
        return (ns:ItemValue(a[1]) or 0) * a[2] > (ns:ItemValue(b[1]) or 0) * b[2]
      end)
      for i, d in ipairs(drops) do
        if i > 14 then lines[#lines + 1] = ("... and %d more"):format(#drops - 14) break end
        local per = d[3] and m.gathered or m.looted
        local value, via = ns:ItemValue(d[1])
        lines[#lines + 1] = ("%s%s: %d (%.1f per %s)  %s each%s"):format(d[3] and "[gather] " or "",
          ItemName(d[1]), d[2], d[2] / math.max(per, 1), d[3] and "gathering" or "corpse",
          value and ns.Money(value) or "?", via and (" |cffaaaaaa(" .. via .. ")|r") or "")
      end
      if rate then
        lines[#lines + 1] = ("%s: %.0f kills per hour measured"):format(m.zone, rate)
      else
        lines[#lines + 1] = "Gold per hour needs a few minutes of farming in its zone."
      end
      rows[#rows + 1] = {
        tip = m.name or ("NPC " .. id), lines = lines,
        sort = { name = m.name or "", level = m.level or 0, zone = m.zone or "", looted = m.looted, money = v.money,
                 items = v.items, gather = v.gather or 0, total = v.total, hour = hour or -1 },
        cells = { m.name or ("NPC " .. id), m.level or "?", m.zone or "?", m.looted, ns.Money(v.money),
                  ns.Money(v.items) .. (v.unknown > 0 and " |cffaaaaaa+?|r" or ""),
                  v.gather and ns.Money(v.gather) or "-", ns.Money(v.total), hour and ns.Money(hour) or "-" },
      }
    end
  end
  return rows
end

local function ZoneRows()
  local rows = {}
  for name, z in pairs(ns.db.zones) do
    local rate = ns:ZoneRate(name)
    local hour = z.seconds >= 120 and z.value * 3600 / z.seconds or nil
    local kills = math.max(z.kills or 0, z.corpses or 0)
    rows[#rows + 1] = {
      tip = name, lines = { ("%d kills, %d corpses looted in %s of farming"):format(z.kills or 0, z.corpses or 0, Duration(z.seconds)),
                            ("Pauses over %d minutes between kills don't count."):format(ns.GAP / 60) },
      sort = { name = name, seconds = z.seconds, kills = kills, rate = rate or -1, value = z.value, hour = hour or -1 },
      cells = { name, Duration(z.seconds), kills, rate and ("%.0f"):format(rate) or "-", ns.Money(z.value),
                hour and ns.Money(hour) or "-" },
    }
  end
  return rows
end

local function SpotRows()
  infoSet = true
  if not ns:QuestieAvailable() then
    info:SetText("QuestieDB isn't loaded: Spots needs it for spawn data.")
    return {}
  end
  local zone = GetRealZoneText()
  local spots, why = ns:ZoneSpots(zone, function() ns:Changed() end)
  if not spots then
    info:SetText(why == "building" and ("Reading QuestieDB for " .. zone .. "...") or why)
    return {}
  end
  local level = UnitLevel("player")
  local rate = ns:ZoneRate(zone)
  local rows = {}
  for _, s in ipairs(spots) do
    if s.maxLevel >= level - 6 and s.minLevel <= level + 3 then
      local m = ns.db.mobs[s.id]
      local v = ns:MobValue(m)
      local hour = v and rate and v.total * rate
      local lvl = s.minLevel == s.maxLevel and tostring(s.minLevel) or (s.minLevel .. "-" .. s.maxLevel)
      rows[#rows + 1] = {
        tip = s.name, lines = {
          ("%d spawn points in %s, centred around %.0f, %.0f"):format(s.spawns, zone, s.x, s.y),
          s.rank > 0 and "|cffff8040Elite or rare|r" or nil,
          v and ("Your log: %s per kill over %d corpses"):format(ns.Money(v.total), m.looted) or "Not in your log yet.",
        },
        sort = { name = s.name, level = s.minLevel, spawns = s.spawns, where = s.x, total = v and v.total or -1,
                 hour = hour or -1, looted = m and m.looted or 0 },
        cells = { (s.rank > 0 and "|cffff8040" or "") .. s.name .. (s.rank > 0 and "|r" or ""), lvl, s.spawns,
                  ("%.0f, %.0f"):format(s.x, s.y), v and ns.Money(v.total) or "?", hour and ns.Money(hour) or "-",
                  m and m.looted or 0 },
      }
    end
  end
  info:SetText(("%s: %d hostile mobs near your level (QuestieDB)%s"):format(zone, #rows,
    rate and (", %.0f kills/hour measured here"):format(rate) or ""))
  return rows
end

local function DungeonRows()
  infoSet = true
  if not ns.FDB then
    info:SetText("ForeverData.lua isn't loaded: run tools/import_foreverdb.py.")
    return {}
  end
  local rows = {}
  for _, inst in ipairs(ns.FDB.instances) do
    local clear, measured, n, lines = 0, 0, 0, {}
    for i, boss in ipairs(inst.bosses) do
      local value, entries, share = ns:BossValue(boss)
      clear, measured, n = clear + value, measured + share, n + 1
      local top = {}
      for k = 1, math.min(3, #entries) do
        local e = entries[k]
        top[k] = ("%s %.1f%%"):format(ItemName(e[1]), e[2])
      end
      lines[#lines + 1] = ("%d. %s: %s%s"):format(i, boss.name, ns.Money(value),
        #top > 0 and ("  |cffaaaaaa(" .. table.concat(top, ", ") .. ")|r") or "")
    end
    local lo = tonumber((inst.lv or ""):match("^(%d+)")) or 0
    lines[#lines + 1] = "Solo clear, you loot everything; item values as on the Mobs tab. Trash not included."
    rows[#rows + 1] = {
      tip = inst.name, lines = lines,
      sort = { name = inst.name, kind = inst.kind, level = lo, bosses = n, clear = clear, boss = n > 0 and clear / n or 0,
               measured = n > 0 and measured / n or 0 },
      cells = { inst.name, inst.kind, inst.lv or "?", n, ns.Money(clear), ns.Money(n > 0 and clear / n or 0),
                ("%d%%"):format(n > 0 and measured / n * 100 + 0.5 or 0) },
    }
  end
  local region, ruleset, side = ns:MarketKey()
  info:SetText(("Boss loot: ForeverDB (%s). Market: %s %s|%s (%s). Data from ForeverDB.net"):format(
    ns.FDB.built or "?", region, ruleset, side, (ns:MarketDate() or "?"):sub(1, 10)))
  return rows
end

-- Table -----------------------------------------------------------------------------------
local function BuildList(parent)
  local t = CreateFrame("Frame", nil, parent)
  t:SetPoint("TOPLEFT", 12, -56)
  t:SetPoint("BOTTOMRIGHT", -12, 30)
  t.heads, t.rows, t.data, t.offset = {}, {}, {}, 0
  for i = 1, 9 do
    local h = CreateFrame("Button", nil, t)
    h:SetHeight(ROW_H)
    h.text = Text(h, "GameFontNormalSmall")
    h.text:SetAllPoints()
    h:SetScript("OnClick", function(self)
      local s = state.sort[state.tab]
      if s[1] == self.key then s[2] = not s[2] else s[1], s[2] = self.key, self.key ~= "name" end
      ns:Refresh()
    end)
    h:SetHighlightTexture("Interface\\Buttons\\UI-Listbox-Highlight2", "ADD")
    t.heads[i] = h
  end
  for r = 1, ROWS do
    local row = CreateFrame("Button", nil, t)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -r * ROW_H)
    row:SetPoint("RIGHT")
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    row.cells = {}
    for i = 1, 9 do row.cells[i] = Text(row) end
    row:SetScript("OnEnter", function(self)
      if not self.item then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(self.item.tip)
      local lines = self.item.lines
      for i = 1, table.maxn(lines) do -- optional lines may be nil
        if lines[i] then GameTooltip:AddLine(lines[i], 1, 1, 1, true) end
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    t.rows[r] = row
  end
  t:EnableMouseWheel(true)
  t:SetScript("OnMouseWheel", function(self, delta)
    self.offset = math.max(0, math.min(self.offset - delta * 3, #self.data - ROWS))
    ns:Refresh(true)
  end)
  return t
end

local function Layout(cols)
  local x = 0
  for i, h in ipairs(list.heads) do
    local c = cols[i]
    h:SetShown(c ~= nil)
    if c then
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", x, 0)
      h:SetWidth(c[2])
      h.key = c[3]
      h.text:SetText(c[1])
      h.text:SetJustifyH(i == 1 and "LEFT" or "RIGHT")
      for _, row in ipairs(list.rows) do
        local fs = row.cells[i]
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", x + 2, 0)
        fs:SetWidth(c[2] - 6)
        fs:SetJustifyH(i == 1 and "LEFT" or "RIGHT")
        fs:SetWordWrap(false)
      end
      x = x + c[2]
    else
      for _, row in ipairs(list.rows) do row.cells[i]:SetText("") end
    end
  end
end

function ns:Refresh(scrollOnly)
  if not win or not win:IsShown() then return end
  self.dirty = false
  local cols = COLUMNS[state.tab]
  if not scrollOnly then
    info:SetText("")
    infoSet = false
    Layout(cols)
    local rows = state.tab == "mobs" and MobRows() or state.tab == "zones" and ZoneRows()
      or state.tab == "dungeons" and DungeonRows() or SpotRows()
    local key, desc = state.sort[state.tab][1], state.sort[state.tab][2]
    table.sort(rows, function(a, b)
      local x, y = a.sort[key], b.sort[key]
      if x == y then return tostring(a.sort.name) < tostring(b.sort.name) end
      if desc then return x > y end
      return x < y
    end)
    list.data = rows
    list.offset = math.max(0, math.min(list.offset, #rows - ROWS))
    if not infoSet then
      info:SetText(#rows == 0 and (state.tab == "mobs" and "Nothing logged yet: kill and loot something." or "Nothing yet.")
        or ("%d rows%s"):format(#rows, #rows > ROWS and " (mouse wheel scrolls)" or ""))
    end
  end
  for r, row in ipairs(list.rows) do
    local item = list.data[r + list.offset]
    row.item = item
    row:SetShown(item ~= nil)
    if item then
      for i = 1, #cols do row.cells[i]:SetText(item.cells[i] ~= nil and tostring(item.cells[i]) or "") end
    end
  end
  for name, b in pairs(tabs) do
    if name == state.tab then b:LockHighlight() else b:UnlockHighlight() end
  end
end

local function Build()
  win = CreateFrame("Frame", "FarmScoutFrame", UIParent, "BackdropTemplate")
  win:SetSize(780, 460)
  win:SetPoint("CENTER")
  win:SetFrameStrata("HIGH")
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  win:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
  table.insert(UISpecialFrames, "FarmScoutFrame")
  local title = Text(win, "GameFontNormal")
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText("FarmScout")
  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -2, -2)
  tabs = {}
  local prev
  for _, t in ipairs({ { "mobs", "Mobs" }, { "zones", "Zones" }, { "spots", "Spots (this zone)" }, { "dungeons", "Dungeons" } }) do
    local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    b:SetSize(t[1] == "spots" and 130 or 90, 22)
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 12, -28) end
    b:SetText(t[2])
    b:SetScript("OnClick", function() state.tab = t[1]; list.offset = 0; ns:Refresh() end)
    tabs[t[1]], prev = b, b
  end
  list = BuildList(win)
  info = Text(win, "GameFontDisableSmall", "LEFT")
  info:SetPoint("BOTTOMLEFT", 14, 12)
  info:SetPoint("RIGHT", -14, 0)
  local elapsed = 0
  win:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed > 1 and ns.dirty then
      elapsed = 0
      ns:Refresh()
    end
  end)
  win:SetScript("OnShow", function() ns:Refresh() end)
end

function ns:ToggleWindow()
  if not win then Build() end
  win:SetShown(not win:IsShown())
end
