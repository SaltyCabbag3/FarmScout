local _, ns = ...

--[[
  Three layers of drop data, kept apart:
    personal  your own log (FarmScoutDB.mobs, Core.lua).
    shared    other FarmScout users' logs: imported in game (/fs share, FarmScoutDB.shared) or
              shipped in CommunityData.lua (made by tools/merge_shares.py). One entry per
              contributor (a random ID each install makes), so importing the same person again
              replaces their data instead of adding it twice.
    external  ForeverDB's drop chances (ForeverData.lua): by NPC ID (boss loot, measured quest
              item rates), else by name (other players' counts).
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
-- { [item] = { p = 0-1, n = sample, src = f|c|q|m } } for an NPC (by ID, else by name).
local externalCache = {}
function ns:External(npc, name)
  local key = npc or name
  if externalCache[key] ~= nil then return externalCache[key] or nil end
  local fdb = ns.FDB
  local text = fdb and (fdb.creatures and fdb.creatures[npc] or name and fdb.creaturesByName and fdb.creaturesByName[name])
  local out = false
  if text then
    out = {}
    for item, pct, n, src in text:gmatch("(%d+):([%d%.]+):(%d+):(%a)") do
      out[tonumber(item)] = { p = tonumber(pct) / 100, n = tonumber(n), src = src }
    end
  end
  externalCache[key] = out
  return out or nil
end

local SRC_TEXT = { f = "ForeverDB, measured in Forever", c = "ForeverDB, Classic's chance", q = "ForeverDB, quest item rate",
                   m = "other players' counts (Drop Tables)" }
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
