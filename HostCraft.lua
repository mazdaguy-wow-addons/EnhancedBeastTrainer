local _, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

-- Classic Era: Beast Training is a craft window. Blizzard's CraftFrame stays the real window (it
-- owns the craft session, Escape and the panel layout): it is widened, emptied and covered by
-- our frame. DoCraft only works from Blizzard's own code, so Blizzard's Train button
-- (CraftCreateButton) is moved onto our frame, the same way Skillet does it. Pressing Train
-- still runs Blizzard's OnClick: DoCraft(GetCraftSelectionIndex()).

local H = {}
ns.Host = H

local BEAST_TRAINING = ns.SpellName(5149)
local hiddenRegions = {}

local function isBeastTraining()
  local line = GetCraftDisplaySkillLine and GetCraftDisplaySkillLine() or (GetCraftName and GetCraftName())
  return line ~= nil and line == BEAST_TRAINING
end

function H.Frame() return CraftFrame end
-- our window sits on UIParent, over CraftFrame (see TrainingWindow's windowParent)
function H.WindowParent() return UIParent end

function H.IsOpen()
  return CraftFrame ~= nil and CraftFrame:IsShown() and isBeastTraining()
end

-- Every rank Beast Training lists: { index, name, sub, status, cost, level }. status "used":
-- the pet knows it.
function H.Services()
  local list = {}
  for i = 1, GetNumCrafts() do
    local name, sub, craftType, _, _, cost, required = GetCraftInfo(i)
    if name and craftType ~= "header" then
      list[#list + 1] = { index = i, name = name, sub = sub, status = craftType, cost = cost, level = required }
    end
  end
  return list
end

function H.Icon(index) return GetCraftIcon(index) end
function H.Description(index) return GetCraftDescription(index) end

function H.SetTooltip(tooltip, index)
  if not tooltip.SetCraftSpell then return false end
  tooltip:SetCraftSpell(index)
  return true
end

function H.Select(index)
  if GetCraftSelectionIndex() ~= index then SelectCraft(index) end
end

function H.Selected() return GetCraftSelectionIndex() end
function H.TrainButton() return CraftCreateButton end

-- Hiding CraftFrame alone leaves the craft session open: the Beast Training spell stays lit and
-- the next click on it only closes the session. CloseCraft ends it, as Skillet does.
local closing = false
local function endSession()
  if closing or not CloseCraft then return end
  closing = true
  pcall(CloseCraft)
  closing = false
end

function H.Close()
  endSession()
  HideUIPanel(CraftFrame)
end
function H.ResetPosition() UpdateUIPanelPositions(CraftFrame) end

-- Blizzard's list, detail pane and buttons (CraftFrame's child frames). Covering them isn't
-- enough: when the game raises CraftFrame (any click on the window), its children are re-levelled
-- and can draw over ours. So they are made invisible and let the mouse through instead. Alpha and
-- mouse only: Blizzard's CraftFrame_Update shows and hides its rows itself, which still works.
local fadedChildren = {} -- child -> { alpha, mouse, wheel }
local fadedRegions = {} -- CraftFrame's own textures and text -> alpha
local covering

local function fadeChildren()
  if not covering then return end
  for _, child in ipairs({ CraftFrame:GetChildren() }) do
    if child ~= covering and child ~= CraftCreateButton and child ~= BeastTrainerFrame and not fadedChildren[child] then
      fadedChildren[child] = { child:GetAlpha(), child:IsMouseEnabled(),
        child.IsMouseWheelEnabled and child:IsMouseWheelEnabled() }
      child:SetAlpha(0)
      child:EnableMouse(false)
      if child.EnableMouseWheel then child:EnableMouseWheel(false) end
    end
  end
  -- CraftFrame's own textures and text too: Blizzard shows some of them again on updates (the
  -- "Training Points" label), and they draw over ours whenever the game raises CraftFrame
  for _, region in ipairs({ CraftFrame:GetRegions() }) do
    if fadedRegions[region] == nil then
      fadedRegions[region] = region:GetAlpha()
      region:SetAlpha(0)
    end
  end
  -- and keep ours above them
  local top = CraftFrame:GetFrameLevel()
  for child in pairs(fadedChildren) do top = math.max(top, child:GetFrameLevel()) end
  if covering:GetFrameLevel() <= top then covering:SetFrameLevel(top + 10) end
end

local function restoreChildren()
  for child, was in pairs(fadedChildren) do
    child:SetAlpha(was[1])
    child:EnableMouse(was[2])
    if was[3] ~= nil and child.EnableMouseWheel then child:EnableMouseWheel(was[3]) end
  end
  wipe(fadedChildren)
  for region, alpha in pairs(fadedRegions) do region:SetAlpha(alpha) end
  wipe(fadedRegions)
end

-- callbacks: onHide, onMoved (the panel manager placed the frame), onUpdate (Blizzard changed
-- the selection or the list, and may have re-enabled Train)
-- A short log of what happened around the craft window, for /beasttrainer debug: spell casts,
-- the craft session opening/closing, who hid the window or called CloseCraft (with where from).
-- It starts at load, so the first open after a reload is in it too.
local log = {}
local function trace(what, withStack, keepOurs)
  local entry = ("%.2f  %s"):format(GetTime(), what)
  if withStack and debugstack then
    local from = {}
    for line in tostring(debugstack(3, 4, 0)):gmatch("[^\n]+") do
      local file, lnum = line:match("AddOns/([^%]]+)%]?:(%d+)")
      if file and (keepOurs or not file:find("^EnhancedBeastTrainer/HostCraft")) then from[#from + 1] = file .. ":" .. lnum end
    end
    if #from > 0 then entry = entry .. "  <- " .. table.concat(from, " < ") end
  end
  log[#log + 1] = entry
  if #log > 14 then table.remove(log, 1) end
end
H.Trace = trace

hooksecurefunc("HideUIPanel", function(f) if CraftFrame and f == CraftFrame then trace("HideUIPanel(CraftFrame)", true) end end)
hooksecurefunc("ShowUIPanel", function(f) if CraftFrame and f == CraftFrame then trace("ShowUIPanel(CraftFrame)", true) end end)
if CloseCraft then
  hooksecurefunc("CloseCraft", function() trace(closing and "CloseCraft (ours: ending the session)" or "CloseCraft", true) end)
end
local traceEvents = CreateFrame("Frame")
traceEvents:RegisterEvent("CRAFT_SHOW")
traceEvents:RegisterEvent("CRAFT_CLOSE")
traceEvents:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
traceEvents:SetScript("OnEvent", function(_, event, unit, _, spellID)
  if event == "UNIT_SPELLCAST_SUCCEEDED" then
    if unit == "player" and spellID == 5149 then trace("cast Beast Training") end
  elseif event == "CRAFT_SHOW" or event == "CRAFT_CLOSE" then
    trace(("%s (Beast Training: %s)"):format(event, tostring(isBeastTraining())))
  end
end)

local frameHooked = false
local function hookFrameTrace()
  if frameHooked or not CraftFrame then return end
  frameHooked = true
  CraftFrame:HookScript("OnShow", function() trace("CraftFrame shown") end)
  CraftFrame:HookScript("OnHide", function() trace(("CraftFrame hidden (Beast Training: %s)"):format(tostring(isBeastTraining()))) end)
end
traceEvents:RegisterEvent("ADDON_LOADED")
traceEvents:HookScript("OnEvent", function() hookFrameTrace() end)
hookFrameTrace()

function H.Hook(callbacks)
  CraftFrame:HookScript("OnHide", function()
    CraftFrame:StopMovingOrSizing()
    -- closed some other way (Escape): end Beast Training's session too, never another craft's
    if isBeastTraining() then endSession() end
    callbacks.onHide()
  end)
  hooksecurefunc(CraftFrame, "SetPoint", callbacks.onMoved)
  hooksecurefunc("CraftFrame_SetSelection", callbacks.onUpdate)
  hooksecurefunc("CraftFrame_Update", function(...)
    fadeChildren() -- a child created or re-levelled since
    callbacks.onUpdate(...)
  end)
end

-- called on every refresh of the window, too
function H.Cover()
  fadeChildren()
end

-- Blizzard's own look is hidden while ours covers it
function H.Activate(frame, anchor)
  for _, region in ipairs({ CraftFrame:GetRegions() }) do
    if region:IsShown() then
      region:Hide()
      hiddenRegions[#hiddenRegions + 1] = region
    end
  end
  covering = frame
  fadeChildren()
  -- CraftFrame itself is empty now; when the game raises it above our window it mustn't take
  -- the clicks
  CraftFrame:EnableMouse(false)
  if CraftFrameCloseButton then CraftFrameCloseButton:Hide() end
  CraftFrame:SetHitRectInsets(0, 0, 0, 0)
  CraftFrame:SetClampedToScreen(true)

  local b = CraftCreateButton
  if b:GetParent() ~= frame then b:SetParent(frame) end
  b:ClearAllPoints()
  b:SetPoint("RIGHT", anchor, "LEFT", -6, 0)
  b:SetSize(100, 22)
  b:SetFrameLevel(frame:GetFrameLevel() + 5)
  b:Show()
end

function H.Deactivate(frame)
  for _, region in ipairs(hiddenRegions) do region:Show() end
  wipe(hiddenRegions)
  covering = nil
  restoreChildren()
  CraftFrame:EnableMouse(true)
  if CraftFrameCloseButton then CraftFrameCloseButton:Show() end
  CraftFrame:SetSize(384, 512)
  CraftFrame:SetHitRectInsets(0, 34, 0, 75)
  CraftFrame:SetClampedToScreen(false)

  local b = CraftCreateButton
  if b:GetParent() ~= frame then return end -- Skillet may have it
  b:SetParent(CraftFrame)
  b:ClearAllPoints()
  b:SetPoint("CENTER", CraftFrame, "TOPLEFT", 224, -422)
  b:SetSize(80, 22)
end

function H.Debug(say)
  say(("recent events (now %.2f):"):format(GetTime()))
  if #log == 0 then say("   none") end
  for _, entry in ipairs(log) do say("   " .. entry) end
  say(("craft window: %s, Beast Training: %s, ranks listed: %d"):format(
    tostring(CraftFrame ~= nil), tostring(isBeastTraining()), GetNumCrafts and GetNumCrafts() or 0))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

-- Beast Training lists every rank the hunter knows that this pet's family can learn, with its
-- training point cost. Known ranks are kept per character, costs account-wide.
local function scan()
  if not isBeastTraining() then return end
  for _, s in ipairs(H.Services()) do
    if ns.Abilities[s.name] then ns.recordListed(s.name, ns.rankOf(s.sub), s.cost) end
  end
  ns.charDB.synced = true
end

local events = CreateFrame("Frame")
events:RegisterEvent("CRAFT_SHOW")
events:RegisterEvent("CRAFT_UPDATE")
events:SetScript("OnEvent", function(_, event)
  scan()
  if event == "CRAFT_UPDATE" then
    ns.Window.Refresh()
    return
  end
  -- after the Craft UI has loaded and shown itself (and after Skillet, which can hide Beast
  -- Training when it mistakes it for Enchanting)
  C_Timer.After(0, function()
    if not isBeastTraining() or not ns.Options.Get("useWindow") then
      ns.Window.Deactivate()
      return
    end
    if CraftFrame and not CraftFrame:IsShown() then ShowUIPanel(CraftFrame) end
    ns.Window.Activate()
  end)
end)

-- Take over the moment Blizzard's window is shown, so its own look never appears on screen (the
-- CRAFT_SHOW handler above runs a frame later; it stays as the fallback). Hooked at load, or when
-- Blizzard's Craft UI loads.
local function takeOver()
  if not ns.db or not isBeastTraining() or not ns.Options.Get("useWindow") then return end
  scan()
  ns.Window.Activate()
end
local showHooked = false
local function hookShow()
  if showHooked or not CraftFrame then return end
  showHooked = true
  CraftFrame:HookScript("OnShow", takeOver)
end
local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", hookShow)
hookShow()
