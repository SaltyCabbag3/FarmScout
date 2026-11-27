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

-- Copper per item and where it came from ("ProfScan AH", "AH", "vendor"), or nil.
function ns:ItemValue(id)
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

-- A mob's value: per looted corpse (money + items), per gathered corpse, and the sum per
-- kill when everything is gathered too. Returns a table, or nil before the first corpse.
function ns:MobValue(m)
  if not m or m.looted == 0 then return nil end
  local items, unknown = self:BagValue(m.items)
  local v = { money = m.money / m.looted, items = items / m.looted, unknown = unknown }
  v.loot = v.money + v.items
  if m.gathered > 0 then
    local g = self:BagValue(m.gather)
    v.gather = g / m.gathered
  end
  v.total = v.loot + (v.gather or 0)
  return v
end

-- Kills per hour in a zone, from farming time; nil before enough data (2 minutes).
function ns:ZoneRate(zone)
  local z = zone and self.db.zones[zone]
  if not z or z.seconds < 120 then return nil end
  local kills = math.max(z.kills or 0, z.corpses or 0)
  return kills * 3600 / z.seconds
end

function ns.Money(copper)
  if not copper then return "-" end
  copper = math.floor(copper + 0.5)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  if g > 0 then return ("|cffffd700%dg|r |cffc7c7cf%02ds|r"):format(g, s) end
  if s > 0 then return ("|cffc7c7cf%ds|r |cffeda55f%02dc|r"):format(s, c) end
  return ("|cffeda55f%dc|r"):format(c)
end
