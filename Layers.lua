local _, ns = ...

--[[
  Three layers of drop data, kept apart:
    personal  your own log (FarmScoutDB.mobs, Core.lua).
    shared    other FarmScout users' logs: imported in game (/fs share, FarmScoutDB.shared) or
              shipped in CommunityData.lua (made by tools/merge_shares.py). One entry per
              contributor (a random ID each install makes), so importing the same person again
              replaces their data instead of adding it twice.
    external  ForeverDB.net's drop chances (ForeverData.lua): by NPC ID (boss loot, measured
              quest item rates), else by name (other players' counts); then forever-db's
              (WorldData.lua) for every other item: open-world mobs, from Drop Tables' Forever
              counts (d, 20+ kills) or merged estimates (x, mostly Classic 1.12). A measured
              ForeverDB.net chance (f, q, m) wins over forever-db's; forever-db's wins over
              a Classic one (c).
  Observed = personal + shared (all corpses FarmScout users looted). Each drop line compares
  observed counts with the external chance (Stats.lua) and gets a blended chance:
    no observations             the external chance
    no external chance          observed k/n
    fits (p-value >= 1%)        pooled: (k + p*m) / (n + m), m = external sample (50 for an
                                unsized chance such as Classic's)
    doesn't fit, n >= 20        observed k/n: the external chance looks out of date
]]

local PRIOR_WEIGHT = 50 -- corpses an external chance without a sample size counts as
local MIN_OVERRIDE = 20 -- observed corpses needed to overrule a contradicting external chance

-- Contributors ----------------------------------------------------------------------------
function ns:Contributor()
  if not self.db.contributor then
    local chars = "abcdefghijklmnopqrstuvwxyz0123456789"
    local id = {}
    for i = 1, 10 do
      local r = math.random(1, #chars)
      id[i] = chars:sub(r, r)
    end
    self.db.contributor = table.concat(id)
  end
  return self.db.contributor
end

-- Every shared log: [contributor] = { at =, mobs = {...} }; in-game imports win over the
-- shipped file when newer. Your own ID is left out (your log is the personal layer).
local sharedCache, sharedGen = nil, -1
function ns:SharedLogs()
  if sharedCache and sharedGen == self.changeGen then return sharedCache end
  local out, own = {}, self:Contributor()
  for id, text in pairs(ns.COMMUNITY or {}) do
    local log = self.ParseShare and self.ParseShare(text)
    if log and log.id ~= own then out[log.id] = log end
  end
  for id, log in pairs(self.db.shared or {}) do
    if id ~= own and (not out[id] or (log.at or 0) >= (out[id].at or 0)) then out[id] = log end
  end
  sharedCache, sharedGen = out, self.changeGen
  return out
end

-- Observed: personal + shared ----------------------------------------------------------------
local observedCache, observedGen = {}, -1

local function Add(into, m, weight)
  into.looted = into.looted + (m.looted or 0)
  into.money = into.money + (m.money or 0)
  into.gathered = into.gathered + (m.gathered or 0)
  for item, q in pairs(m.items or {}) do into.items[item] = (into.items[item] or 0) + q end
  -- drop events: logged since 0.3; older logs only have quantities (one drop per item each)
  for item, q in pairs(m.items or {}) do
    local h = m.hits and m.hits[item] or math.min(q, m.looted or q)
    into.hits[item] = (into.hits[item] or 0) + h
  end
  for item, q in pairs(m.gather or {}) do into.gather[item] = (into.gather[item] or 0) + q end
  into.name = into.name or m.name
  into.zone = into.zone or m.zone
  into.level = into.level or m.level
end

-- A mob's combined counts, with how many corpses came from you and from others.
function ns:Observed(npc)
  if observedGen ~= self.changeGen then wipe(observedCache) observedGen = self.changeGen end
  local hit = observedCache[npc]
  if hit ~= nil then return hit or nil end
  local o = { looted = 0, money = 0, gathered = 0, items = {}, hits = {}, gather = {}, mine = 0, others = 0, contributors = 0 }
  local own = self.db.mobs[npc]
  if own then
    Add(o, own)
    o.mine = own.looted or 0
    o.name, o.zone, o.level = own.name, own.zone, own.level
  end
  for _, log in pairs(self:SharedLogs()) do
    local m = log.mobs[npc]
    if m then
      Add(o, m)
      o.others = o.others + (m.looted or 0)
      o.contributors = o.contributors + 1
    end
  end
  if o.looted == 0 and o.gathered == 0 then o = false end
  observedCache[npc] = o
  return o or nil
end

-- A node's or chest's combined counts (you + shared logs).
function ns:ObservedObject(id)
  local o = { opened = 0, money = 0, items = {}, hits = {}, mine = 0, others = 0 }
  local own = self.db.objects[id]
  if own then
    o.opened, o.money, o.mine = own.opened or 0, own.money or 0, own.opened or 0
    o.name, o.kind, o.zone = own.name, own.kind, own.zone
    for item, q in pairs(own.items or {}) do o.items[item] = q end
    for item, h in pairs(own.hits or {}) do o.hits[item] = h end
  end
  for _, log in pairs(self:SharedLogs()) do
    local s = log.objects and log.objects[id]
    if s then
      o.opened, o.money, o.others = o.opened + s.opened, o.money + s.money, o.others + s.opened
      o.name, o.kind, o.zone = o.name or s.name, o.kind or s.kind, o.zone or s.zone
      for item, q in pairs(s.items) do o.items[item] = (o.items[item] or 0) + q end
      for item, h in pairs(s.hits) do o.hits[item] = (o.hits[item] or 0) + h end
    end
  end
  if o.opened == 0 then return nil end
  return o
end

function ns:ObservedObjectIds()
  local ids = {}
  for id in pairs(self.db.objects) do ids[id] = true end
  for _, log in pairs(self:SharedLogs()) do
    for id in pairs(log.objects or {}) do ids[id] = true end
  end
  return ids
end

-- Every NPC ID in the personal and shared layers.
function ns:ObservedIds()
  local ids = {}
  for id in pairs(self.db.mobs) do ids[id] = true end
  for _, log in pairs(self:SharedLogs()) do
    for id in pairs(log.mobs) do ids[id] = true end
  end
  return ids
end

-- External -------------------------------------------------------------------------------
-- { [item] = { p = 0-1, n = sample, src = f|c|q|m|d|x } } for an NPC (by ID, else by name).
local externalCache = {}
local function Parse(text, into, keep)
  for item, pct, n, src in (text or ""):gmatch("(%d+):([%d%.]+):(%d+):(%a)") do
    item = tonumber(item)
    local old = into[item]
    if not old or not keep(old) then
      into[item] = { p = tonumber(pct) / 100, n = tonumber(n), src = src }
    end
  end
end
function ns:External(npc, name)
  local key = npc or name
  if externalCache[key] ~= nil then return externalCache[key] or nil end
  local fdb, wdb = ns.FDB, ns.WDB
  local out = {}
  local text = fdb and (fdb.creatures and fdb.creatures[npc] or name and fdb.creaturesByName and fdb.creaturesByName[name])
  Parse(text, out, function() return false end)
  Parse(npc and wdb and wdb.drops and wdb.drops[npc], out, function(old) return old.src ~= "c" end)
  if next(out) == nil then out = false end
  externalCache[key] = out
  return out or nil
end

-- forever-db's money for an NPC: average copper per kill, smallest, largest (0 unknown), kills.
function ns:ExternalGold(npc)
  local g = npc and ns.WDB and ns.WDB.gold and ns.WDB.gold[npc]
  if g then return g[1], g[2], g[3], g[4] end
end

-- forever-db's skinning or object loot: { [item] = 0-1 }.
local function Chances(text)
  local out = {}
  for item, pct in (text or ""):gmatch("(%d+):([%d%.]+)") do out[tonumber(item)] = tonumber(pct) / 100 end
  return out
end
function ns:ExternalSkin(npc)
  return Chances(ns.WDB and ns.WDB.skin and ns.WDB.skin[npc])
end
function ns:ExternalObject(id)
  return Chances(ns.WDB and ns.WDB.objects and ns.WDB.objects[id])
end

local SRC_TEXT = { f = "ForeverDB, measured in Forever", c = "ForeverDB, Classic's chance", q = "ForeverDB, quest item rate",
                   m = "other players' counts (Drop Tables)", d = "forever-db, from Drop Tables' Forever counts",
                   x = "forever-db, merged estimate (mostly Classic 1.12)" }
ns.SRC_TEXT = SRC_TEXT

-- Drop lines --------------------------------------------------------------------------------
-- Every item of a mob in either layer: { item, k, n, obs = k/n, ext = { p, n, src }, pv, check,
-- rate = blended chance, stack = average items per drop } best rate first.
function ns:DropLines(npc, name)
  local o = self:Observed(npc)
  local ext = self:External(npc, name or (o and o.name))
  local lines, n = {}, o and o.looted or 0
  local items = {}
  for item in pairs(ext or {}) do items[item] = true end
  for item in pairs(o and o.hits or {}) do items[item] = true end
  for item in pairs(items) do
    local k = o and o.hits[item] or 0
    local e = ext and ext[item]
    local line = { item = item, k = k, n = n, ext = e }
    line.obs = n > 0 and k / n or nil
    line.stack = k > 0 and o.items[item] / k or 1
    if e and n > 0 then
      line.pv = ns.DropPValue(k, n, e.p, e.n)
      line.checkText, line.check = ns.CheckText(line.pv)
    end
    if not e then
      line.rate = line.obs
    elseif n == 0 then
      line.rate = e.p
    elseif line.pv < 0.01 and n >= MIN_OVERRIDE then
      line.rate = line.obs
    else
      local m = e.n > 0 and e.n or PRIOR_WEIGHT
      line.rate = (k + e.p * m) / (n + m)
    end
    lines[#lines + 1] = line
  end
  table.sort(lines, function(a, b) return (a.rate or 0) > (b.rate or 0) end)
  return lines, o, ext
end

-- How much a mob's numbers can be trusted, from the corpses behind them:
--   logged  corpses FarmScout users looted (you + shared): drop chances and money
--   db      the largest sample behind the external chances or money for it (0 when they have
--           none, e.g. Classic's or forever-db's merged estimates)
-- level: none (no data), low (< 30 corpses in all, or only unsized chances), medium (< 100),
-- high, or changed (a line contradicts the external chance, Stats.lua). Money: logs and
-- forever-db's (Drop Tables' Forever counts).
local CONF_COLOR = { none = "|cff808080", low = "|cffff8040", medium = "|cffffd040", high = "|cff40ff40",
                     changed = "|cffff4040" }
function ns:Confidence(npc, name, lines, o, ext)
  if not lines then lines, o, ext = self:DropLines(npc, name) end
  local logged = o and o.looted or 0
  local db, classicOnly = 0, ext ~= nil
  for _, e in pairs(ext or {}) do
    if e.n > db then db = e.n end
    if e.src ~= "c" and e.src ~= "x" then classicOnly = false end
  end
  local _, _, _, goldKills = self:ExternalGold(npc)
  if goldKills and goldKills > db then db = goldKills end
  local changed, doubtful = 0, 0
  for _, l in ipairs(lines) do
    if l.check == "changed" then changed = changed + 1 elseif l.check == "doubtful" then doubtful = doubtful + 1 end
  end
  local level
  if logged == 0 and not ext then level = "none"
  elseif changed > 0 then level = "changed"
  elseif logged + db >= 100 then level = "high"
  elseif logged + db >= 30 then level = "medium"
  else level = "low" end
  local text = CONF_COLOR[level] .. level .. "|r"
  if level ~= "none" then
    text = text .. (" |cffaaaaaa%d+%d%s|r"):format(logged, db, classicOnly and logged == 0 and "c" or "")
  end
  return { level = level, text = text, logged = logged, db = db, classicOnly = classicOnly, changed = changed,
           doubtful = doubtful, rank = ({ none = 0, low = 1, changed = 1.5, medium = 2, high = 3 })[level] }
end
ns.CONF_COLOR = CONF_COLOR

-- How many lines of a mob don't fit: changed (p < 1%), doubtful (p < 5%), checked.
function ns:CheckSummary(npc, name)
  local lines = self:DropLines(npc, name)
  local changed, doubtful, checked = 0, 0, 0
  for _, l in ipairs(lines) do
    if l.check then
      checked = checked + 1
      if l.check == "changed" then changed = changed + 1 elseif l.check == "doubtful" then doubtful = doubtful + 1 end
    end
  end
  return changed, doubtful, checked
end
