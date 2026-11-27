local _, ns = ...

--[[
  Window (/fs). Tabs, each a list you can click into (Back returns):
    Session   your farming sessions: start / pause / stop, and every session with its time,
              kills, nodes, other sources, money, items, total and gold per hour.
              -> a session: each source (mob, node, chest, fishing...) with what it gave,
                 or (Items) every item obtained.
    Mobs      every mob, node and chest in your log or the shared logs: per kill or opening.
    Zones     every zone with hostile mobs (QuestieDB) or loot logged: average mob level (the default sort), advised level range, mobs, how
              many have drop data, best and average value per kill, confidence.
              -> a zone: its mobs (camp size, where, value per kill, confidence), nodes,
                 chests and fishing logged there.
    Dungeons  every instance's expected boss loot per clear (solo, you loot everything).
              -> an instance: its bosses and other mobs.
    Any mob   -> its loot table: what FarmScout users saw (you + shared), ForeverDB's chance
              and sample, the check between them, the chance used, value and per kill.
  Click a column title to sort; mouse wheel scrolls; shift-click an item links it.
]]

local ROWS, ROW_H = 18, 18
local win, tabs, list, info, crumb
local tools = {} -- toolbar buttons, right-most first
local state = { tab = "session", stacks = { session = {}, mobs = {}, zones = {}, dungeons = {} }, sort = {} }
local TAB_VIEW = { session = "sessions", mobs = "mobs", zones = "zones", dungeons = "dungeons" }
local TAB_TITLE = { session = "Sessions", mobs = "Mobs", zones = "Zones", dungeons = "Dungeons" }

local function Text(parent, font, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  if justify then fs:SetJustifyH(justify) end
  return fs
end

local Money, Duration = ns.Money, ns.Duration
local GREY = "|cffaaaaaa"

local function ItemName(id)
  local name, _, quality = (C_Item and C_Item.GetItemInfo or GetItemInfo)(id)
  if not name then return "item " .. id end
  local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
  return color and (color.hex .. name .. "|r") or name
end

local function Plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function Pct(x) return x and ("%.1f%%"):format(x * 100) or "-" end

-- Pages ---------------------------------------------------------------------------------------
local function Stack() return state.stacks[state.tab] end
local function Page()
  local stack = Stack()
  return stack[#stack] or { view = TAB_VIEW[state.tab], title = TAB_TITLE[state.tab] }
end

local function Open(page)
  local stack = Stack()
  stack[#stack + 1] = page
  list.offset = 0
  ns:Refresh()
end

local function Back()
  local stack = Stack()
  stack[#stack] = nil
  list.offset = 0
  ns:Refresh()
end

local function OpenMob(id, name)
  Open({ view = "mob", id = id, name = name, title = ns:MobName(id, name) })
end

local function OpenObject(id)
  Open({ view = "object", id = id, title = ns:ObjectName(id) })
end

local function ObjectConfidence(opened)
  local level = opened >= 100 and "high" or opened >= 30 and "medium" or opened > 0 and "low" or "none"
  return ns.CONF_COLOR[level] .. level .. "|r " .. GREY .. opened .. "+0|r", ({ none = 0, low = 1, medium = 2, high = 3 })[level]
end

local CONF_HELP = "Confidence: corpses behind the numbers, logged (you + shared) + ForeverDB's sample; "
  .. "low < 30, medium < 100, high 100+; changed = a drop chance contradicts ForeverDB's (Stats.lua). "
  .. "\"c\": only Classic or merged 1.12 estimates (may differ in Forever). Money: logs + Drop Tables' "
  .. "Forever counts (via forever-db)."

-- Views ---------------------------------------------------------------------------------------
-- Each: columns { title, width, sort key }, sort = default, rows(page) -> rows, info text;
-- tools(page) -> toolbar buttons { label, function }.
local VIEWS = {}

-- Sessions ------------------------------------------------------------------------------------
local KIND_TEXT = { corpse = "kill", gather = "gathering", pickpocket = "pickpocket", node = "node", chest = "chest",
                    fishing = "fishing", container = "container", other = "other" }

local function SessionTools()
  local s = ns.ActiveSession()
  if not s then return { { "Start session", function() ns:SessionStart() end } } end
  return { { s.resumedAt and "Pause" or "Resume", function() ns:SessionPause() end },
           { "Stop", function() ns:SessionStop() end } }
end

local function SessionSummary(s)
  local money, items, total = ns:SessionValue(s)
  local rate = ns:SessionRate(s)
  return ("%s, %d kills, %d nodes: %s money + %s items = %s%s"):format(Duration(ns:SessionElapsed(s)),
    ns:SessionKills(s), s.counts.node or 0, Money(money), Money(items), Money(total),
    rate and ("  |cffffd700%s per hour|r"):format(Money(rate)) or "")
end

VIEWS.sessions = {
  columns = {
    { "Started", 112, "start" }, { "Zone", 130, "zone" }, { "Time", 60, "time" }, { "Kills", 44, "kills" },
    { "Nodes", 44, "nodes" }, { "Other", 48, "other" }, { "Money", 70, "money" }, { "Items", 70, "items" },
    { "Total", 76, "total" }, { "Gold/hour", 80, "rate" },
  },
  sort = { "start", true },
  tools = SessionTools,
  rows = function()
    local rows = {}
    local active = ns.ActiveSession()
    for i, s in ipairs(ns.db.sessions) do
      local money, items, total, unknown = ns:SessionValue(s)
      local rate = ns:SessionRate(s)
      local c = s.counts or {}
      local other = (c.chest or 0) + (c.fishing or 0) + (c.container or 0) + (c.pickpocket or 0) + (c.other or 0)
      local status = s == active and (s.resumedAt and " |cff40ff40running|r" or " |cffffd040paused|r") or ""
      local zone = ns:SessionZone(s) or "-"
      local kills = ns:SessionKills(s)
      rows[#rows + 1] = {
        tip = date("%d %b %Y %H:%M", s.start) .. status,
        lines = {
          zone ~= "-" and ("Mostly in %s"):format(zone) or nil,
          ("Kills %d (corpses looted %d, skinned/gathered %d, pickpocketed %d)"):format(kills,
            c.corpse or 0, c.gather or 0, c.pickpocket or 0),
          ("Nodes %d, chests %d, fishing %d, containers %d, other loot %d"):format(c.node or 0, c.chest or 0,
            c.fishing or 0, c.container or 0, c.other or 0),
          ("Money %s, items %s (today's prices)%s"):format(Money(money), Money(items),
            unknown > 0 and (", %d without a price"):format(unknown) or ""),
          s.valueAtStop and ("Worth %s when it was stopped"):format(Money(s.valueAtStop)) or nil,
          "Click for its sources and items.",
        },
        sort = { name = s.start, start = s.start, zone = zone, time = ns:SessionElapsed(s), kills = kills,
                 nodes = c.node or 0, other = other, money = money, items = items, total = total, rate = rate or -1 },
        cells = { date("%d %b %H:%M", s.start) .. status, zone, Duration(ns:SessionElapsed(s)), kills,
                  c.node or 0, other, Money(money), Money(items) .. (unknown > 0 and (GREY .. " +?|r") or ""),
                  Money(total), rate and Money(rate) or "-" },
        open = function() Open({ view = "session", index = i, title = date("%d %b %H:%M", s.start) }) end,
      }
    end
    local text = active and ("Session: " .. SessionSummary(active))
      or (#rows == 0 and "No sessions yet: click Start session (or /fs start), farm, then Stop."
        or ("%d sessions. Start a new one to measure a route."):format(#rows))
    return rows, text
  end,
}

local function SourceName(src)
  if src.kind == "corpse" or src.kind == "gather" or src.kind == "pickpocket" then return ns:MobName(src.id) end
  if src.kind == "node" or src.kind == "chest" then return ns:ObjectName(src.id, src.name) end
  if src.kind == "fishing" then return "Fishing" end
  if src.kind == "container" then return "Items opened from your bags" end
  return "Loot without a source"
end

local function SessionPageTools(page)
  local t = { { "Back", Back }, { page.items and "Sources" or "Items", function()
    page.items = not page.items
    list.offset = 0
    ns:Refresh()
  end } }
  local s = ns.db.sessions[page.index]
  if s and s == ns.ActiveSession() then
    for _, b in ipairs(SessionTools()) do t[#t + 1] = b end
  elseif s then
    t[#t + 1] = { "Delete", function()
      local dialog = StaticPopup_Show("FARMSCOUT_DELETE_SESSION", date("%d %b %H:%M", s.start))
      if dialog then dialog.data = page.index end
    end }
  end
  return t
end

VIEWS.session = {
  columns = {
    { "Source", 200, "name" }, { "Kind", 76, "kind" }, { "Count", 54, "count" }, { "Money", 80, "money" },
    { "Items", 80, "items" }, { "Total", 84, "total" }, { "Per each", 80, "each" }, { "Share", 60, "share" },
  },
  sort = { "total", true },
  tools = SessionPageTools,
  rows = function(page)
    local s = ns.db.sessions[page.index]
    if not s then return {}, "This session was deleted." end
    local _, _, sessionTotal = ns:SessionValue(s)
    local rows = {}
    for _, src in pairs(s.sources) do
      local total, items, unknown = ns:SourceValue(src)
      local name = SourceName(src)
      local lines, drops = {}, {}
      for item, q in pairs(src.items) do drops[#drops + 1] = { item, q, (ns:ItemValue(item) or 0) * q } end
      table.sort(drops, function(a, b) return a[3] > b[3] end)
      if src.money > 0 then lines[#lines + 1] = "Money: " .. Money(src.money) end
      for k, d in ipairs(drops) do
        if k > 14 then lines[#lines + 1] = ("... and %d more"):format(#drops - 14) break end
        lines[#lines + 1] = ("%s x%d  %s"):format(ItemName(d[1]), d[2], Money(d[3]))
      end
      local opens = src.kind == "node" or src.kind == "chest"
      local open
      if src.id then
        open = opens and function() OpenObject(src.id) end or function() OpenMob(src.id) end
        lines[#lines + 1] = "Click for its loot table."
      end
      local each = src.count > 0 and total / src.count or 0
      local share = sessionTotal > 0 and total / sessionTotal or 0
      rows[#rows + 1] = {
        tip = name, lines = lines,
        sort = { name = name, kind = src.kind, count = src.count, money = src.money, items = items, total = total,
                 each = each, share = share },
        cells = { name, KIND_TEXT[src.kind] or src.kind, src.count, Money(src.money),
                  Money(items) .. (unknown > 0 and (GREY .. " +?|r") or ""), Money(total), Money(each), Pct(share) },
        open = open,
      }
    end
    return rows, SessionSummary(s)
  end,
}

VIEWS.sessionItems = {
  columns = {
    { "Item", 240, "name" }, { "Qty", 60, "qty" }, { "Each", 90, "each" }, { "Total", 90, "total" },
    { "Share", 60, "share" }, { "Valued by", 140, "via" },
  },
  sort = { "total", true },
  tools = SessionPageTools,
  rows = function(page)
    local s = ns.db.sessions[page.index]
    if not s then return {}, "This session was deleted." end
    local _, _, sessionTotal = ns:SessionValue(s)
    local rows = {}
    for item, q in pairs(s.items) do
      local each, via = ns:ItemValue(item)
      local total = (each or 0) * q
      local share = sessionTotal > 0 and total / sessionTotal or 0
      rows[#rows + 1] = {
        itemID = item, tip = ItemName(item), lines = {},
        sort = { name = Plain(ItemName(item)), qty = q, each = each or -1, total = total, share = share, via = via or "" },
        cells = { ItemName(item), q, each and Money(each) or "?", Money(total), Pct(share), via or "no price" },
      }
    end
    return rows, SessionSummary(s) .. ("   (money, not listed: %s)"):format(Money(s.money))
  end,
}

-- Mobs ----------------------------------------------------------------------------------------
VIEWS.mobs = {
  columns = {
    { "Mob", 170, "name" }, { "Lvl", 34, "level" }, { "You", 44, "mine" }, { "Others", 50, "others" },
    { "Money", 70, "money" }, { "Items", 70, "items" }, { "Gather", 64, "gather" }, { "Per kill", 76, "total" },
    { "Confidence", 90, "conf" }, { "Check", 80, "check" },
  },
  sort = { "total", true },
  rows = function()
    local rows = {}
    for id in pairs(ns:ObservedIds()) do
      local o = ns:Observed(id)
      local v = o and ns:MobValue(id, o.name)
      if v then
        local name = ns:MobName(id, o.name)
        local conf = ns:Confidence(id, o.name)
        local check = conf.changed > 0 and ("|cffff4040%d changed|r"):format(conf.changed)
          or conf.doubtful > 0 and ("|cffffa040%d doubtful|r"):format(conf.doubtful) or (GREY .. "-|r")
        rows[#rows + 1] = {
          tip = name,
          lines = { ("%d corpses looted (%d by you, %d by %d other%s), %d gathered"):format(o.looted, o.mine, o.others,
                      o.contributors, o.contributors == 1 and "" or "s", o.gathered),
                    o.zone and ("Zone: " .. o.zone) or nil, CONF_HELP, "Click for its loot table." },
          sort = { name = name, level = o.level or 0, mine = o.mine, others = o.others, money = v.money or 0,
                   items = v.items, gather = v.gather or 0, total = v.total, conf = conf.rank * 1e6 + conf.logged + conf.db,
                   check = conf.changed * 1000 + conf.doubtful },
          cells = { name, o.level or "?", o.mine, o.others, Money(v.money),
                    Money(v.items) .. (v.unknown > 0 and (GREY .. " +?|r") or ""), v.gather and Money(v.gather) or "-",
                    Money(v.total), conf.text, check },
          open = function() OpenMob(id, o.name) end,
        }
      end
    end
    for id in pairs(ns:ObservedObjectIds()) do
      local o = ns:ObservedObject(id)
      local v = ns:ObjectValue(id)
      if o and v then
        local plain = ns:ObjectName(id, o.name)
        local confText, rank = ObjectConfidence(o.opened)
        rows[#rows + 1] = {
          tip = plain, lines = { ("%s, opened %d times (%d by you)"):format(o.kind or "chest", o.opened, o.mine),
                                 o.zone and ("Zone: " .. o.zone) or nil, "Values are per opening.", "Click for its loot table." },
          sort = { name = plain, level = 0, mine = o.mine, others = o.others, money = v.money,
                   items = v.items, gather = 0, total = v.total, conf = rank * 1e6 + o.opened, check = 0 },
          cells = { ("|cff80c0ff[%s]|r %s"):format(o.kind or "chest", plain), "-", o.mine, o.others, Money(v.money),
                    Money(v.items), "-", Money(v.total), confText, GREY .. "-|r" },
          open = function() OpenObject(id) end,
        }
      end
    end
    return rows, #rows == 0 and "Nothing logged yet: kill and loot something." or nil
  end,
}

-- Zones ---------------------------------------------------------------------------------------
local function InstanceNames()
  local names = {}
  for _, inst in ipairs(ns.FDB and ns.FDB.instances or {}) do names[inst.name] = inst end
  return names
end

-- Every mob of a zone (QuestieDB's, plus logged ones it doesn't place there), with its value
-- and confidence, and the zone's summary. Cached until the data changes.
local zoneCache, zoneGen = {}, -1
local function ZoneMobs(name, area)
  if zoneGen ~= ns.changeGen then wipe(zoneCache) zoneGen = ns.changeGen end
  local key = name or area
  if zoneCache[key] then return zoneCache[key] end
  local idx = ns:ZoneIndex()
  local z = idx and (area and idx.zones[area] or (name and ns:ZoneByName(name)))
  local mobs, listed = {}, {}
  for _, s in ipairs(z and z.mobs or {}) do
    if not listed[s.id] then
      listed[s.id] = true
      mobs[#mobs + 1] = { id = s.id, name = s.name, minLevel = s.minLevel, maxLevel = s.maxLevel, rank = s.rank,
                          spawns = s.spawns, x = s.x, y = s.y }
    end
  end
  local zoneName = name or (z and z.name)
  for id in pairs(ns:ObservedIds()) do
    local o = ns:Observed(id)
    if o and o.zone == zoneName and not listed[id] then
      listed[id] = true
      mobs[#mobs + 1] = { id = id, name = ns:MobName(id, o.name), minLevel = o.level or 0, maxLevel = o.level or 0,
                          rank = 0, spawns = 0 }
    end
  end
  local summary = { mobs = mobs, withData = 0, logged = 0, best = nil, sum = 0, high = 0, medium = 0, low = 0, changed = 0 }
  -- Levels: normal (not elite or rare) mobs with a known level and 3+ spawn points there (fewer:
  -- rares, NPCs at the zone's edge; used only when a zone has nothing else), weighted by spawn
  -- points, so a zone's guards, elites and stray high-level mobs don't stretch it. Average level,
  -- and the advised range: from the 15th percentile of their lowest levels to the 85th of their
  -- highest (checked against zone guides: Ashenvale 20-30, The Barrens 12-26).
  -- Level-1 mobs are critters (deer, rabbits...) outside starting zones: left out where the zone
  -- has mobs of level 5 or more.
  local levels, weight, highest = {}, 0, 0
  for _, m in ipairs(mobs) do
    if m.rank == 0 then highest = math.max(highest, m.maxLevel, m.minLevel) end
  end
  for _, minSpawns in ipairs({ 3, 0 }) do
    for _, m in ipairs(mobs) do
      local lo = m.minLevel > 0 and m.minLevel or m.maxLevel
      local hi = m.maxLevel > 0 and m.maxLevel or m.minLevel
      if m.rank == 0 and lo > 0 and m.spawns >= minSpawns and not (hi <= 1 and highest >= 5) then
        local w = math.max(m.spawns, 1)
        levels[#levels + 1] = { lo = lo, hi = hi, w = w }
        weight = weight + w
      end
    end
    if weight > 0 then break end
  end
  if weight > 0 then
    local sum = 0
    for _, l in ipairs(levels) do sum = sum + (l.lo + l.hi) / 2 * l.w end
    summary.avgLevel = sum / weight
    local function Percentile(key, q)
      table.sort(levels, function(a, b) return a[key] < b[key] end)
      local acc = 0
      for _, l in ipairs(levels) do
        acc = acc + l.w
        if acc >= q * weight then return l[key] end
      end
      return levels[#levels][key]
    end
    summary.minLevel, summary.maxLevel = Percentile("lo", 0.15), Percentile("hi", 0.85)
  end
  for _, m in ipairs(mobs) do
    m.value = ns:MobValue(m.id, m.name)
    m.conf = ns:Confidence(m.id, m.name)
    if m.value then
      summary.withData = summary.withData + 1
      summary.sum = summary.sum + m.value.total
      if not summary.best or m.value.total > summary.best.value.total then summary.best = m end
    end
    summary.logged = summary.logged + m.conf.logged
    if summary[m.conf.level] then summary[m.conf.level] = summary[m.conf.level] + 1 end
  end
  zoneCache[key] = summary
  return summary
end

local function ConfCounts(s)
  local parts = {}
  if s.high > 0 then parts[#parts + 1] = ns.CONF_COLOR.high .. s.high .. " high|r" end
  if s.medium > 0 then parts[#parts + 1] = ns.CONF_COLOR.medium .. s.medium .. " med|r" end
  if s.low > 0 then parts[#parts + 1] = ns.CONF_COLOR.low .. s.low .. " low|r" end
  if s.changed > 0 then parts[#parts + 1] = ns.CONF_COLOR.changed .. s.changed .. " chg|r" end
  return #parts > 0 and table.concat(parts, " ") or (GREY .. "no data|r")
end

local function LevelText(lo, hi)
  if not lo or lo == 0 then return "?" end
  return (lo == hi or not hi) and tostring(lo) or (lo .. "-" .. hi)
end

local function OpenZone(name, area)
  Open({ view = "zone", name = name, area = area, title = name })
end

VIEWS.zones = {
  columns = {
    { "Zone", 160, "name" }, { "Avg lvl", 50, "avgLevel" }, { "Advised", 60, "level" }, { "Mobs", 44, "mobs" },
    { "With data", 64, "withData" }, { "Logged", 54, "logged" }, { "Best per kill", 86, "best" },
    { "Avg per kill", 86, "avg" }, { "Confidence", 130, "conf" },
  },
  sort = { "avgLevel", false },
  tools = function()
    return { { "Current zone", function() OpenZone(GetRealZoneText()) end } }
  end,
  rows = function()
    local idx = ns:ZoneIndex(function() ns:Changed() end)
    if not idx and ns:QuestieAvailable() then return {}, "Reading QuestieDB's spawns..." end
    local instances = InstanceNames()
    local zones = {}
    for area, z in pairs(idx and idx.zones or {}) do
      if not instances[z.name] and zones[z.name] == nil then zones[z.name] = area end
    end
    for id in pairs(ns:ObservedIds()) do
      local o = ns:Observed(id)
      if o and o.zone and not instances[o.zone] and zones[o.zone] == nil then zones[o.zone] = false end
    end
    local rows = {}
    for name, area in pairs(zones) do
      local s = ZoneMobs(name, area or nil)
      local avg = s.withData > 0 and s.sum / s.withData or nil
      rows[#rows + 1] = {
        tip = name,
        lines = { ("%d hostile mobs%s, %d with drop data, %d corpses logged"):format(#s.mobs,
                    area and " (QuestieDB)" or "", s.withData, s.logged),
                  s.avgLevel and ("Average mob level %.1f; advised %s (the middle 70%% of normal mobs, by spawn points)"):format(
                    s.avgLevel, LevelText(s.minLevel, s.maxLevel)) or nil,
                  s.best and ("Best: %s, %s per kill"):format(s.best.name, Money(s.best.value.total)) or nil,
                  CONF_HELP, "Click for its mobs." },
        sort = { name = name, avgLevel = s.avgLevel or 999, level = s.minLevel or 999, mobs = #s.mobs,
                 withData = s.withData, logged = s.logged,
                 best = s.best and s.best.value.total or -1, avg = avg or -1,
                 conf = s.high * 1e4 + s.medium * 100 + s.low },
        cells = { name, s.avgLevel and ("%.1f"):format(s.avgLevel) or "?", LevelText(s.minLevel, s.maxLevel), #s.mobs,
                  s.withData, s.logged,
                  s.best and Money(s.best.value.total) or "-", avg and Money(avg) or "-", ConfCounts(s) },
        open = function() OpenZone(name, area or nil) end,
      }
    end
    return rows, not ns:QuestieAvailable() and "QuestieDB isn't loaded: only zones with logged loot are listed." or nil
  end,
}

-- A mob row for a zone or instance page.
local function MobRow(m)
  local v, conf = m.value, m.conf
  local name = (m.rank > 0 and "|cffff8040" or "") .. m.name .. (m.rank > 0 and "|r" or "")
  local lines = {
    m.spawns > 0 and ("%d spawn points, centred around %.0f, %.0f"):format(m.spawns, m.x, m.y)
      or nil,
    m.rank > 0 and "|cffff8040Elite, rare or boss|r" or nil,
    v and ("Per kill: %s money + %s items%s = %s"):format(Money(v.money), Money(v.items),
      v.gather and (" (+ " .. Money(v.gather) .. " per skinning/gathering)") or "", Money(v.total)) or "No drop data yet.",
    v and not v.money and "Money: no data yet." or nil,
    CONF_HELP, "Click for its loot table.",
  }
  return {
    tip = m.name, lines = lines,
    sort = { name = m.name, level = m.minLevel, spawns = m.spawns, where = m.x or 999, logged = conf.logged, db = conf.db,
             money = v and v.money or -1, items = v and v.items or -1, total = v and v.total or -1,
             conf = conf.rank * 1e6 + conf.logged + conf.db },
    cells = { name, LevelText(m.minLevel, m.maxLevel), m.spawns > 0 and m.spawns or "-",
              m.x and ("%.0f, %.0f"):format(m.x, m.y) or "-", conf.logged,
              v and Money(v.money) or "?", v and Money(v.items) or "?", v and Money(v.total) or "?", conf.text },
    open = function() OpenMob(m.id, m.name) end,
  }
end

VIEWS.zone = {
  columns = {
    { "Mob", 170, "name" }, { "Level", 54, "level" }, { "Spawns", 50, "spawns" }, { "Where", 64, "where" },
    { "Logged", 54, "logged" }, { "Money", 70, "money" }, { "Items", 70, "items" }, { "Per kill", 76, "total" },
    { "Confidence", 120, "conf" },
  },
  sort = { "total", true },
  tools = function() return { { "Back", Back } } end,
  rows = function(page)
    local idx = ns:ZoneIndex(function() ns:Changed() end)
    if not idx and ns:QuestieAvailable() then return {}, "Reading QuestieDB's spawns..." end
    local s = ZoneMobs(page.name, page.area)
    local rows = {}
    for _, m in ipairs(s.mobs) do rows[#rows + 1] = MobRow(m) end
    for id in pairs(ns:ObservedObjectIds()) do
      local o = ns:ObservedObject(id)
      local v = ns:ObjectValue(id)
      if o and v and o.zone == page.name then
        local name = ns:ObjectName(id, o.name)
        local confText, rank = ObjectConfidence(o.opened)
        rows[#rows + 1] = {
          tip = name, lines = { ("%s, opened %d times; values per opening"):format(o.kind or "chest", o.opened),
                                "Click for its loot table." },
          sort = { name = name, level = 0, spawns = 0, where = 999, logged = o.opened, money = v.money, items = v.items,
                   total = v.total, conf = rank * 1e6 + o.opened },
          cells = { ("|cff80c0ff[%s]|r %s"):format(o.kind or "chest", name), "-", "-", "-", o.opened, Money(v.money),
                    Money(v.items), Money(v.total), confText },
          open = function() OpenObject(id) end,
        }
      end
    end
    local f = ns.db.fishing[page.name]
    if f and f.casts > 0 then
      local value = ns:BagValue(f.items)
      local lines = {}
      for item, q in pairs(f.items) do lines[#lines + 1] = ("%s x%d (%.2f per catch)"):format(ItemName(item), q, q / f.casts) end
      rows[#rows + 1] = {
        tip = "Fishing", lines = lines,
        sort = { name = "Fishing", level = 0, spawns = 0, where = 999, logged = f.casts, money = 0, items = value / f.casts,
                 total = value / f.casts, conf = 0 },
        cells = { "|cff80c0ff[fishing]|r Fishing", "-", "-", "-", f.casts, "-", Money(value / f.casts),
                  Money(value / f.casts), GREY .. "your catches|r" },
      }
    end
    return rows, ("%s: %d mobs, %d with drop data, %d corpses logged. Per kill (per opening or catch for the rest)."):format(
      page.name or "?", #s.mobs, s.withData, s.logged)
  end,
}

-- Dungeons ------------------------------------------------------------------------------------
VIEWS.dungeons = {
  columns = {
    { "Instance", 180, "name" }, { "Kind", 60, "kind" }, { "Levels", 60, "level" }, { "Bosses", 54, "bosses" },
    { "Per clear", 90, "clear" }, { "Per boss", 84, "boss" }, { "Measured", 70, "measured" },
    { "Confidence", 150, "conf" },
  },
  sort = { "clear", true },
  rows = function()
    if not ns.FDB then return {}, "ForeverData.lua isn't loaded: run tools/import_foreverdb.py." end
    local rows = {}
    for index, inst in ipairs(ns.FDB.instances) do
      local clear, measured, n, lines = 0, 0, 0, {}
      local counts = { high = 0, medium = 0, low = 0, changed = 0 }
      for i, boss in ipairs(inst.bosses) do
        local value, entries, share, changed = ns:BossValue(boss)
        clear, measured, n = clear + value, measured + share, n + 1
        local conf = ns:Confidence(tonumber(boss.npc), boss.name)
        if counts[conf.level] then counts[conf.level] = counts[conf.level] + 1 end
        local top = {}
        for k = 1, math.min(3, #entries) do
          local e = entries[k]
          top[k] = ("%s %.1f%%"):format(ItemName(e.item), (e.rate or 0) * 100)
        end
        lines[#lines + 1] = ("%d. %s: %s%s%s"):format(i, boss.name, Money(value),
          #top > 0 and ("  " .. GREY .. "(" .. table.concat(top, ", ") .. ")|r") or "",
          changed > 0 and (" |cffff4040%d changed?|r"):format(changed) or "")
      end
      local lo = tonumber((inst.lv or ""):match("^(%d+)")) or 0
      lines[#lines + 1] = "Solo clear, you loot everything. Trash not included. Click for its bosses and mobs."
      rows[#rows + 1] = {
        tip = inst.name, lines = lines,
        sort = { name = inst.name, kind = inst.kind, level = lo, bosses = n, clear = clear, boss = n > 0 and clear / n or 0,
                 measured = n > 0 and measured / n or 0, conf = counts.high * 1e4 + counts.medium * 100 + counts.low },
        cells = { inst.name, inst.kind, inst.lv or "?", n, Money(clear), Money(n > 0 and clear / n or 0),
                  ("%d%%"):format(n > 0 and measured / n * 100 + 0.5 or 0), ConfCounts(counts) },
        open = function() Open({ view = "dungeon", index = index, title = inst.name }) end,
      }
    end
    local region, ruleset, side = ns:MarketKey()
    return rows, ("Boss loot: ForeverDB (%s). Market: %s %s|%s (%s). Data from ForeverDB.net"):format(
      ns.FDB.built or "?", region, ruleset, side, (ns:MarketDate() or "?"):sub(1, 10))
  end,
}

VIEWS.dungeon = {
  columns = {
    { "Mob", 180, "name" }, { "Role", 60, "role" }, { "Level", 54, "level" }, { "Logged", 54, "logged" },
    { "DB kills", 60, "db" }, { "Money", 70, "money" }, { "Items", 76, "items" }, { "Per kill", 80, "total" },
    { "Confidence", 110, "conf" },
  },
  sort = { "role", false },
  tools = function() return { { "Back", Back } } end,
  rows = function(page)
    local inst = ns.FDB and ns.FDB.instances[page.index]
    if not inst then return {}, "?" end
    local rows, listed = {}, {}
    local function Add(m, role, order)
      listed[m.id] = true
      m.value = ns:MobValue(m.id, m.name)
      m.conf = ns:Confidence(m.id, m.name)
      local row = MobRow(m)
      local c = row.cells
      row.cells = { c[1], role, c[2], m.conf.logged, m.conf.db > 0 and m.conf.db or "-", c[6], c[7], c[8], c[9] }
      row.sort.role = order
      rows[#rows + 1] = row
    end
    for i, boss in ipairs(inst.bosses) do
      Add({ id = tonumber(boss.npc), name = boss.name, minLevel = 0, maxLevel = 0, rank = 1, spawns = 0 }, "boss " .. i, i)
    end
    local z = ns:ZoneByName(inst.name)
    for _, s in ipairs(z and z.mobs or {}) do
      if not listed[s.id] then
        Add({ id = s.id, name = s.name, minLevel = s.minLevel, maxLevel = s.maxLevel, rank = s.rank, spawns = s.spawns,
              x = s.x, y = s.y }, s.rank > 0 and "elite" or "mob", 100 + s.minLevel)
      end
    end
    for id in pairs(ns:ObservedIds()) do
      local o = ns:Observed(id)
      if o and o.zone == inst.name and not listed[id] then
        Add({ id = id, name = ns:MobName(id, o.name), minLevel = o.level or 0, maxLevel = o.level or 0, rank = 0, spawns = 0 },
          "logged", 300)
      end
    end
    local trash = 0
    for _ in (inst.trash or ""):gmatch("[^;]+") do trash = trash + 1 end
    return rows, ("%s: %d bosses, %d other mobs. ForeverDB also lists %d trash drops not tied to a mob."):format(
      inst.name, #inst.bosses, #rows - #inst.bosses, trash)
  end,
}

-- Loot tables ---------------------------------------------------------------------------------
local SRC_SHORT = { f = "Forever", c = "Classic", q = "quest rate", m = "players", d = "players", x = "1.12 est." }

VIEWS.mob = {
  columns = {
    { "Item", 190, "name" }, { "Seen", 64, "seen" }, { "Seen %", 56, "obs" }, { "DB %", 56, "ext" },
    { "DB sample", 84, "extn" }, { "Check", 84, "check" }, { "Used %", 56, "rate" }, { "Value", 76, "value" },
    { "Per kill", 76, "perkill" },
  },
  sort = { "perkill", true },
  tools = function() return { { "Back", Back } } end,
  rows = function(page)
    local lines, o = ns:DropLines(page.id, page.name)
    local rows = {}
    for _, l in ipairs(lines) do
      local value, via = ns:ItemValue(l.item)
      local per = (l.rate or 0) * l.stack * (value or 0)
      local e = l.ext
      rows[#rows + 1] = {
        itemID = l.item, tip = ItemName(l.item),
        lines = { l.n > 0 and ("FarmScout users: dropped from %d of %d corpses, %.1f per drop"):format(l.k, l.n, l.stack) or nil,
                  e and ("ForeverDB: %s (%s%s)"):format(Pct(e.p), ns.SRC_TEXT[e.src] or e.src,
                    e.n > 0 and (", over " .. e.n) or "") or nil,
                  l.pv and ("Check: p = %.3f, how likely the counts seen are if ForeverDB's chance held"):format(l.pv) or nil,
                  value and ("Worth %s each (%s)"):format(Money(value), via or "?") or "No price known." },
        sort = { name = Plain(ItemName(l.item)), seen = l.k, obs = l.obs or -1, ext = e and e.p or -1,
                 extn = e and e.n or -1, check = l.pv or 2, rate = l.rate or 0, value = value or -1, perkill = per },
        cells = { ItemName(l.item), l.n > 0 and (l.k .. "/" .. l.n) or "-", Pct(l.obs), e and Pct(e.p) or "-",
                  e and (e.n > 0 and (e.n .. " " .. (SRC_SHORT[e.src] or e.src)) or (SRC_SHORT[e.src] or e.src)) or "-",
                  l.checkText or (GREY .. "-|r"), Pct(l.rate), value and Money(value * l.stack) or "?", Money(per) },
      }
    end
    local function Extra(bag, per, label)
      for item, q in pairs(bag or {}) do
        local value = ns:ItemValue(item)
        local each = q / math.max(per, 1)
        rows[#rows + 1] = {
          itemID = item, tip = ItemName(item), lines = { ("%s: %d over %d"):format(label, q, per) },
          sort = { name = Plain(ItemName(item)), seen = q, obs = -1, ext = -1, extn = -1, check = 2,
                   rate = 0, value = value or -1, perkill = -1 },
          cells = { ("|cff80c0ff[%s]|r %s"):format(label, ItemName(item)), q .. "/" .. per, ("%.2f ea"):format(each), "-", "-",
                    GREY .. "-|r", "-", value and Money(value) or "?", value and Money(value * each) or "?" },
        }
      end
    end
    if o and o.gathered > 0 then Extra(o.gather, o.gathered, "gathering") end
    for item, p in pairs(ns:ExternalSkin(page.id)) do
      if not (o and o.gather[item]) then
        local value = ns:ItemValue(item)
        rows[#rows + 1] = {
          itemID = item, tip = ItemName(item), lines = { "Skinning chance from Drop Tables' Forever counts (forever-db)" },
          sort = { name = Plain(ItemName(item)), seen = 0, obs = -1, ext = p, extn = -1, check = 2, rate = 0,
                   value = value or -1, perkill = -1 },
          cells = { "|cff80c0ff[skinning]|r " .. ItemName(item), "-", "-", Pct(p), "players", GREY .. "-|r", "-",
                    value and Money(value) or "?", value and Money(value * p) or "?" },
        }
      end
    end
    local own = ns.db.mobs[page.id]
    if own and (own.picked or 0) > 0 then Extra(own.pick, own.picked, "pickpocket") end
    local v = ns:MobValue(page.id, page.name)
    local conf = ns:Confidence(page.id, page.name)
    local pick = ns:PickValue(page.id)
    local gold, lo, hi, kills = ns:ExternalGold(page.id)
    local text = ("%d corpses (%d you, %d others)%s. Money %s + items %s = %s per kill%s%s. %s"):format(
      o and o.looted or 0, o and o.mine or 0, o and o.others or 0,
      gold and (", db money %s%s over %d kills"):format(Money(gold),
        (lo or 0) > 0 and (" (" .. Money(lo) .. "-" .. Money(hi) .. ")") or "", kills) or "",
      Money(v and v.money), Money(v and v.items), Money(v and v.total),
      v and v.gather and (", +" .. Money(v.gather) .. " per gathering") or "",
      pick and (", pickpocket " .. Money(pick)) or "", conf.text)
    return rows, text
  end,
}

VIEWS.object = {
  columns = {
    { "Item", 220, "name" }, { "Seen", 70, "seen" }, { "Seen %", 60, "obs" }, { "DB %", 60, "ext" },
    { "Qty/opening", 80, "each" }, { "Value", 80, "value" }, { "Per opening", 90, "per" },
  },
  sort = { "per", true },
  tools = function() return { { "Back", Back } } end,
  rows = function(page)
    local o = ns:ObservedObject(page.id) or { opened = 0, mine = 0, others = 0, items = {}, hits = {} }
    local ext = ns:ExternalObject(page.id)
    local rows = {}
    for item, q in pairs(o.items) do
      local value = ns:ItemValue(item)
      local each = q / o.opened
      local k = o.hits[item] or 0
      rows[#rows + 1] = {
        itemID = item, tip = ItemName(item), lines = { ("In %d of %d openings, %d in all"):format(k, o.opened, q) },
        sort = { name = Plain(ItemName(item)), seen = k, obs = k / o.opened, ext = ext[item] or -1, each = each,
                 value = value or -1, per = (value or 0) * each },
        cells = { ItemName(item), k .. "/" .. o.opened, Pct(k / o.opened), ext[item] and Pct(ext[item]) or "-",
                  ("%.2f"):format(each), value and Money(value) or "?", value and Money(value * each) or "?" },
      }
    end
    for item, p in pairs(ext) do
      if not o.items[item] then
        local value = ns:ItemValue(item)
        rows[#rows + 1] = {
          itemID = item, tip = ItemName(item), lines = { "forever-db's chance (merged, mostly Classic 1.12); not seen by you" },
          sort = { name = Plain(ItemName(item)), seen = 0, obs = -1, ext = p, each = -1, value = value or -1,
                   per = (value or 0) * p },
          cells = { ItemName(item), "-", "-", Pct(p), "-", value and Money(value) or "?", value and Money(value * p) or "?" },
        }
      end
    end
    if o.opened == 0 and #rows == 0 then return {}, "Nothing known about it." end
    local v = ns:ObjectValue(page.id)
    return rows, ("%s: opened %d times (%d you, %d others). Money %s + items %s = %s per opening."):format(
      o.kind or "chest", o.opened, o.mine, o.others, Money(v and v.money), Money(v and v.items), Money(v and v.total))
  end,
}

local function ViewKey(page)
  if page.view == "session" and page.items then return "sessionItems" end
  return page.view
end

-- Table -----------------------------------------------------------------------------------
local function BuildList(parent)
  local t = CreateFrame("Frame", nil, parent)
  t:SetPoint("TOPLEFT", 12, -74)
  t:SetPoint("BOTTOMRIGHT", -12, 30)
  t.heads, t.rows, t.data, t.offset = {}, {}, {}, 0
  for i = 1, 10 do
    local h = CreateFrame("Button", nil, t)
    h:SetHeight(ROW_H)
    h.text = Text(h, "GameFontNormalSmall")
    h.text:SetAllPoints()
    h:SetScript("OnClick", function(self)
      local s = state.sort[ViewKey(Page())]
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
    for i = 1, 10 do row.cells[i] = Text(row) end
    row:SetScript("OnEnter", function(self)
      local item = self.item
      if not item then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      if item.itemID then GameTooltip:SetItemByID(item.itemID) else GameTooltip:SetText(item.tip) end
      local lines = item.lines or {}
      for i = 1, table.maxn(lines) do -- optional lines may be nil
        if lines[i] then GameTooltip:AddLine(lines[i], 1, 1, 1, true) end
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:SetScript("OnClick", function(self)
      local item = self.item
      if not item then return end
      if item.itemID and IsModifiedClick("CHATLINK") then
        local _, link = (C_Item and C_Item.GetItemInfo or GetItemInfo)(item.itemID)
        if link then ChatEdit_InsertLink(link) end
      elseif item.open then
        GameTooltip:Hide()
        item.open()
      end
    end)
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

-- Toolbar: buttons given left to right, laid out from the right edge.
local function SetTools(buttons)
  local n = buttons and #buttons or 0
  for i, b in ipairs(tools) do
    local def = buttons and buttons[n - i + 1]
    b:SetShown(def ~= nil)
    if def then
      b:SetText(def[1])
      b:SetWidth(math.max(70, b:GetTextWidth() + 24))
      b.fn = def[2]
    end
  end
end

function ns:Refresh(scrollOnly)
  if not win or not win:IsShown() then return end
  self.dirty = false
  local page = Page()
  local key = ViewKey(page)
  local view = VIEWS[key]
  local cols = view.columns
  if not scrollOnly then
    state.sort[key] = state.sort[key] or { view.sort[1], view.sort[2] }
    Layout(cols)
    SetTools(view.tools and view.tools(page))
    local titles = { TAB_TITLE[state.tab] }
    for _, p in ipairs(Stack()) do titles[#titles + 1] = p.title or "?" end
    crumb:SetText(table.concat(titles, GREY .. "  >  |r"))
    local rows, text = view.rows(page)
    local sortKey, desc = state.sort[key][1], state.sort[key][2]
    table.sort(rows, function(a, b)
      local x, y = a.sort[sortKey], b.sort[sortKey]
      if x == y or x == nil or y == nil or type(x) ~= type(y) then
        return tostring(a.sort.name) < tostring(b.sort.name)
      end
      if desc then return x > y end
      return x < y
    end)
    list.data = rows
    list.offset = math.max(0, math.min(list.offset, #rows - ROWS))
    info:SetText(text or (#rows == 0 and "Nothing yet." or ("%d rows%s"):format(#rows,
      #rows > ROWS and " (mouse wheel scrolls)" or "")))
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
  win:SetSize(780, 470)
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
  for _, t in ipairs({ { "session", "Session" }, { "mobs", "Mobs" }, { "zones", "Zones" }, { "dungeons", "Dungeons" } }) do
    local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    b:SetSize(90, 22)
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 12, -28) end
    b:SetText(t[2])
    b:SetScript("OnClick", function()
      if state.tab == t[1] then wipe(state.stacks[t[1]]) end -- clicking the open tab returns to its list
      state.tab = t[1]
      list.offset = 0
      ns:Refresh()
    end)
    tabs[t[1]], prev = b, b
  end
  local right
  for i = 1, 4 do
    local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    b:SetSize(80, 22)
    if right then b:SetPoint("RIGHT", right, "LEFT", -4, 0) else b:SetPoint("TOPRIGHT", -30, -28) end
    b:SetScript("OnClick", function(self) if self.fn then self.fn() end end)
    tools[i], right = b, b
  end
  crumb = Text(win, "GameFontNormal", "LEFT")
  crumb:SetPoint("TOPLEFT", 14, -58)
  crumb:SetPoint("RIGHT", -14, 0)
  list = BuildList(win)
  info = Text(win, "GameFontDisableSmall", "LEFT")
  info:SetPoint("BOTTOMLEFT", 14, 12)
  info:SetPoint("RIGHT", -14, 0)
  info:SetWordWrap(false)
  local elapsed = 0
  win:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 1 then return end
    elapsed = 0
    local s = ns.ActiveSession()
    if ns.dirty or (state.tab == "session" and s and s.resumedAt) then ns:Refresh() end
  end)
  win:SetScript("OnShow", function() ns:Refresh() end)
end

function ns:ToggleWindow()
  if not win then Build() end
  win:SetShown(not win:IsShown())
end

StaticPopupDialogs["FARMSCOUT_DELETE_SESSION"] = {
  text = "FarmScout: delete the session of %s? (Its loot stays in the mob stats.)",
  button1 = YES,
  button2 = NO,
  OnAccept = function(_, data)
    ns:SessionDelete(data)
    wipe(state.stacks.session)
    ns:Refresh()
  end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
}
