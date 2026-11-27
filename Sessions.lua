local _, ns = ...

--[[
  Farming sessions: start one, farm, stop it. While it runs (not paused), everything Core.lua
  logs is also added to it: kills, every loot source (corpses, skinning and other gathering
  from corpses, pickpocketing, nodes, chests, fishing, containers, other) and what each gave.
  Gold per hour = (money + items at today's values, Value.lua) / the session's running time.
  It only means something for that session's pattern (route, class, gear), so it is shown
  per session and never folded into the general mob stats; the loot itself is in those stats
  anyway (Core.lua logs it whether a session runs or not).

  FarmScoutDB.sessions[i] = {
    start = time(), stop = time() once stopped, seconds = running time before resumedAt,
    resumedAt = time() while running (nil when paused or stopped), autoResume = was running at
    logout (resumed at the next login; the time logged out doesn't count),
    killsBy = { [npc] = { guid = dead or looted corpses, xp = XP lines } },
    counts = { corpse =, gather =, pickpocket =, node =, chest =, fishing =, container =, other = },
    money =, items = { [item] = qty },
    sources = { [key] = { kind, id, name, count, money, items = { [item] = qty } } },
    zones = { [zone] = loot windows },
  }
  FarmScoutDB.activeSession = index of the session not stopped yet, or nil.
]]

local function Active()
  local i = ns.db.activeSession
  return i and ns.db.sessions[i] or nil
end
ns.ActiveSession = Active

local function Running()
  local s = Active()
  return s and s.resumedAt and s or nil
end

function ns:SessionElapsed(s)
  return (s.seconds or 0) + (s.resumedAt and math.max(0, time() - s.resumedAt) or 0)
end

function ns:SessionKills(s)
  local total = 0
  for _, k in pairs(s.killsBy or {}) do total = total + math.max(k.guid or 0, k.xp or 0) end
  return total
end

-- Money, item value, total (copper), items without a price.
function ns:SessionValue(s)
  local items, unknown = self:BagValue(s.items or {})
  return s.money or 0, items, (s.money or 0) + items, unknown
end

function ns:SourceValue(src)
  local items, unknown = self:BagValue(src.items or {})
  return (src.money or 0) + items, items, unknown
end

-- Copper per hour, or nil under a minute.
function ns:SessionRate(s)
  local secs = self:SessionElapsed(s)
  if secs < 60 then return nil end
  local _, _, total = self:SessionValue(s)
  return total * 3600 / secs
end

-- The zone most loot came from.
function ns:SessionZone(s)
  local best, n = nil, 0
  for zone, c in pairs(s.zones or {}) do
    if c > n then best, n = zone, c end
  end
  return best
end

-- Logging hooks (Core.lua) --------------------------------------------------------------------
function ns:SessionKill(npc, how)
  local s = Running()
  if not s then return end
  s.killsBy = s.killsBy or {}
  local k = s.killsBy[npc] or { guid = 0, xp = 0 }
  s.killsBy[npc] = k
  k[how] = (k[how] or 0) + 1
  self:Changed(false)
end

function ns:SessionLoot(kind, key, id, name, first, money, item, qty, zone)
  local s = Running()
  if not s then return end
  local src = s.sources[key]
  if not src then
    src = { kind = kind, id = id, count = 0, money = 0, items = {} }
    s.sources[key] = src
  end
  if kind == "node" then src.kind = "node" end
  if name then src.name = name end
  if first then
    src.count = src.count + 1
    s.counts[kind] = (s.counts[kind] or 0) + 1
    s.zones[zone] = (s.zones[zone] or 0) + 1
  end
  if money > 0 then
    src.money = src.money + money
    s.money = s.money + money
  end
  if item and qty > 0 then
    src.items[item] = (src.items[item] or 0) + qty
    s.items[item] = (s.items[item] or 0) + qty
  end
end

-- Controls ------------------------------------------------------------------------------------
function ns:SessionStart()
  local s = Active()
  if s then
    if not s.resumedAt then self:SessionPause() else ns.Print("A session is already running.") end
    return
  end
  s = { start = time(), seconds = 0, resumedAt = time(), killsBy = {}, counts = {}, money = 0, items = {},
        sources = {}, zones = {} }
  table.insert(self.db.sessions, s)
  self.db.activeSession = #self.db.sessions
  ns.Print("Farming session started. /fs pause, /fs stop.")
  self:Changed(false)
end

-- Pause, or resume a paused session.
function ns:SessionPause()
  local s = Active()
  if not s then ns.Print("No session running: /fs start.") return end
  if s.resumedAt then
    s.seconds = self:SessionElapsed(s)
    s.resumedAt = nil
    ns.Print("Session paused.")
  else
    s.resumedAt = time()
    ns.Print("Session resumed.")
  end
  self:Changed(false)
end

function ns:SessionStop()
  local s = Active()
  if not s then ns.Print("No session running.") return end
  s.seconds = self:SessionElapsed(s)
  s.resumedAt, s.autoResume = nil, nil
  s.stop = time()
  self.db.activeSession = nil
  local money, items, total = self:SessionValue(s)
  local rate = self:SessionRate(s)
  s.valueAtStop = total
  ns.Print(("Session over: %s, %d kills, %s money + %s items = %s%s."):format(ns.Duration(s.seconds),
    self:SessionKills(s), ns.Money(money), ns.Money(items), ns.Money(total),
    rate and (" (" .. ns.Money(rate) .. " per hour)") or ""))
  self:Changed(false)
end

function ns:SessionDelete(index)
  local list = self.db.sessions
  if not list[index] then return end
  table.remove(list, index)
  local a = self.db.activeSession
  if a == index then self.db.activeSession = nil elseif a and a > index then self.db.activeSession = a - 1 end
  self:Changed(false)
end

-- Logging out (or reloading) pauses a running session; logging in resumes it.
function ns:SessionLogout()
  local s = Running()
  if s then
    s.seconds = self:SessionElapsed(s)
    s.resumedAt = nil
    s.autoResume = true
  end
end

function ns:SessionLoaded()
  local s = Active()
  if s and s.autoResume then
    s.autoResume = nil
    s.resumedAt = time()
  end
end

function ns.Duration(s)
  s = math.floor(s or 0)
  if s >= 3600 then return ("%dh %02dm"):format(s / 3600, s % 3600 / 60) end
  return ("%dm %02ds"):format(s / 60, s % 60)
end
