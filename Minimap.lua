local _, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

-- Minimap button, with Beast Training's icon: the standard LibDBIcon button most addons use.
-- Left-click: open the options (right-click does nothing). LibDBIcon handles
-- dragging around the minimap and remembers the spot. It can't open Beast Training itself: only
-- Blizzard's secure buttons may cast a spell, and the game won't attach those to the minimap.
-- Saved account-wide in BeastTrainerDB.minimap (LibDBIcon's hide / minimapPos).

local MB = {}
ns.Minimap = MB

local NAME = "EnhancedBeastTrainer"
local BEAST_TRAINING_ID = 5149
local FALLBACK_ICON = "Interface\\Icons\\Ability_Hunter_BeastCall02"

local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
local DBIcon = LibStub and LibStub("LibDBIcon-1.0", true)

local function settings()
  ns.db.minimap = ns.db.minimap or {}
  return ns.db.minimap
end

local launcher = LDB and LDB:NewDataObject(NAME, {
  type = "launcher",
  label = "Enhanced Beast Trainer",
  icon = FALLBACK_ICON,
  OnClick = function(_, mouseButton)
    if mouseButton == "LeftButton" then
      ns.Options.Open()
    elseif mouseButton == "RightButton" then
      ns.Window.OpenWithoutTrainer()
    end
  end,
  OnTooltipShow = function(tooltip)
    tooltip:AddLine(ns.AddonTitle)
    tooltip:AddDoubleLine("Left-click", "Options", 1, 0.82, 0, 1, 1, 1)
    tooltip:AddDoubleLine("Right-click", "Training window, also with no pet out", 1, 0.82, 0, 1, 1, 1)
    tooltip:AddDoubleLine("Drag", "Move around the minimap", 1, 0.82, 0, 1, 1, 1)
    tooltip:AddLine(" ")
    tooltip:AddLine("Open Beast Training from your spellbook (or an action bar).", 0.75, 0.75, 0.75, true)
  end,
})

function MB.IsShown() return not (ns.db and settings().hide) end

function MB.SetShown(shown)
  settings().hide = not shown or nil
  if DBIcon then
    if shown then DBIcon:Show(NAME) else DBIcon:Hide(NAME) end
  end
  return true
end

function MB.ResetPosition()
  settings().minimapPos = nil
  if DBIcon then DBIcon:Refresh(NAME, settings()) end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
  if not (ns.db and launcher and DBIcon) then return end
  launcher.icon = ns.SpellIcon(BEAST_TRAINING_ID) or FALLBACK_ICON
  local s = settings()
  s.angle = nil -- from the earlier secure button
  DBIcon:Register(NAME, launcher, s)
end)
