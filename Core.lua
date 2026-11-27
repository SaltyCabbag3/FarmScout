local ADDON, ns = ...

--[[
  FarmScout: what farming is worth, measured by you.

  Logging (this file)
    Kills    PARTY_KILL in the combat log: your (or your party's) killing blows, by NPC ID.
    Loot     LOOT_READY: every slot's source corpse (GetLootSourceInfo, so area loot of
             several corpses is split correctly), its money and items. Each corpse counts
             once. A loot window opened by Skinning, Herb Gathering or Mining is stored as
             that mob's gathering loot instead.
    Time     Farming time per zone: the time between kills in the same zone, as long as the
             gap is under GAP seconds (longer gaps are travel, vendoring, AFK, and are not
             counted). Kills per hour and gold per hour come from it.
  Storage (FarmScoutDB)
    mobs[npcID]  = { name =, kills =, looted =, money =, items = { [itemID] = count },
                     gathered =, gather = { [itemID] = count }, zone = last zone, level = }
    zones[name]  = { seconds = farming time, kills =, corpses = looted, value = copper looted
                     there (items valued when looted) }
  Valuation (Value.lua), camps from QuestieDB (Spots.lua), window (UI.lua).
]]

ns.GAP = 300 -- seconds: a longer pause between kills in a zone isn't farming time

local DEFAULTS = { mobs = {}, zones = {}, version = 1 }
local frame = CreateFrame("Frame")
ns.frame = frame

function ns.Print(msg) print("|cffe6c34dFarmScout|r: " .. msg) end

-- NPC ID from a creature GUID ("Creature-0-1-2-3-4-npcID-spawnUID"); nil for players, objects...
function ns.NpcID(guid)
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

local function Zone()
  return GetRealZoneText() or "?"
end

local function Mob(id, name)
  local m = ns.db.mobs[id]
  if not m then
    m = { kills = 0, looted = 0, money = 0, items = {}, gathered = 0, gather = {} }
    ns.db.mobs[id] = m
  end
  if name and name ~= "" then m.name = name end
  return m
end
ns.Mob = Mob

-- Kills and farming time ---------------------------------------------------------------
-- Activity = a kill or a newly looted corpse. Farming time grows by the gap since the last
-- activity in the same zone when it is short enough. Corpses count too because combat log
-- access may be restricted on this client (then only looting is seen).
local lastActivity = {} -- [zone] = time of the last activity there (this session)

local function ZoneData(zone)
  local z = ns.db.zones[zone]
  if not z then
    z = { seconds = 0, kills = 0, corpses = 0, value = 0 }
    ns.db.zones[zone] = z
  end
  z.corpses = z.corpses or 0
  return z
end

local function Activity(zone)
  local z = ZoneData(zone)
  local now = GetTime()
  local prev = lastActivity[zone]
  if prev and now - prev <= ns.GAP then z.seconds = z.seconds + (now - prev) end
  lastActivity[zone] = now
  return z
end

local function OnKill(guid, name)
  local id = ns.NpcID(guid)
  if not id then return end
  local zone = Zone()
  local m = Mob(id, name)
  m.kills = m.kills + 1
  m.zone = zone
  local z = Activity(zone)
  z.kills = z.kills + 1
  ns:Changed()
end

-- Loot -------------------------------------------------------------------------------------
local seen = {}       -- [corpse GUID] = true once its loot was recorded (this session)
local reading = false -- one read per loot window
local lastGather = 0  -- time of your last Skinning / Herb Gathering / Mining cast

-- Gathering spells by name (every rank shares it): Skinning, Herb Gathering, Mining.
local GATHER_SPELLS = { 8613, 2366, 2575 }
local gatherNames
local function IsGatherSpell(spellID)
  if not gatherNames then
    gatherNames = {}
    for _, id in ipairs(GATHER_SPELLS) do
      local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id) or GetSpellInfo(id)
      if name then gatherNames[name] = true end
    end
  end
  local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID) or GetSpellInfo(spellID)
  return name and gatherNames[name] or false
end

local function ItemID(link)
  return link and tonumber(link:match("item:(%d+)"))
end

-- One loot window: every slot's source corpses (area loot can hold several) with their share.
-- A window opened by a gathering cast is that mob's gathering loot; a corpse opened again
-- without one was already recorded the first time (everything it held), so it is skipped.
local function ReadLoot()
  if reading then return end
  reading = true
  local gathering = GetTime() - lastGather < 3
  local counted, zoneValue = {}, 0
  for slot = 1, GetNumLootItems() do
    local slotType = GetLootSlotType(slot)
    local item = slotType == Enum.LootSlotType.Item and ItemID(GetLootSlotLink(slot)) or nil
    local sources = { GetLootSourceInfo(slot) }
    for i = 1, #sources, 2 do
      local guid, qty = sources[i], sources[i + 1] or 0
      local id = ns.NpcID(guid)
      if id and (gathering or not seen[guid] or counted[guid]) then
        local m = Mob(id)
        if not counted[guid] then
          counted[guid] = true
          if gathering then
            m.gathered = m.gathered + 1
          else
            m.looted = m.looted + 1
            m.zone = Zone()
            local z = Activity(m.zone)
            z.corpses = z.corpses + 1
          end
        end
        if slotType == Enum.LootSlotType.Money then
          m.money = m.money + qty
          zoneValue = zoneValue + qty
        elseif item then
          local bucket = gathering and m.gather or m.items
          bucket[item] = (bucket[item] or 0) + qty
          zoneValue = zoneValue + qty * (ns:ItemValue(item) or 0)
        end
      end
    end
  end
  if not gathering then
    for guid in pairs(counted) do seen[guid] = true end
  end
  if zoneValue > 0 then
    local z = ZoneData(Zone())
    z.value = z.value + zoneValue
  end
  ns:Changed()
end

-- Events --------------------------------------------------------------------------------
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, ...)
  if event == "ADDON_LOADED" then
    if ... ~= ADDON then return end
    FarmScoutDB = FarmScoutDB or {}
    for k, v in pairs(DEFAULTS) do
      if FarmScoutDB[k] == nil then FarmScoutDB[k] = type(v) == "table" and {} or v end
    end
    ns.db = FarmScoutDB
    self:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
    self:RegisterEvent("LOOT_READY")
    self:RegisterEvent("LOOT_CLOSED")
    self:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
    self:RegisterEvent("PLAYER_TARGET_CHANGED")
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local _, _, spellID = ...
    if IsGatherSpell(spellID) then lastGather = GetTime() end
  elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
    local _, sub, _, _, _, _, _, destGUID, destName = CombatLogGetCurrentEventInfo()
    if sub == "PARTY_KILL" then OnKill(destGUID, destName) end
  elseif event == "LOOT_READY" then
    ReadLoot()
  elseif event == "LOOT_CLOSED" then
    reading = false
  elseif event == "UPDATE_MOUSEOVER_UNIT" or event == "PLAYER_TARGET_CHANGED" then
    -- remember levels of mobs seen, for the window
    local unit = event == "UPDATE_MOUSEOVER_UNIT" and "mouseover" or "target"
    local id = ns.NpcID(UnitGUID(unit))
    local m = id and ns.db.mobs[id]
    if m then
      local level = UnitLevel(unit)
      if level and level > 0 then m.level = level end
      m.name = m.name or UnitName(unit)
    end
  end
end)

-- The window redraws when data changed (UI.lua).
function ns:Changed()
  self.dirty = true
end

SLASH_FARMSCOUT1 = "/farmscout"
SLASH_FARMSCOUT2 = "/fs"
SlashCmdList.FARMSCOUT = function(msg)
  msg = (msg or ""):lower():match("^%s*(.-)%s*$")
  local region, ruleset = msg:match("^market%s+(%a%a)%s+(%a+)$")
  if region then
    ns.db.market = { region = region, ruleset = ruleset }
    ns:Changed()
    ns.Print(("Market prices: %s, %s realms (Blizzard's data via ForeverDB)."):format(region, ruleset))
  elseif msg == "market auto" then
    ns.db.market = nil
    ns:Changed()
    ns.Print("Market prices: region and ruleset from your realm's name again.")
  elseif msg == "reset" then
    StaticPopup_Show("FARMSCOUT_RESET")
  elseif msg == "help" then
    ns.Print("/fs - open the window; /fs reset - forget everything logged; "
      .. "/fs market eu|us normal|pvp|rp|rppvp - which market prices to use (/fs market auto: from the realm name)")
  else
    ns:ToggleWindow()
  end
end

StaticPopupDialogs["FARMSCOUT_RESET"] = {
  text = "FarmScout: forget every kill, loot and zone time logged?",
  button1 = YES,
  button2 = NO,
  OnAccept = function()
    wipe(ns.db.mobs)
    wipe(ns.db.zones)
    ns:Changed()
    ns.Print("Everything logged was forgotten.")
  end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
}
