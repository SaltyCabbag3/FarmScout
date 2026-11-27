local _, ns = ...

--[[
  Zones from QuestieDB (Forever's NPC data: spawn points per zone, levels, faction).
  Built once in the background (QuestieDB holds thousands of NPCs): for every zone, the hostile
  NPCs with spawns there, their level range, number of spawn points (camp size) and where (the
  middle of their points). Zones and dungeons are QuestieDB area IDs, named by the game.
  Mobs and objects logged in a zone QuestieDB doesn't place there are added by the window.
]]

local index      -- { zones = { [area] = { area, name, mobs = { rows } } }, byName = { [name] = area } }
local building
local waiting = {}

local function DB() return LibQuestieDB end

function ns:QuestieAvailable()
  return DB() ~= nil and DB().Npc ~= nil
end

-- A level QuestieDB gives, or 0 when unknown or a placeholder (-1, 9999: scaled or special NPCs).
local MAX_LEVEL = 63
local function Level(v)
  v = tonumber(v) or 0
  return (v >= 1 and v <= MAX_LEVEL) and v or 0
end

local function AreaName(id)
  return C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(id) or nil
end

-- The index, or nil while it is built (onDone runs when it is ready).
function ns:ZoneIndex(onDone)
  if index then return index end
  if onDone then waiting[#waiting + 1] = onDone end
  if building or not self:QuestieAvailable() then return nil end
  building = true
  local Npc = DB().Npc
  local ids = Npc.GetAllIds()
  local zones, byName = {}, {}
  local i = 0
  local function Step()
    local stop = math.min(i + 400, #ids)
    for k = i + 1, stop do
      local id = ids[k]
      local ok, spawns = pcall(Npc.spawns, id)
      if ok and type(spawns) == "table" then
        local friendly = Npc.friendlyToFaction and Npc.friendlyToFaction(id)
        if not friendly then
          for area, points in pairs(spawns) do
            if type(points) == "table" and #points > 0 then
              local z = zones[area]
              if not z then
                local name = AreaName(area)
                z = { area = area, name = name or ("Area " .. area), mobs = {} }
                zones[area] = z
                if name and not byName[name] then byName[name] = area end
              end
              local sx, sy = 0, 0
              for _, p in ipairs(points) do sx, sy = sx + (p[1] or 0), sy + (p[2] or 0) end
              z.mobs[#z.mobs + 1] = {
                id = id, name = Npc.name(id) or ("NPC " .. id), minLevel = Level(Npc.minLevel(id)),
                maxLevel = Level(Npc.maxLevel(id)), rank = Npc.rank(id) or 0, spawns = #points,
                x = sx / #points, y = sy / #points,
              }
            end
          end
        end
      end
    end
    i = stop
    if i < #ids then
      C_Timer.After(0, Step)
    else
      index = { zones = zones, byName = byName }
      building = false
      local calls = waiting
      waiting = {}
      for _, fn in ipairs(calls) do fn() end
    end
  end
  Step()
  return nil
end

-- The QuestieDB zone for a name the game shows (GetRealZoneText, a dungeon's name), or nil.
function ns:ZoneByName(name)
  local idx = self:ZoneIndex()
  local area = idx and name and idx.byName[name]
  return area and idx.zones[area] or nil
end
