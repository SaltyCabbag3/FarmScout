local _, ns = ...

--[[
  Sharing logs between FarmScout users.

  A share is one line of text:
    FS1|<contributor>|<unix time>|<mob>~<mob>~...
    mob = npc,looted,money,gathered,level,zone,name;item:quantity:drops,...;item:quantity,...
          (loot items with how many corpses dropped them; then gathering items)
  /fs share opens a window: Export puts your log in the box to copy (Ctrl+A, Ctrl+C) and send;
  Import reads a pasted share (or several, one per line) into the shared layer. Importing a
  contributor again replaces their earlier share. tools/merge_shares.py merges shares and
  SavedVariables files into CommunityData.lua, which ships the shared layer with the addon.
]]

local VERSION = "FS1"

local function Clean(s)
  return (tostring(s or ""):gsub("[|~;,:]", " "))
end

local function EncodeMob(npc, m)
  local items, gather = {}, {}
  for item, q in pairs(m.items or {}) do
    items[#items + 1] = ("%d:%d:%d"):format(item, q, m.hits and m.hits[item] or math.min(q, m.looted or q))
  end
  for item, q in pairs(m.gather or {}) do gather[#gather + 1] = ("%d:%d"):format(item, q) end
  return ("%d,%d,%d,%d,%d,%s,%s;%s;%s"):format(npc, m.looted or 0, m.money or 0, m.gathered or 0, m.level or 0,
    Clean(m.zone), Clean(m.name or (ns.db.names and ns.db.names[npc])), table.concat(items, ","), table.concat(gather, ","))
end

-- Nodes and chests: "o<id>,opened,money,kind,zone,name;item:qty:hits,..." (readers before 0.4
-- skip them: their ID isn't a number).
local function EncodeObject(id, o)
  local items = {}
  for item, q in pairs(o.items or {}) do
    items[#items + 1] = ("%d:%d:%d"):format(item, q, o.hits and o.hits[item] or math.min(q, o.opened or q))
  end
  return ("o%d,%d,%d,%s,%s,%s;%s"):format(id, o.opened or 0, o.money or 0, Clean(o.kind), Clean(o.zone), Clean(o.name),
    table.concat(items, ","))
end

-- Your log as a share string.
function ns:ExportShare()
  local entries, mobs = {}, 0
  for npc, m in pairs(self.db.mobs) do
    if (m.looted or 0) > 0 or (m.gathered or 0) > 0 then
      entries[#entries + 1] = EncodeMob(npc, m)
      mobs = mobs + 1
    end
  end
  for id, o in pairs(self.db.objects or {}) do
    if (o.opened or 0) > 0 then entries[#entries + 1] = EncodeObject(id, o) end
  end
  return ("%s|%s|%d|%s"):format(VERSION, self:Contributor(), time(), table.concat(entries, "~")), mobs,
    #entries - mobs
end

-- A share string -> { id =, at =, mobs = { [npc] = { looted, money, gathered, level, zone, name,
-- items, hits, gather } } }, or nil.
function ns.ParseShare(text)
  if type(text) ~= "string" then return nil end
  local version, id, at, body = text:match("^%s*(FS%d+)|([%w]+)|(%d+)|(.-)%s*$")
  if version ~= VERSION then return nil end
  local log = { id = id, at = tonumber(at), mobs = {}, objects = {} }
  for entry in body:gmatch("[^~]+") do
    local obj, head, items = entry:match("^o(%d+),([^;]*);?(.*)$")
    if obj then
      local opened, money, kind, zone, name = strsplit(",", head or "")
      local o = { opened = tonumber(opened) or 0, money = tonumber(money) or 0, kind = kind ~= "" and kind or nil,
                  zone = zone ~= "" and zone or nil, name = name ~= "" and name or nil, items = {}, hits = {} }
      for item, q, h in (items or ""):gmatch("(%d+):(%d+):(%d+)") do
        o.items[tonumber(item)], o.hits[tonumber(item)] = tonumber(q), tonumber(h)
      end
      log.objects[tonumber(obj)] = o
    end
  end
  for mob in body:gmatch("[^~]+") do
    local head, items, gather = mob:match("^([^;]*);([^;]*);?(.*)$")
    local npc, looted, money, gathered, level, zone, name = strsplit(",", head or "")
    npc = tonumber(npc)
    if npc then
      local m = { looted = tonumber(looted) or 0, money = tonumber(money) or 0, gathered = tonumber(gathered) or 0,
                  level = tonumber(level) ~= 0 and tonumber(level) or nil, zone = zone ~= "" and zone or nil,
                  name = name ~= "" and name or nil, items = {}, hits = {}, gather = {} }
      for item, q, h in (items or ""):gmatch("(%d+):(%d+):(%d+)") do
        m.items[tonumber(item)], m.hits[tonumber(item)] = tonumber(q), tonumber(h)
      end
      for item, q in (gather or ""):gmatch("(%d+):(%d+)") do m.gather[tonumber(item)] = tonumber(q) end
      log.mobs[npc] = m
    end
  end
  return log
end

-- Reads every share line in `text` into the shared layer; returns imported, skipped (own or bad).
function ns:ImportShares(text)
  self.db.shared = self.db.shared or {}
  local imported, skipped = 0, 0
  for line in (text or ""):gmatch("[^\r\n]+") do
    local log = ns.ParseShare(line)
    if log and log.id ~= self:Contributor() then
      log.raw = nil
      self.db.shared[log.id] = log
      imported = imported + 1
    elseif line:match("%S") then
      skipped = skipped + 1
    end
  end
  self:Changed()
  return imported, skipped
end

-- Window ------------------------------------------------------------------------------------
local win
local function Build()
  win = CreateFrame("Frame", "FarmScoutShareFrame", UIParent, "BackdropTemplate")
  win:SetSize(560, 360)
  win:SetPoint("CENTER", 0, 40)
  win:SetFrameStrata("DIALOG")
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  win:SetBackdropColor(0.05, 0.05, 0.07, 0.97)
  table.insert(UISpecialFrames, "FarmScoutShareFrame")
  local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText("FarmScout: share logs")
  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -2, -2)
  local help = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  help:SetPoint("TOPLEFT", 14, -32)
  help:SetPoint("RIGHT", -14, 0)
  help:SetJustifyH("LEFT")
  help:SetText("Export: your log appears below, selected; press Ctrl+C and send it. Import: paste other "
    .. "players' shares (one per line) and click Import. A contributor imported again replaces their old share.")

  local scroll = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 14, -62)
  scroll:SetPoint("BOTTOMRIGHT", -34, 44)
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetMaxLetters(0)
  box:SetAutoFocus(false)
  box:SetFontObject(ChatFontNormal)
  box:SetWidth(500)
  box:SetScript("OnEscapePressed", box.ClearFocus)
  scroll:SetScrollChild(box)
  win.box = box

  local status = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  status:SetPoint("BOTTOMLEFT", 14, 16)
  win.status = status
  local export = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  export:SetSize(90, 22)
  export:SetPoint("BOTTOMRIGHT", -110, 12)
  export:SetText("Export")
  export:SetScript("OnClick", function()
    local text, n, objects = ns:ExportShare()
    box:SetText(text)
    box:SetFocus()
    box:HighlightText()
    status:SetText(("Your log: %d mobs, %d nodes and chests. Ctrl+C to copy."):format(n, objects))
  end)
  local import = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  import:SetSize(90, 22)
  import:SetPoint("LEFT", export, "RIGHT", 4, 0)
  import:SetText("Import")
  import:SetScript("OnClick", function()
    local imported, skipped = ns:ImportShares(box:GetText())
    local n = 0
    for _ in pairs(ns:SharedLogs()) do n = n + 1 end
    status:SetText(("Imported %d share(s)%s; %d contributors in the shared layer."):format(imported,
      skipped > 0 and (", skipped %d (yours or not a share)"):format(skipped) or "", n))
    box:SetText("")
  end)
end

function ns:ToggleShare()
  if not win then Build() end
  win:SetShown(not win:IsShown())
  if win:IsShown() then
    local n = 0
    for _ in pairs(ns:SharedLogs()) do n = n + 1 end
    win.status:SetText(("%d contributors in the shared layer. Your ID: %s"):format(n, ns:Contributor()))
  end
end
