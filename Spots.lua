local _, ns = ...

--[[
  Camps from QuestieDB (Forever's NPC data: spawn points per zone, levels, faction).
  For the zone you are in: every hostile NPC with spawns there, its level range, how many
  spawn points it has (camp size), roughly where (the middle of its points), and what your
  own log says it is worth. Built in the background the first time a zone is asked for
  (QuestieDB holds thousands of NPCs), then kept for the session.
]]

local areaByName   -- [localized zone name] = QuestieDB area ID
local zoneCache = {} -- [area ID] = { npc rows } once built
local building

local function DB() return LibQuestieDB end

-- QuestieDB's zones are area IDs; match them to the zone name the game shows.
local function AreaID(zoneName)
  local db = DB()
  if not db or not db.Enum or not db.Enum.zoneIDs then return nil end
  if not areaByName then
    areaByName = {}
    for _, id in pairs(db.Enum.zoneIDs) do
      local name = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(id)
      if name and not areaByName[name] then areaByName[name] = id end
    end
  end
  return areaByName[zoneName]
end

function ns:QuestieAvailable()
  return DB() ~= nil and DB().Npc ~= nil
end

-- Rows for a zone, or nil while building (onDone is called when ready).
function ns:ZoneSpots(zoneName, onDone)
  local area = AreaID(zoneName)
  if not area then return nil, "QuestieDB has no zone named " .. tostring(zoneName) end
  if zoneCache[area] then return zoneCache[area] end
  if building then return nil, "building" end
  local Npc = DB().Npc
  local ids = Npc.GetAllIds()
  local rows, i = {}, 0
  building = true
  local function Step()
    local stop = math.min(i + 400, #ids)
    for k = i + 1, stop do
      local id = ids[k]
      local spawns = Npc.spawns(id)
      local points = spawns and spawns[area]
      if points and #points > 0 and not Npc.friendlyToFaction(id) then
        local sx, sy = 0, 0
        for _, p in ipairs(points) do sx, sy = sx + p[1], sy + p[2] end
        rows[#rows + 1] = {
          id = id, name = Npc.name(id) or ("NPC " .. id), minLevel = Npc.minLevel(id) or 0,
          maxLevel = Npc.maxLevel(id) or 0, rank = Npc.rank(id) or 0, spawns = #points,
          x = sx / #points, y = sy / #points,
        }
      end
    end
    i = stop
    if i < #ids then
      C_Timer.After(0, Step)
    else
      zoneCache[area] = rows
      building = false
      if onDone then onDone() end
    end
  end
  Step()
  return nil, "building"
end
