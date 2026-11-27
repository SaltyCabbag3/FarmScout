local ADDON, ns = ...

--[[
  FarmScout: what farming is worth, measured by you.

  Logging (this file; always on, session or not)
    Loot     LOOT_READY: every slot's source (GetLootSourceInfo, so area loot of several
             corpses is split correctly), its money and items. What opened the window decides
             the source:
               corpse      a creature, opened without a special cast (each corpse once)
               gather      a creature opened by Skinning, Herb Gathering or Mining
               pickpocket  a creature opened by Pick Pocket
               node        a game object opened by Mining or Herb Gathering
               chest       any other game object (chests, crates, lockboxes on the ground...)
               fishing     the game says it is fishing loot (IsFishingLoot)
               container   an item opened from your bags (clams, lockboxes, bags of loot)
               other       a loot window with no source
             Disenchanting is skipped (it turns loot into other loot, it isn't income).
    Kills    this client doesn't let addons register for the combat log (a protected action),
             so kills come from: the "X dies, you gain N experience" line (a full-XP kill;
             the creature found by name among those seen), mobs seen dying (target or
             nameplate, tapped by you or your group), and looted corpses. Per creature the
             count is the larger of XP lines and dead or looted corpses (by GUID).
    Names    of every creature targeted, moused over or shown on a nameplate (names), and of
             the object a cast was aimed at (UNIT_SPELLCAST_SENT), for nodes and chests.
  Sessions (Sessions.lua): while one runs, everything above is also added to it.
  Storage (FarmScoutDB)
    mobs[npcID]    = { name, looted, money, items = { [item] = qty }, hits = { [item] = corpses
                       that dropped it }, gathered, gather = {}, picked, pickMoney, pick = {},
                       kills (XP lines), seenDead, zone = last zone, level }
    objects[objID] = { name, kind = node|chest, opened, money, items, hits, zone }
    fishing[zone]  = { casts, items }
    names[npcID]   = name; sessions = { ... }; shared/contributor (Share.lua, Layers.lua)
  Valuation (Value.lua), zones from QuestieDB (Zones.lua), window (UI.lua).
]]

local DEFAULTS = { mobs = {}, objects = {}, fishing = {}, names = {}, sessions = {}, version = 2 }
local frame = CreateFrame("Frame")
ns.frame = frame

function ns.Print(msg) print("|cffe6c34dFarmScout|r: " .. msg) end

local function Readable(v)
  return v ~= nil and not (issecretvalue and issecretvalue(v))
end
ns.Readable = Readable

-- GUID kind and ID: "Creature-0-1-2-3-4-npcID-spawnUID", "GameObject-...-objectID-...", "Item-...".
local function GuidKind(guid)
  if type(guid) ~= "string" or not Readable(guid) then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  return kind, tonumber(id)
end

function ns.NpcID(guid)
  local kind, id = GuidKind(guid)
  if kind == "Creature" or kind == "Vehicle" then return id end
end

local function Zone()
  return GetRealZoneText() or "?"
end
ns.Zone = Zone

-- Names and levels of mobs seen --------------------------------------------------------------
local seenLevel = {}  -- [npc] = level (this login)
local recentByName = {} -- [name] = { id, time, clash } creatures seen lately, for the XP line

local function SeeUnit(unit)
  local guid = UnitGUID(unit)
  if not Readable(guid) then return end
  local id = ns.NpcID(guid)
  if not id then return end
  local name, level = UnitName(unit), UnitLevel(unit)
  if Readable(name) and name ~= "" then
    ns.db.names[id] = name
    local r = recentByName[name]
    local now = GetTime()
    if r and r.id ~= id and now - r.time < 60 then r.clash = now end
    if not r then r = {} recentByName[name] = r end
    r.id, r.time = id, now
  end
  if Readable(level) and level > 0 then seenLevel[id] = level end
  local m = ns.db.mobs[id]
  if m then
    m.name = m.name or ns.db.names[id]
    if seenLevel[id] then m.level = seenLevel[id] end
  end
end

local function Mob(id, name)
  local m = ns.db.mobs[id]
  if not m then
    m = { looted = 0, money = 0, items = {}, hits = {}, gathered = 0, gather = {} }
    ns.db.mobs[id] = m
  end
  if name and name ~= "" then m.name = name end
  m.name = m.name or ns.db.names[id]
  m.level = m.level or seenLevel[id]
  m.hits = m.hits or {}
  return m
end
ns.Mob = Mob

local function Object(id, kind, name)
  local o = ns.db.objects[id]
  if not o then
    o = { kind = kind, opened = 0, money = 0, items = {}, hits = {} }
    ns.db.objects[id] = o
  end
  if kind == "node" then o.kind = "node" end -- a node opened once without a cast stays a node
  if name and name ~= "" then o.name = name end
  return o
end

-- A mob's name: as logged, as seen in game, from QuestieDB, else "NPC <id>".
function ns:MobName(id, known)
  if known and known ~= "" then return known end
  local name = self.db.names[id]
  if not name and LibQuestieDB and LibQuestieDB.Npc and LibQuestieDB.Npc.name then
    local ok, qname = pcall(LibQuestieDB.Npc.name, id)
    if ok and qname then name = qname end
  end
  return name or ("NPC " .. tostring(id))
end

function ns:ObjectName(id, known)
  if known and known ~= "" then return known end
  local o = self.db.objects[id]
  if o and o.name then return o.name end
  if LibQuestieDB and LibQuestieDB.Object and LibQuestieDB.Object.name then
    local ok, qname = pcall(LibQuestieDB.Object.name, id)
    if ok and qname then return qname end
  end
  return "Object " .. tostring(id)
end

-- Kills ------------------------------------------------------------------------------------
local killed = {} -- [creature GUID] = true once counted dead or looted (this login)

local function DeadOrLooted(guid, id, how)
  if killed[guid] then return end
  killed[guid] = true
  local m = Mob(id)
  if how == "dead" then m.seenDead = (m.seenDead or 0) + 1 end
  ns:Changed(false)
  ns:SessionKill(id, "guid")
end

-- A unit that is dead now: a kill if it wasn't friendly and was tapped by you or your group.
local function WatchUnit(unit)
  local guid = UnitGUID(unit)
  if not Readable(guid) or killed[guid] then return end
  local id = ns.NpcID(guid)
  if not id then return end
  local ok, dead = pcall(UnitIsDead, unit)
  if not ok or not Readable(dead) or not dead then return end
  local ok2, denied = pcall(UnitIsTapDenied, unit)
  if not ok2 or not Readable(denied) or denied then return end
  local ok3, friend = pcall(UnitIsFriend, "player", unit)
  if not ok3 or not Readable(friend) or friend then return end
  DeadOrLooted(guid, id, "dead")
end

-- "%s dies, you gain %d experience." as a pattern (from the client's own format string).
local xpPattern
local function XPPattern()
  if xpPattern == nil then
    local fmt = COMBATLOG_XPGAIN_FIRSTPERSON or "%s dies, you gain %d experience."
    local head = fmt:match("^(.-%%d)") or fmt
    head = head:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
    xpPattern = "^" .. head:gsub("%%s", "(.-)"):gsub("%%d", "%%d+")
  end
  return xpPattern
end

local function XPLine(msg)
  if not Readable(msg) then return end
  local name = msg:match(XPPattern())
  local r = name and recentByName[name]
  if not r or GetTime() - r.time > 600 or (r.clash and GetTime() - r.clash < 60) then return end
  local m = Mob(r.id)
  m.kills = (m.kills or 0) + 1
  ns:SessionKill(r.id, "xp")
end

-- Loot -------------------------------------------------------------------------------------
local seen = {}       -- [source GUID] = true once its loot was recorded (this login)
local reading = false -- one read per loot window
local cast = { kind = nil, at = 0, target = nil, targetAt = 0 } -- your last special cast

-- Special casts by spell name (every rank shares it).
local CAST_SPELLS = {
  gather = { 8613, 2366, 2575 }, -- Skinning, Herb Gathering, Mining
  pick = { 921 },                -- Pick Pocket
  disenchant = { 13262 },        -- Disenchant
}
local castByName
local function SpellName(id)
  return C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id) or (GetSpellInfo and GetSpellInfo(id))
end
local function CastKind(spellID)
  if not castByName then
    castByName = {}
    for kind, ids in pairs(CAST_SPELLS) do
      for _, id in ipairs(ids) do
        local name = SpellName(id)
        if name then castByName[name] = kind end
      end
    end
  end
  local name = SpellName(spellID)
  return name and castByName[name]
end

local function ItemID(link)
  return link and tonumber(link:match("item:(%d+)"))
end

-- Where a loot window's source goes: kind, key ("mob:123"), id.
local function Classify(guid, fishing, special)
  if fishing then return "fishing", "fishing", nil end
  local kind, id = GuidKind(guid)
  if kind == "Creature" or kind == "Vehicle" then
    if special == "pick" then return "pickpocket", "pick:" .. id, id end
    if special == "gather" then return "gather", "gather:" .. id, id end
    return "corpse", "mob:" .. id, id
  elseif kind == "GameObject" then
    if special == "gather" then return "node", "obj:" .. id, id end
    return "chest", "obj:" .. id, id
  elseif kind == "Item" then
    return "container", "container", nil
  end
  return "other", "other", nil
end

-- One loot window. A source opened again without a fresh special cast was already recorded
-- the first time (everything it held), so it is skipped.
local function ReadLoot()
  if reading then return end
  reading = true
  local now = GetTime()
  local special = now - cast.at < 3 and cast.kind or nil
  if special == "disenchant" then return end
  local fishing = IsFishingLoot and IsFishingLoot() or false
  local targetName = now - cast.targetAt < 6 and cast.target or nil
  local zone = Zone()
  local counted = {} -- [guid or key] = true: sources counted in this window
  local touched, mobs = false, {}
  for slot = 1, GetNumLootItems() do
    local slotType = GetLootSlotType(slot)
    local item = slotType == Enum.LootSlotType.Item and ItemID(GetLootSlotLink(slot)) or nil
    local money = slotType == Enum.LootSlotType.Money
    local sources = { GetLootSourceInfo(slot) }
    if #sources == 0 then
      -- no source (rare): items count, money can't be read as a number here
      local _, _, qty = GetLootSlotInfo(slot)
      sources = { "none", money and 0 or (qty or 1) }
    end
    for i = 1, #sources, 2 do
      local guid, qty = sources[i], sources[i + 1] or 0
      local kind, key, id = Classify(guid, fishing, special)
      local fresh = fishing or special or guid == "none" or not seen[guid] or counted[guid]
      if fresh then
        local first = not counted[guid]
        counted[guid] = true
        touched = true
        local m, o
        if id and (kind == "corpse" or kind == "gather" or kind == "pickpocket") then mobs[id] = true end
        if kind == "corpse" then
          m = Mob(id)
          if first then
            m.looted = m.looted + 1
            m.zone = zone
            DeadOrLooted(guid, id, "looted")
          end
        elseif kind == "gather" then
          m = Mob(id)
          if first then m.gathered = m.gathered + 1 end
        elseif kind == "pickpocket" then
          m = Mob(id)
          m.pick = m.pick or {}
          if first then m.picked = (m.picked or 0) + 1 end
        elseif kind == "node" or kind == "chest" then
          o = Object(id, kind, targetName)
          if first then
            o.opened = o.opened + 1
            o.zone = zone
          end
        elseif kind == "fishing" then
          local f = ns.db.fishing[zone] or { casts = 0, items = {} }
          ns.db.fishing[zone] = f
          if first then f.casts = f.casts + 1 end
          if item then f.items[item] = (f.items[item] or 0) + qty end
        end
        if money then
          if kind == "corpse" then m.money = m.money + qty
          elseif kind == "pickpocket" then m.pickMoney = (m.pickMoney or 0) + qty
          elseif o then o.money = o.money + qty end
        elseif item then
          if kind == "corpse" then
            m.items[item] = (m.items[item] or 0) + qty
            m.hits[item] = (m.hits[item] or 0) + 1
          elseif kind == "gather" then
            m.gather[item] = (m.gather[item] or 0) + qty
          elseif kind == "pickpocket" then
            m.pick[item] = (m.pick[item] or 0) + qty
          elseif o then
            o.items[item] = (o.items[item] or 0) + qty
            o.hits[item] = (o.hits[item] or 0) + 1
          end
        end
        local name = id and (kind == "node" or kind == "chest") and (o.name or targetName) or nil
        ns:SessionLoot(kind, key, id, name, first, money and qty or 0, item, not money and qty or 0, zone)
      end
    end
  end
  if not special and not fishing then
    for guid in pairs(counted) do seen[guid] = true end
  end
  if touched then
    for id in pairs(mobs) do ns:InvalidateStats(id) end
    ns:Changed(false)
  end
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
    FarmScoutDB.zones = nil -- farming time per zone (before sessions): no longer used
    ns.db = FarmScoutDB
    ns:SessionLoaded()
    -- No COMBAT_LOG_EVENT_UNFILTERED: registering it is a protected action on this client
    -- (ADDON_ACTION_FORBIDDEN).
    self:RegisterEvent("LOOT_READY")
    self:RegisterEvent("LOOT_CLOSED")
    self:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
    self:RegisterEvent("PLAYER_TARGET_CHANGED")
    self:RegisterEvent("NAME_PLATE_UNIT_ADDED")
    self:RegisterEvent("UNIT_HEALTH")
    self:RegisterEvent("CHAT_MSG_COMBAT_XP_GAIN")
    self:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    self:RegisterEvent("PLAYER_LOGOUT")
    self:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
  elseif event == "UNIT_SPELLCAST_SENT" then
    local _, target, _, spellID = ...
    if Readable(target) and target ~= "" then cast.target, cast.targetAt = target, GetTime() end
    local kind = Readable(spellID) and CastKind(spellID)
    if kind then cast.kind, cast.at = kind, GetTime() end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local _, _, spellID = ...
    local kind = Readable(spellID) and CastKind(spellID)
    if kind then cast.kind, cast.at = kind, GetTime() end
  elseif event == "LOOT_READY" then
    ReadLoot()
  elseif event == "LOOT_CLOSED" then
    reading = false
  elseif event == "UPDATE_MOUSEOVER_UNIT" then
    SeeUnit("mouseover")
  elseif event == "PLAYER_TARGET_CHANGED" then
    SeeUnit("target")
    WatchUnit("target")
  elseif event == "NAME_PLATE_UNIT_ADDED" then
    SeeUnit((...))
  elseif event == "UNIT_HEALTH" then
    local unit = ...
    if unit == "target" or (type(unit) == "string" and unit:find("^nameplate")) then WatchUnit(unit) end
  elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
    XPLine((...))
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    ns.dirty = true
  elseif event == "PLAYER_LOGOUT" then
    ns:SessionLogout()
  end
end)

-- The window redraws when data changed (UI.lua). Changed(npc): that mob's data changed;
-- Changed(false): nothing a mob's value depends on (sessions, kills, nodes); Changed(): anything
-- may have (imports, reset, market), so every cached mob value is worked out again.
ns.changeGen = 0
function ns:Changed(npc)
  if npc == nil then
    if self.InvalidateStats then self:InvalidateStats() end
  elseif npc then
    self:InvalidateStats(npc)
  end
  self.dirty = true
  self.changeGen = self.changeGen + 1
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
  elseif msg == "start" then
    ns:SessionStart()
  elseif msg == "pause" or msg == "resume" then
    ns:SessionPause()
  elseif msg == "stop" then
    ns:SessionStop()
  elseif msg == "share" then
    ns:ToggleShare()
  elseif msg == "reset" then
    StaticPopup_Show("FARMSCOUT_RESET")
  elseif msg == "help" then
    ns.Print("/fs - open the window; /fs start | pause | stop - farming session; /fs share - export your log / "
      .. "import others'; /fs reset - forget your log (sessions stay); /fs market eu|us normal|pvp|rp|rppvp - which "
      .. "market prices to use (/fs market auto: from the realm name)")
  else
    ns:ToggleWindow()
  end
end

StaticPopupDialogs["FARMSCOUT_RESET"] = {
  text = "FarmScout: forget every kill and loot logged (mobs, nodes, chests, fishing)? Sessions stay.",
  button1 = YES,
  button2 = NO,
  OnAccept = function()
    wipe(ns.db.mobs)
    wipe(ns.db.objects)
    wipe(ns.db.fishing)
    ns:Changed()
    ns.Print("Everything logged was forgotten.")
  end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
}
