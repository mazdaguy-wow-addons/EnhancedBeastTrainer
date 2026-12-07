local _, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

-- An achievement-style toast when the hunter learns a new Beast Training rank from a tamed
-- beast. The game announces it in a system message ("You have learned a new ability: Claw
-- (Rank 4)."), matched with the client's own format strings so it isn't tied to one wording.

local T = {}
ns.Toast = T

local SOLID = "Interface\\Buttons\\WHITE8X8"
local GOLD = { 1, 0.82, 0 }
local FADE_OUT = 1
local SLIDE = 20 -- how far it rises as it appears
local DEFAULT_POINT = { "BOTTOM", "BOTTOM", 0, 190 }

-- Sounds the player can pick in the options. kit: a SOUNDKIT name (with its ID in case the
-- table lacks it), sounds the Classic Era UI itself uses; file: a sound file ID.
T.Sounds = {
  { name = "Level up",       kit = "LEVEL_UP",               id = 888 },
  { name = "Quest complete", kit = "IG_QUEST_LIST_COMPLETE", id = 878 },
  { name = "Ready check",    kit = "READY_CHECK",            id = 8960 },
  { name = "Raid warning",   kit = "RAID_WARNING",           id = 8959 },
  { name = "Achievement (from later expansions, may be silent)", file = 569143 },
}

local toast
local queue = {}
local showing = false
local moving = false
local waiting = false -- a retry is scheduled while the interface is hidden

-- into /beasttrainer debug's log (Forever's host has one)
local function trace(text)
  if ns.Host and ns.Host.Trace then ns.Host.Trace("toast: " .. text) end
end

---------------------------------------------------------------------------
-- Which system messages mean "learned a rank"
---------------------------------------------------------------------------

-- turns "You have learned a new ability: %s." into a Lua pattern capturing %s
local function patternOf(format)
  local p = format:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
  return "^" .. p:gsub("%%s", "(.+)") .. "$"
end

local learnPatterns = {}
for _, key in ipairs({ "ERR_LEARN_ABILITY_S", "ERR_LEARN_SPELL_S" }) do
  if type(_G[key]) == "string" then learnPatterns[#learnPatterns + 1] = patternOf(_G[key]) end
end

-- Kept across sessions (the debug log scrolls on with every cast): what learn messages said
local function remember(text)
  if not ns.charDB then return end
  local log = ns.charDB.learnLog or {}
  ns.charDB.learnLog = log
  log[#log + 1] = date("%Y-%m-%d %H:%M  ") .. text
  while #log > 15 do table.remove(log, 1) end
end
T.Remember = remember

-- An ability named in plain text, as a whole word; nil unless exactly one matches
local function abilityIn(text)
  local found
  for name in pairs(ns.Abilities) do
    if text:find("%f[%w]" .. name:gsub("%p", "%%%0") .. "%f[^%w]") then
      if found then return nil end
      found = name
    end
  end
  return found
end

-- "Claw (Rank 4)" -> "Claw", 4. Newer clients put a spell link in the message instead: its
-- spell ID gives the ability and rank when the data has spell IDs (Forever). Forever's message
-- for a rank learned from the pet ("You learned the pet skill [Bite]!") has no rank: it is the
-- rank the pet that taught it has.
local function parseLearned(text)
  local id = tonumber(text:match("|Hspell:(%d+)"))
  if id and ns.BySpell[id] then return ns.BySpell[id].ability, ns.BySpell[id].rank end
  text = text:match("|h%[(.-)%]|h") or text:match("%[(.-)%]") or text
  local name, sub = text:match("^(.-)%s*%((.-)%)$")
  name = name or text
  if not ns.Abilities[name] then
    name, sub = abilityIn(text), nil
    if not name then return end
  end
  local rank = sub and tonumber(sub:match("%d+"))
  return name, rank or ns.petTrainedRanks()[name] or 1
end

---------------------------------------------------------------------------
-- The toast
---------------------------------------------------------------------------

local function iconOf(ability)
  local info = ns.Abilities[ability]
  local spell = info.spell or (info.spells and info.spells[1])
  return info.icon or (spell and ns.SpellIcon(spell)) or 134400
end

-- dy: offset below the saved spot, for the slide-in
local function anchor(dy)
  local p = ns.Options.Get("toastPoint") or DEFAULT_POINT
  toast:ClearAllPoints()
  toast:SetPoint(p[1], UIParent, p[2], p[3], p[4] - (dy or 0))
end

local function fill(ability, rank, title)
  toast.title:SetText(title or "Beast Training Learned")
  toast.icon:SetTexture(iconOf(ability))
  toast.name:SetText(ability)
  local level = ns.Abilities[ability].levels[rank]
  toast.detail:SetText(level and ("Rank %d   ·   Pet level %d"):format(rank, level) or ("Rank %d"):format(rank))
end

-- index: one of T.Sounds; the chosen one when nil
function T.PlaySound(index)
  local sound = T.Sounds[index or ns.Options.Get("toastSoundChoice")] or T.Sounds[1]
  if sound.file then
    pcall(PlaySoundFile, sound.file, "Master")
  else
    PlaySound(SOUNDKIT and SOUNDKIT[sound.kit] or sound.id, "Master")
  end
end

local function playSound()
  if ns.Options.Get("toastSound") then T.PlaySound() end
end

local showNext

local function finish()
  toast:Hide()
  showing = false
  showNext()
end

-- token: which toast the timer belongs to, so an old timer can't fade a newer toast
local function startFadeOut(token)
  if not showing or toast.token ~= token then return end
  if toast:IsVisible() and toast:IsMouseOver() then
    -- keep it up while hovered; check again shortly
    C_Timer.After(0.5, function() startFadeOut(token) end)
    return
  end
  toast.fadeOut:Play()
  -- The game doesn't run animations on hidden frames (interface hidden with Alt-Z, a cinematic),
  -- so the fade's OnFinished may never come, and every later toast would wait behind this one
  -- until a /reload. A timer runs regardless.
  C_Timer.After(FADE_OUT + 0.5, function()
    if showing and toast.token == token then
      trace("fade-out didn't finish, moving on")
      toast.fadeOut:Stop()
      finish()
    end
  end)
end

local function createToast()
  toast = CreateFrame("Button", "BeastTrainerToast", UIParent, "BackdropTemplate")
  toast:SetSize(320, 78)
  toast:SetFrameStrata("DIALOG")
  toast:SetClampedToScreen(true)
  toast:SetBackdrop({ bgFile = SOLID, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 } })
  toast:SetBackdropColor(0.06, 0.05, 0.03, 0.95)
  toast:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 1)
  toast:Hide()

  -- warm band behind the text, like the achievement banner
  toast.band = toast:CreateTexture(nil, "BACKGROUND", nil, 1)
  toast.band:SetTexture(SOLID)
  toast.band:SetPoint("TOPLEFT", 5, -5)
  toast.band:SetPoint("BOTTOMRIGHT", -5, 5)
  toast.band:SetVertexColor(0.35, 0.25, 0.05, 0.35)

  -- icon in a gold frame, with a glow that pulses as the toast appears
  toast.iconFrame = toast:CreateTexture(nil, "ARTWORK", nil, 0)
  toast.iconFrame:SetTexture(SOLID)
  toast.iconFrame:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
  toast.iconFrame:SetSize(52, 52)
  toast.iconFrame:SetPoint("LEFT", 13, 0)

  toast.icon = toast:CreateTexture(nil, "ARTWORK", nil, 1)
  toast.icon:SetSize(48, 48)
  toast.icon:SetPoint("CENTER", toast.iconFrame)
  toast.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

  toast.glow = toast:CreateTexture(nil, "OVERLAY")
  toast.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  toast.glow:SetBlendMode("ADD")
  toast.glow:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
  toast.glow:SetSize(96, 96)
  toast.glow:SetPoint("CENTER", toast.iconFrame)
  toast.glow:SetAlpha(0)

  toast.title = toast:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  toast.title:SetPoint("TOPLEFT", toast.iconFrame, "TOPRIGHT", 12, -2)
  toast.title:SetText("Beast Training Learned")
  toast.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])

  toast.name = toast:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  toast.name:SetPoint("TOPLEFT", toast.title, "BOTTOMLEFT", 0, -3)
  toast.name:SetPoint("RIGHT", -12, 0)
  toast.name:SetJustifyH("LEFT")

  toast.detail = toast:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  toast.detail:SetPoint("TOPLEFT", toast.name, "BOTTOMLEFT", 0, -3)
  toast.detail:SetTextColor(0.8, 0.8, 0.8)

  -- slide up and fade in
  toast.fadeIn = toast:CreateAnimationGroup()
  local alphaIn = toast.fadeIn:CreateAnimation("Alpha")
  alphaIn:SetFromAlpha(0)
  alphaIn:SetToAlpha(1)
  alphaIn:SetDuration(0.3)
  local slide = toast.fadeIn:CreateAnimation("Translation")
  slide:SetOffset(0, SLIDE)
  slide:SetDuration(0.3)
  slide:SetSmoothing("OUT")
  toast.fadeIn:SetScript("OnPlay", function() anchor(SLIDE) end)
  toast.fadeIn:SetScript("OnFinished", function() anchor() end)

  toast.pulse = toast.glow:CreateAnimationGroup()
  local glowUp = toast.pulse:CreateAnimation("Alpha")
  glowUp:SetFromAlpha(0)
  glowUp:SetToAlpha(1)
  glowUp:SetDuration(0.35)
  glowUp:SetOrder(1)
  local glowDown = toast.pulse:CreateAnimation("Alpha")
  glowDown:SetFromAlpha(1)
  glowDown:SetToAlpha(0)
  glowDown:SetDuration(1.2)
  glowDown:SetOrder(2)

  toast.fadeOut = toast:CreateAnimationGroup()
  local alphaOut = toast.fadeOut:CreateAnimation("Alpha")
  alphaOut:SetFromAlpha(1)
  alphaOut:SetToAlpha(0)
  alphaOut:SetDuration(FADE_OUT)
  toast.fadeOut:SetScript("OnFinished", finish)

  -- shown above the toast while it is being moved
  toast.moveHint = toast:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  toast.moveHint:SetPoint("BOTTOM", toast, "TOP", 0, 4)
  toast.moveHint:SetText("Drag to move. Lock it from Enhanced Beast Trainer's options.")
  toast.moveHint:Hide()

  -- click to dismiss
  toast:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  toast:SetScript("OnClick", function()
    if moving then return end
    toast.fadeIn:Stop()
    toast.fadeOut:Stop()
    toast.pulse:Stop()
    finish()
  end)

  toast:SetMovable(true)
  toast:RegisterForDrag("LeftButton")
  toast:SetScript("OnDragStart", function(self) if moving then self:StartMoving() end end)
  toast:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    self:SetUserPlaced(false) -- the saved setting places it, not the client's layout cache
    local point, _, relPoint, x, y = self:GetPoint()
    ns.Options.Set("toastPoint", { point, relPoint, x, y })
  end)
end

function showNext()
  if moving or not queue[1] then return end
  if not UIParent:IsVisible() then
    -- the interface is hidden (Alt-Z, a cinematic): show it once it is back
    if not waiting then
      waiting = true
      trace("interface hidden, toast waits")
      C_Timer.After(1, function()
        waiting = false
        if not showing then showNext() end
      end)
    end
    return
  end
  local entry = table.remove(queue, 1)
  if not entry then return end
  if not toast then createToast() end
  showing = true

  fill(entry.ability, entry.rank, entry.title)
  toast:SetScale(ns.Options.Get("toastScale"))
  anchor()
  toast.fadeOut:Stop()
  toast:SetAlpha(1)
  toast:Show()
  toast.fadeIn:Play()
  toast.pulse:Play()
  playSound()

  toast.token = (toast.token or 0) + 1
  local token = toast.token
  C_Timer.After(ns.Options.Get("toastDuration"), function() startFadeOut(token) end)
end

-- force: show it even with toasts turned off (the test button); title: instead of "Beast
-- Training Learned" (the "ready to train" reminder)
function T.Show(ability, rank, force, title)
  if not force and not ns.Options.Get("toast") then
    trace(("%s %s: toasts are turned off"):format(ability, tostring(rank)))
    return
  end
  trace(("%s %s queued (%s, %d before it)"):format(ability, tostring(rank),
    showing and "another is up" or "none up", #queue))
  queue[#queue + 1] = { ability = ability, rank = rank, title = title }
  if not showing then showNext() end
end

function T.Test()
  T.Show("Claw", 4, true)
end

---------------------------------------------------------------------------
-- Moving it (from the options)
---------------------------------------------------------------------------

function T.IsMoving() return moving end

function T.SetMoving(on)
  if not toast then createToast() end
  toast.fadeIn:Stop()
  toast.fadeOut:Stop()
  toast.pulse:Stop()
  moving = on
  toast.token = (toast.token or 0) + 1 -- an earlier toast's timers leave the sample alone
  toast.moveHint:SetShown(on)
  if on then
    -- a sample that stays up until it is locked
    showing = true
    fill("Claw", 4)
    toast:SetScale(ns.Options.Get("toastScale"))
    anchor()
    toast:SetAlpha(1)
    toast:Show()
  else
    finish()
  end
end

function T.ApplyScale()
  if toast and toast:IsShown() then
    toast:SetScale(ns.Options.Get("toastScale"))
    anchor()
  end
end

function T.ResetPosition()
  ns.Options.Set("toastPoint", nil)
  if toast and toast:IsShown() then anchor() end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("CHAT_MSG_SYSTEM")
local function learned(text, msg)
  local ability, rank = parseLearned(text)
  -- the toast only for ranks from a tamed beast the hunter didn't know: Pet Trainer
  -- abilities are skipped, and so is a rank trained to the pet (it posts this message too)
  local new = ability and ns.learnRank(ability, rank, true)
  local line = ("learn message \"%s\" -> %s %s, %s"):format((msg:gsub("|", "||")), tostring(ability),
    tostring(rank), not ability and "not a pet ability" or new and "new" or "already known")
  trace(line)
  if ability or msg:lower():find("pet", 1, true) then remember(line) end -- not every recipe learned
  if new then ns.Window.Refresh() end
end

events:SetScript("OnEvent", function(_, _, msg)
  if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then
    trace("a system message addons can't read")
    return
  end
  for _, pattern in ipairs(learnPatterns) do
    local ok, text = pcall(string.match, msg, pattern) -- a message the client won't let addons read fails here
    if ok and text then return learned(text, msg) end
  end
  -- other wordings ("You learned the pet skill [Bite]!"): a message about learning that names a
  -- pet ability
  local ok, lower = pcall(string.lower, msg)
  if ok and lower:find("learn", 1, true) then learned(msg, msg) end
end)
