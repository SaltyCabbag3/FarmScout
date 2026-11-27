local _, ns = ...

--[[
  Mob filter (FarmScoutDB.filter), set in the panel the window's Filter button opens:
    level      from / to: a mob passes when its level range overlaps; a mob whose level is
               unknown (QuestieDB's -1 / 9999 placeholders) is left out while a range is set
    kinds      normal, elite, rare, boss (dungeon bosses from ForeverDB and world bosses);
               a rare elite needs both elite and rare ticked
    data only  only mobs with drop or money data
  The Mobs, My log, Zones and Dungeons lists and their pages count only the mobs that pass:
  a zone's or instance's values are worked out again from them.
]]

local DEFAULT = { normal = true, elite = true, rare = true, boss = true, dataOnly = false }
ns.filterGen = 0

function ns:Filter()
  local f = self.db.filter
  if not f then
    f = {}
    for k, v in pairs(DEFAULT) do f[k] = v end
    self.db.filter = f
  end
  return f
end

function ns:FilterChanged()
  self.filterGen = self.filterGen + 1
  self.dirty = true
  if self.Refresh then self:Refresh() end
end

-- "boss", "rareelite", "elite", "rare" or "normal".
function ns:MobKind(m)
  if m.boss or m.rank == 3 then return "boss" end
  if m.rank == 2 then return "rareelite" end
  if m.rank == 1 then return "elite" end
  if m.rank == 4 then return "rare" end
  return "normal"
end

local KIND_TEXT = { boss = "|cffff4040boss|r", rareelite = "|cffc080ffrare elite|r", elite = "|cffff8040elite|r",
                    rare = "|cffc0c0ffrare|r", normal = "normal" }
function ns:KindText(m) return KIND_TEXT[self:MobKind(m)] end

-- Does a mob { minLevel, maxLevel, rank, boss, value } pass the filter?
function ns:MobPasses(m)
  local f = self:Filter()
  local kind = self:MobKind(m)
  if kind == "boss" and not f.boss then return false end
  if kind == "elite" and not f.elite then return false end
  if kind == "rare" and not f.rare then return false end
  if kind == "rareelite" and not (f.elite and f.rare) then return false end
  if kind == "normal" and not f.normal then return false end
  if f.minLevel or f.maxLevel then
    local lo = (m.minLevel or 0) > 0 and m.minLevel or (m.maxLevel or 0)
    local hi = (m.maxLevel or 0) > 0 and m.maxLevel or lo
    if lo == 0 then return false end
    if f.minLevel and hi < f.minLevel then return false end
    if f.maxLevel and lo > f.maxLevel then return false end
  end
  if f.dataOnly and not m.value then return false end
  return true
end

function ns:FilterActive()
  local f = self:Filter()
  return f.minLevel or f.maxLevel or not (f.normal and f.elite and f.rare and f.boss) or f.dataOnly
end

-- Short description of the filter, or nil when everything passes.
function ns:FilterText()
  if not self:FilterActive() then return nil end
  local f = self:Filter()
  local parts = {}
  if f.minLevel or f.maxLevel then
    parts[#parts + 1] = ("lvl %s-%s"):format(f.minLevel or "1", f.maxLevel or "63")
  end
  for _, k in ipairs({ "normal", "elite", "rare", "boss" }) do
    if not f[k] then parts[#parts + 1] = "no " .. (k == "boss" and "bosses" or k) end
  end
  if f.dataOnly then parts[#parts + 1] = "with data" end
  return table.concat(parts, ", ")
end

-- Panel -----------------------------------------------------------------------------------
local panel

local function Check(parent, label, key, y)
  local b = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  b:SetSize(24, 24)
  b:SetPoint("TOPLEFT", 12, y)
  local text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("LEFT", b, "RIGHT", 2, 0)
  text:SetText(label)
  b:SetScript("OnClick", function(self)
    ns:Filter()[key] = self:GetChecked() and true or false
    ns:FilterChanged()
  end)
  b.key = key
  return b
end

local function LevelBox(parent, key, x)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(34, 20)
  e:SetPoint("TOPLEFT", x, -34)
  e:SetAutoFocus(false)
  e:SetNumeric(true)
  e:SetMaxLetters(2)
  e:SetScript("OnTextChanged", function(self, userInput)
    if not userInput then return end
    local v = tonumber(self:GetText())
    ns:Filter()[key] = v and v > 0 and v or nil
    ns:FilterChanged()
  end)
  e:SetScript("OnEnterPressed", e.ClearFocus)
  e:SetScript("OnEscapePressed", e.ClearFocus)
  e.key = key
  return e
end

local function Sync()
  local f = ns:Filter()
  panel.from:SetText(f.minLevel and tostring(f.minLevel) or "")
  panel.to:SetText(f.maxLevel and tostring(f.maxLevel) or "")
  for _, c in ipairs(panel.checks) do c:SetChecked(f[c.key] and true or false) end
end

function ns:ToggleFilterPanel(anchor)
  if not panel then
    panel = CreateFrame("Frame", "FarmScoutFilterFrame", anchor, "BackdropTemplate")
    panel:SetSize(190, 236)
    panel:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 2, 0)
    panel:SetFrameStrata("HIGH")
    panel:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                        edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    panel:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -12)
    title:SetText("Mob filter")
    local lv = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lv:SetPoint("TOPLEFT", 12, -38)
    lv:SetText("Level")
    panel.from = LevelBox(panel, "minLevel", 56)
    local dash = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    dash:SetPoint("TOPLEFT", 98, -38)
    dash:SetText("to")
    panel.to = LevelBox(panel, "maxLevel", 120)
    panel.checks = {
      Check(panel, "Normal", "normal", -62), Check(panel, "Elite", "elite", -86), Check(panel, "Rare", "rare", -110),
      Check(panel, "Bosses (dungeon and world)", "boss", -134), Check(panel, "Only mobs with drop data", "dataOnly", -158),
    }
    local reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    reset:SetSize(80, 22)
    reset:SetPoint("BOTTOMLEFT", 12, 12)
    reset:SetText("Reset")
    reset:SetScript("OnClick", function()
      ns.db.filter = nil
      Sync()
      ns:FilterChanged()
    end)
    local close = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    close:SetSize(80, 22)
    close:SetPoint("BOTTOMRIGHT", -12, 12)
    close:SetText("Close")
    close:SetScript("OnClick", function() panel:Hide() end)
    panel:Hide()
  end
  panel:SetShown(not panel:IsShown())
  if panel:IsShown() then Sync() end
end
