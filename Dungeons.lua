local _, ns = ...

--[[
  Market data and dungeon values from ForeverDB (ForeverData.lua; Data from ForeverDB.net,
  https://foreverdb.net).

  Market   Blizzard's auction house data for your region, ruleset and side: market price,
           lowest price, sales per day, units listed. Region and ruleset come from the realm's
           name ("EU", "PvP", "RP"; FarmScoutDB.market overrides: /fs market eu pvp).
  Runs     each boss's expected loot value: drop chance x value (Value.lua) summed over its
           loot, then over the instance's bosses. That is a solo clear where you loot
           everything; in a group your share is smaller. Trash drops are listed but not added
           (their chances are per trash kill and the number of trash kills varies).
]]

-- Market ----------------------------------------------------------------------------------
local marketCache, marketKey

local function RealmName()
  local name = GetRealmName and GetRealmName() or ""
  if name == "" and ProfScanDB and ProfScanDB.realm then name = ProfScanDB.realm end
  return name
end

-- "eu|pvp|H": the market house used for your loot (your faction's auction house).
function ns:MarketKey()
  local set = self.db.market
  local realm = RealmName():upper()
  local region = set and set.region or (realm:find("US") and "us" or "eu")
  local ruleset = set and set.ruleset
  if not ruleset then
    local rp, pvp = realm:find("RP") ~= nil, realm:find("PVP") ~= nil
    ruleset = rp and pvp and "rppvp" or pvp and "pvp" or rp and "rp" or "normal"
  end
  local side = UnitFactionGroup("player") == "Alliance" and "A" or UnitFactionGroup("player") == "Horde" and "H" or "N"
  return region, ruleset, side
end

-- { market =, lowest =, perDay =, units = } for an item on your market house, or nil.
function ns:Market(id)
  local m = ns.FDB and ns.FDB.market
  if not m then return nil end
  local region, ruleset, side = self:MarketKey()
  local key = region .. "|" .. ruleset .. "|" .. side
  if marketKey ~= key then
    marketKey, marketCache = key, {}
    local text = m[region] and m[region].houses and m[region].houses[ruleset .. "|" .. side]
    for item, market, lowest, perDay, units in (text or ""):gmatch(";(%d+),(%d+),(%d+),([%d%.]+),(%d+)") do
      marketCache[tonumber(item)] = { market = tonumber(market), lowest = tonumber(lowest),
                                      perDay = tonumber(perDay), units = tonumber(units) }
    end
  end
  return marketCache[id]
end

function ns:MarketDate()
  local m = ns.FDB and ns.FDB.market
  local region = self:MarketKey()
  return m and m[region] and m[region].at
end

-- Dungeons --------------------------------------------------------------------------------
-- Loot entries of a boss: { { item, pct, measured, kills } } with a known chance.
local function Entries(text)
  local out = {}
  for entry in (text or ""):gmatch("[^;]+") do
    local item, pct, src, _, kills = strsplit(":", entry)
    pct = tonumber(pct) or 0
    if pct > 0 then
      out[#out + 1] = { tonumber(item), pct, src == "f", tonumber(kills) }
    end
  end
  return out
end
ns.LootEntries = Entries

-- Expected value of a boss: copper, its drop lines (Layers.lua: ForeverDB's chances blended
-- with what FarmScout users looted from it) sorted by expected value, the share of lines
-- measured in Forever (by ForeverDB or FarmScout users), and how many lines don't fit.
function ns:BossValue(boss)
  local lines = self:DropLines(tonumber(boss.npc), boss.name)
  local total, measured, all, changed = 0, 0, 0, 0
  for _, l in ipairs(lines) do
    local v = self:ItemValue(l.item) or 0
    l.value = v
    l.expected = v * (l.rate or 0) * l.stack
    total = total + l.expected
    all = all + 1
    if l.n > 0 or (l.ext and l.ext.src ~= "c") then measured = measured + 1 end
    if l.check == "changed" then changed = changed + 1 end
  end
  table.sort(lines, function(a, b) return a.expected > b.expected end)
  return total, lines, all > 0 and measured / all or 0, changed
end
