local _, ns = ...

--[[
  What loot is worth, per item (copper):
    ProfScan     ProfScanAPI.SellValue: the best of its auction houses after the cut and a
                 vendor (its Buy/sell sources), with the quantity listed; an item with fewer
                 than MIN_LISTED listed counts at the vendor price (one listing is no market).
    Auctionator  else its last price, after the 5% cut, or the vendor price if better.
    Market       else Blizzard's market price for your auction house (ForeverDB's data,
                 Dungeons.lua), after the 5% cut, or the vendor price if better.
    Vendor       else what a vendor pays.
  Whatever the price source, an item Blizzard's data says sells less than ILLIQUID times a
  day on your auction house counts at the vendor price: a price nobody pays isn't income.
  Per mob: money and items per looted corpse, and gathering (skinning...) per gathered corpse.
]]

local MIN_LISTED = 3
local CUT = 0.05
local ILLIQUID = 0.2 -- sales per day

local function VendorPrice(id)
  local info = C_Item and C_Item.GetItemInfo and { C_Item.GetItemInfo(id) } or { GetItemInfo(id) }
  return info[11]
end

-- Copper per item and where it came from ("ProfScan AH", "AH", "vendor"), or nil. Kept for
-- ITEM_TTL seconds once the game knows the item (lists of every mob ask for thousands).
local itemCache = {}
local ITEM_TTL = 300
local ItemValueNow
function ns:ItemValue(id)
  local c = itemCache[id]
  local now = GetTime()
  if c and now - c.at < ITEM_TTL then return c.v, c.via end
  local v, via = ItemValueNow(self, id)
  if VendorPrice(id) then itemCache[id] = { v = v, via = via, at = now } end
  return v, via
end

function ItemValueNow(self, id)
  local vendor = VendorPrice(id) or 0
  local market = self.Market and self:Market(id)
  if market and market.perDay < ILLIQUID then
    return vendor > 0 and vendor or nil, "vendor (rarely sells)"
  end
  if ProfScanAPI and ProfScanAPI.SellValue then
    local net, via, listed = ProfScanAPI.SellValue(id)
    if net and (via == "vendor" or (listed or 0) >= MIN_LISTED) then
      return net, via == "vendor" and "vendor" or "ProfScan AH"
    end
  elseif Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
    local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "FarmScout", id)
    if ok and price and price * (1 - CUT) > vendor then return math.floor(price * (1 - CUT)), "AH" end
  end
  if market and market.market * (1 - CUT) > vendor then return math.floor(market.market * (1 - CUT)), "market" end
  if vendor > 0 then return vendor, "vendor" end
  return nil
end

-- Value of a { [itemID] = count } bag: total copper, how many items had no price.
function ns:BagValue(bag)
  local total, unknown = 0, 0
  for id, count in pairs(bag) do
    local v = self:ItemValue(id)
    if v then total = total + v * count else unknown = unknown + 1 end
  end
  return total, unknown
end

-- A mob's value per corpse from the observed layers (you + shared) and the external one
-- (Layers.lua): money per looted corpse (logs pooled with forever-db's Drop Tables counts), items by
-- each drop's blended chance x its average stack x item value, gathering per gathered corpse.
-- Returns a table, or nil when nothing is known.
function ns:MobValue(npc, name, lines, o)
  if not lines then lines, o = self:DropLines(npc, name) end
  local gold, _, _, goldKills = self:ExternalGold(npc)
  if #lines == 0 and not o and not gold then return nil end
  local items, unknown = 0, 0
  for _, l in ipairs(lines) do
    local value = self:ItemValue(l.item)
    if value then items = items + (l.rate or 0) * l.stack * value else unknown = unknown + 1 end
  end
  local v = { items = items, unknown = unknown, looted = o and o.looted or 0 }
  local n = o and o.looted or 0
  if n > 0 and gold then
    v.money = (o.money + gold * goldKills) / (n + goldKills)
  elseif n > 0 then
    v.money = o.money / n
  else
    v.money = gold
  end
  v.loot = (v.money or 0) + v.items
  if o and o.gathered > 0 then v.gather = self:BagValue(o.gather) / o.gathered end
  v.total = v.loot + (v.gather or 0)
  return v
end

-- A mob's value and confidence (Layers.lua), kept until its data changes (Core.lua calls
-- ns:Changed(npc)) or for STAT_TTL seconds (prices move): lists of every mob in the game
-- would otherwise work out thousands of drop tables at each redraw.
local statCache = {}
local STAT_TTL = 300
function ns:MobStats(npc, name)
  local c = statCache[npc]
  local now = GetTime()
  if c and now - c.at < STAT_TTL then return c.v, c.conf end
  local lines, o, ext = self:DropLines(npc, name)
  local v, conf = self:MobValue(npc, name, lines, o), self:Confidence(npc, name, lines, o, ext)
  statCache[npc] = { v = v, conf = conf, at = now }
  return v, conf
end

function ns:InvalidateStats(npc)
  if npc then statCache[npc] = nil else wipe(statCache) end
end

-- A node's or chest's value per opening (you + shared logs): money, items, total; nil if never opened.
function ns:ObjectValue(id)
  local o = self:ObservedObject(id)
  if not o or o.opened == 0 then return nil end
  local items, unknown = self:BagValue(o.items)
  return { money = o.money / o.opened, items = items / o.opened, total = (o.money + items) / o.opened,
           unknown = unknown, opened = o.opened }
end

-- Your pickpocketing of a mob: copper per pick, or nil.
function ns:PickValue(npc)
  local m = self.db.mobs[npc]
  if not m or (m.picked or 0) == 0 then return nil end
  return ((m.pickMoney or 0) + self:BagValue(m.pick or {})) / m.picked, m.picked
end

function ns.Money(copper)
  if not copper then return "-" end
  copper = math.floor(copper + 0.5)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  if g > 0 then return ("|cffffd700%dg|r |cffc7c7cf%02ds|r"):format(g, s) end
  if s > 0 then return ("|cffc7c7cf%ds|r |cffeda55f%02dc|r"):format(s, c) end
  return ("|cffeda55f%dc|r"):format(c)
end
