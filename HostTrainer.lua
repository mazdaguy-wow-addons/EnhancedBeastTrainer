local _, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

-- WoW Forever: Beast Training opens in the trainer window (the trainer API, not Classic's craft
-- window). Our window is its own frame; Blizzard's trainer window stays open underneath, made
-- invisible and unclickable, and comes back as it was when ours closes.
--
-- Training: BuyTrainerService only works from Blizzard's own code (an addon calling it gets
-- ADDON_ACTION_FORBIDDEN). So, as in Classic Era, Blizzard's Train button (ClassTrainerTrainButton)
-- is moved onto our window and never clicked for the player. Its click trains the rank selected
-- in Blizzard's list (ClassTrainerFrame.selectedService), which only Blizzard's code may set: a
-- value written by an addon would make the click fail the same way. Blizzard selects the first
-- trainable rank when the window opens and after training, but our window starts with nothing
-- selected then, so the player always clicks a rank first; a click on one of our rows clicks Blizzard's hidden row
-- for that rank (H.BindRow), and its hidden list is kept tall enough to have a row for every rank.
-- If a rank still has no usable row, our window opens Blizzard's list beside it and the player
-- clicks the rank there (H.Ready, H.ShowBlizzardList).
--
-- Written before Forever's launch from what Hunter's Field Guide and TrueshotLodge learned in
-- the beta, so every game call is checked first. /beasttrainer debug prints what this client
-- really gives.

local H = {}
ns.Host = H
-- A rank's cost here is what this pet pays: the points back from the rank it knows are already
-- taken off (Great Stamina 2 lists 5, not 10, for a pet with Rank 1)
H.NetCosts = true

local BEAST_TRAINING = 5149

local open = false     -- a trainer window is open
local isBeast = false  -- and it is Beast Training
local container
local hidden = {}      -- Blizzard frames made invisible: frame -> { alpha, scale }
local selected         -- the service index selected in our window
local revealed = false -- Blizzard's list is shown beside ours, for picking a rank
local toggleUntil = 0  -- Beast Training was cast with our window open: close what it opens
local callbacks = {}
local closingByUs = false   -- CloseTrainer called by this file
local outsideCloseAt = -10  -- the game closed the trainer while our window was open
local lastTrainClick = -10  -- training may make the game list the trainer again: not a recast
local showAfterCombat = false -- opened in combat: Blizzard's window until it ends
local browsing = false -- our window is open without a trainer: nothing can be trained
local restoreBlizzard, hideCloseButton

-- What happened lately (events, casts, clicks), printed by /beasttrainer debug
local log = {}
local function trace(text)
  log[#log + 1] = ("%8.2f  %s"):format(GetTime(), text)
  if #log > 60 then table.remove(log, 1) end
end
H.Trace = function(text) trace(text) end

-- the trainer functions are global on older clients, in C_Trainer on newer ones
local function call(name, ...)
  local fn = _G[name]
  if type(fn) ~= "function" and C_Trainer then fn = C_Trainer[name] end
  if type(fn) ~= "function" then return end
  local ok, a, b, c, d, e = pcall(fn, ...)
  if ok then return a, b, c, d, e end
end

local STATUSES = { available = true, unavailable = true, used = true, header = true }

local function spellOf(index)
  local link = call("GetTrainerServiceItemLink", index)
  local id = type(link) == "string" and tonumber(link:match("spell:(%d+)"))
  if id then return id end
  if C_TooltipInfo and C_TooltipInfo.GetTrainerService then
    local ok, data = pcall(C_TooltipInfo.GetTrainerService, index)
    if ok and type(data) == "table" and type(data.id) == "number" then return data.id end
  end
end

-- One trainer entry: name, rank text and status, from whichever form this client returns.
-- Blizzard's Forever code reads: name, serviceType, texture, reqLevel, serviceSubText.
local function serviceInfo(index)
  local name, second, _, _, subText = call("GetTrainerServiceInfo", index)
  local sub, status = second, nil
  if type(name) == "table" then
    local t = name
    name, sub, status = t.serviceName or t.name, t.serviceSubText or t.subText or t.rank, t.serviceType or t.category
  elseif STATUSES[second] then
    sub, status = subText, second
  end
  if STATUSES[sub] then sub, status = nil, status or sub end
  return name, type(sub) == "string" and sub or nil, type(status) == "string" and status or nil
end

-- The pet has this spell (by ID: one rank exactly)
local function petKnows(spell)
  local ok, known = pcall(function()
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
    if C_SpellBook and C_SpellBook.IsSpellKnown and bank and C_SpellBook.IsSpellKnown(spell, bank) == true then
      return true
    end
    return IsSpellKnown ~= nil and IsSpellKnown(spell, true) == true
  end)
  return ok and known
end

-- Every pet ability rank in the open trainer: { index, name, sub, status, cost, level, spell }.
-- Matched to our data by spell ID when there is one (any client language), else by name.
function H.Services()
  local list = {}
  for i = 1, call("GetNumTrainerServices") or 0 do
    local name, sub, status = serviceInfo(i)
    if name and status ~= "header" then
      local spell = spellOf(i)
      local known = spell and ns.BySpell[spell]
      if known then name, sub = known.ability, "Rank " .. known.rank end
      if ns.Abilities[name] then
        if status ~= "used" and spell and petKnows(spell) then status = "used" end
        local level = call("GetTrainerServiceLevelReq", i)
        -- for pet ranks the trainer's "money" cost is the training point cost (Blizzard's
        -- trainer shows it that way)
        local cost = call("GetTrainerServiceCost", i)
        list[#list + 1] = { index = i, name = name, sub = sub, status = status, spell = spell,
          level = type(level) == "number" and level or nil, cost = type(cost) == "number" and cost or nil }
      end
    end
  end
  return list
end

-- Beast Training, not a class or Pet Trainer NPC: no NPC is being talked to, and most of what
-- is listed are pet abilities
local function detectBeastTraining()
  local npc = UnitExists("npc") and not UnitIsUnit("npc", "player")
  if npc then
    trace("detect: not Beast Training, an NPC is being talked to: " .. tostring(UnitName("npc")))
    return false
  end
  local total, pet = 0, #H.Services()
  for i = 1, call("GetNumTrainerServices") or 0 do
    local name, _, status = serviceInfo(i)
    if name and status ~= "header" then total = total + 1 end
  end
  trace(("detect: %d pet abilities of %d services"):format(pet, total))
  -- an empty list is still Beast Training: ranks the pet knows are hidden while the trainer's
  -- "used" filter is off, so a pet that has learned everything lists nothing
  return total == 0 or pet * 2 >= total
end

function H.IsOpen() return (open and isBeast) or browsing end
function H.Browsing() return browsing end
function H.Icon(index) return call("GetTrainerServiceIcon", index) end
function H.Description(index) return call("GetTrainerServiceDescription", index) end

function H.SetTooltip(tooltip, index)
  if not tooltip.SetTrainerService then return false end
  return (pcall(tooltip.SetTrainerService, tooltip, index))
end

-- Our selection only. SelectTrainerService is not called: Blizzard's list reacts to the game's
-- selection events, and anything it did in reply to our call would carry our taint into its
-- Train button.
function H.Select(index) selected = index end
function H.Selected() return selected end
function H.ClearSelected() selected = nil end

local function closeTrainer(why)
  trace("CloseTrainer (" .. why .. ")")
  closingByUs = true
  if CloseTrainer then pcall(CloseTrainer) end
  closingByUs = false
end

-- Ends the whole session: the game's trainer, Blizzard's window and ours. On Forever
-- CloseTrainer alone may leave Blizzard's window up (seen in game), so it is hidden too.
local function endSession(why)
  closeTrainer(why)
  local f = ClassTrainerFrame
  if f and f:IsShown() then
    closingByUs = true
    if HideUIPanel then pcall(HideUIPanel, f) end
    if f:IsShown() then f:Hide() end
    closingByUs = false
  end
  revealed = false
  if hideCloseButton then hideCloseButton(false) end
  if open then
    open, isBeast = false, false
    ns.Window.Deactivate()
  end
  C_Timer.After(0, function() if not open then restoreBlizzard() end end)
end

function H.Close()
  if browsing then
    browsing = false
    if container then container:Hide() end -- no trainer to end
    return
  end
  endSession("our window closed")
  if container then container:Hide() end
end

---------------------------------------------------------------------------
-- Blizzard's selection
---------------------------------------------------------------------------

-- The service Blizzard's Train button would train, and whether Blizzard's own code set it
local function blizzardSelection()
  local f = ClassTrainerFrame
  if not f then return nil, false end
  local display = f.selectedService
  if display == nil then return nil, true end
  local map = f.displayIndexToSkillIndex
  local index = (map and map[display]) or display
  local secure = not issecurevariable or issecurevariable(f, "selectedService")
  return index, secure and true or false
end

-- Blizzard's Train button would train this service
function H.Ready(index)
  local current, secure = blizzardSelection()
  return index ~= nil and current == index and secure
end

---------------------------------------------------------------------------
-- Our frame, and Blizzard's
---------------------------------------------------------------------------

function H.Frame()
  if container then return container end
  container = CreateFrame("Frame", "BeastTrainerHost", UIParent)
  container:SetSize(780, 520)
  container:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
  container:SetFrameStrata("HIGH")
  container:SetToplevel(true)
  container:SetClampedToScreen(true)
  container:Hide()
  tinsert(UISpecialFrames, "BeastTrainerHost") -- Escape closes it
  return container
end

-- Blizzard's trainer window: whichever trainer frames are shown right now
local function blizzardFrames()
  local found = {}
  if ClassTrainerFrame and ClassTrainerFrame:IsShown() then found[ClassTrainerFrame] = true end
  local f = EnumerateFrames()
  while f do
    local name = f.GetName and f:GetName()
    if name and f ~= container and f:IsShown() and f:GetParent() == UIParent and name:find("Trainer")
        and not name:find("^BeastTrainer") then
      found[f] = true
    end
    f = EnumerateFrames(f)
  end
  return found
end

local function hideBlizzard()
  for f in pairs(blizzardFrames()) do
    if not hidden[f] and not (revealed and f == ClassTrainerFrame) then
      hidden[f] = { f:GetAlpha(), f:GetScale() }
      f:SetAlpha(0)
      f:SetScale(0.001) -- too small to click by accident
    end
  end
end

function restoreBlizzard()
  for f, was in pairs(hidden) do
    f:SetScale(was[2])
    f:SetAlpha(was[1])
  end
  wipe(hidden)
end

-- Blizzard's list only makes rows for what fits in it (7 at its usual height), and only its own
-- rows can select a rank. Made taller while hidden, it has a row for every rank. The game applies
-- the new height outside our code, so Blizzard builds those rows untainted (seen in game: all safe
-- after shrinking and growing it). Measuring it here would apply the height inside our code, so
-- this file never does. Blizzard sets its usual height again on every update of the list.
local LIST_ROW_HEIGHT = 47
local tallList = false

local function makeListTall()
  tallList = true
  local box = ClassTrainerFrame and ClassTrainerFrame.ScrollBox
  if type(box) ~= "table" or type(box.SetHeight) ~= "function" then return end
  local rows = (call("GetNumTrainerServices") or 0) + 1
  box:SetHeight(math.max(330, rows * LIST_ROW_HEIGHT))
end

local function makeListUsual()
  if not tallList then return end
  tallList = false
  local box = ClassTrainerFrame and ClassTrainerFrame.ScrollBox
  if type(box) == "table" and type(box.SetHeight) == "function" then
    box:SetHeight(CLASS_TRAINER_SCROLL_HEIGHT or 330)
  end
end

-- Blizzard's close button, hidden while its list is shown for picking: closing it would end
-- the session (an addon can't reopen Blizzard's window without breaking its Train button)
function hideCloseButton(hide)
  local f = ClassTrainerFrame
  local b = f and (f.CloseButton or _G.ClassTrainerFrameCloseButton)
  if type(b) == "table" and b.SetShown then b:SetShown(not hide) end
end

-- Blizzard's list beside our window, to pick a rank in it (see the top of this file)
function H.ShowBlizzardList(show)
  local f = ClassTrainerFrame
  if not f then return end
  if show then
    if not open then return end
    if not f:IsShown() then
      -- closed some other way: only casting Beast Training opens it properly again
      trace("pick: Blizzard's window is gone, closing")
      print("|cffffd100Enhanced Beast Trainer|r: Blizzard's trainer window was closed. Cast Beast Training to open it again.")
      H.Close()
      return
    end
    revealed = true
    makeListUsual() -- seen by the player now: its usual size, with its scroll bar
    hideCloseButton(true)
    local was = hidden[f]
    if was then
      hidden[f] = nil
      f:SetScale(was[2])
      f:SetAlpha(was[1])
    end
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", H.Frame(), "TOPRIGHT", 2, 0)
    f:Raise()
  elseif revealed then
    revealed = false
    hideCloseButton(false)
    if open and isBeast then
      hideBlizzard()
      makeListTall()
    end
  end
  if callbacks.onUpdate then callbacks.onUpdate() end
end

function H.BlizzardListShown() return revealed end

-- Blizzard's own Train button, moved onto our window while it is open
local trainButton, home
function H.TrainButton()
  if trainButton then return trainButton end
  local blizzard = ClassTrainerTrainButton
  if blizzard then
    trainButton = blizzard
    local point, relativeTo, relativePoint, x, y = blizzard:GetPoint(1)
    home = { parent = blizzard:GetParent(), width = blizzard:GetWidth(), height = blizzard:GetHeight(),
      point = point and { point, relativeTo, relativePoint, x, y } }
    -- after Blizzard's click has trained: our list updates, Blizzard's list goes away again
    blizzard:HookScript("OnClick", function()
      lastTrainClick = GetTime()
      if not (container and container:IsShown()) then return end
      C_Timer.After(0.3, function()
        H.ShowBlizzardList(false)
        ns.Window.Refresh()
      end)
    end)
    return trainButton
  end
  -- Blizzard's trainer UI isn't loaded (only before a trainer has opened): a button that can't
  -- train, so the window can still be built
  local placeholder = CreateFrame("Button", nil, H.Frame(), "UIPanelButtonTemplate")
  placeholder:SetText(TRAIN or "Train")
  placeholder:Disable()
  return placeholder
end

local function giveButtonBack()
  if not (trainButton and home) then return end
  trainButton:SetParent(home.parent)
  trainButton:ClearAllPoints()
  if home.point then
    trainButton:SetPoint(unpack(home.point))
  else
    trainButton:SetPoint("BOTTOMRIGHT")
  end
  if home.width and home.width > 0 then trainButton:SetSize(home.width, home.height) end
  trainButton:Show()
end

---------------------------------------------------------------------------
-- Our list rows click Blizzard's (hidden) rows
---------------------------------------------------------------------------
-- A secure action button of type "click" (what /click in a macro uses) passes the player's own
-- click on to a Blizzard button, so Blizzard's list selects the rank as if it had been clicked
-- there, and its Train button then works. One is laid over each of our rows that has a
-- Blizzard row to click. Only rows Blizzard's own code set up can be used; a rank without one
-- keeps the "Train..." pick step.

local overlays = {} -- our row -> its secure button

-- Blizzard's row for a service: one that exists now and that Blizzard's code set up
local function blizzardRow(index)
  local box = ClassTrainerFrame and ClassTrainerFrame.ScrollBox
  if type(box) ~= "table" or type(box.FindFrameByPredicate) ~= "function" then return end
  local ok, row = pcall(box.FindFrameByPredicate, box, function(_, elementData)
    local d = type(elementData) == "table" and (elementData.data or elementData)
    return type(d) == "table" and d.skillIndex == index
  end)
  if not ok or type(row) ~= "table" or not row.displayIndex then return end
  if issecurevariable and not issecurevariable(row, "displayIndex") then return end
  return row
end

local function usesKeyDown()
  return GetCVarBool and GetCVarBool("ActionButtonUseKeyDown") and true or false
end

-- Lays the click-through over one of our rows (index: its trainer service, or nil for none)
function H.BindRow(row, index)
  if InCombatLockdown and InCombatLockdown() then return end -- secure buttons are locked in combat
  local target = index and open and isBeast and blizzardRow(index)
  local o = overlays[row]
  if not target then
    if o then
      o:SetAttribute("clickbutton", nil)
      o:Hide()
    end
    return
  end
  if not o then
    o = CreateFrame("Button", nil, row, "SecureActionButtonTemplate")
    o:SetAllPoints(row)
    o:SetFrameLevel(row:GetFrameLevel() + 2)
    o:RegisterForClicks("AnyUp", "AnyDown")
    o:SetAttribute("type", "click")
    -- after the secure click: our row reacts as if clicked itself (once per click)
    o:HookScript("OnClick", function(_, button, down)
      if down ~= nil and down ~= usesKeyDown() then return end
      local onClick = row:GetScript("OnClick")
      if onClick then onClick(row, button) end
    end)
    o:SetScript("OnEnter", function() row:LockHighlight() end)
    o:SetScript("OnLeave", function() row:UnlockHighlight() end)
    overlays[row] = o
  end
  o:SetAttribute("clickbutton", target)
  o:Show()
end

-- how many of our rows click straight through, for /beasttrainer debug
local function boundRows()
  local n = 0
  for row, o in pairs(overlays) do
    if o:IsShown() and row:IsShown() then n = n + 1 end
  end
  return n
end

function H.ResetPosition()
  if not container then return end
  container:ClearAllPoints()
  container:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
end

-- Blizzard changed its selection. Our window only follows the player's click in Blizzard's shown
-- list; what Blizzard selects by itself (opening, after training) is never selected in ours
local function blizzardSelected()
  local index, secure = blizzardSelection()
  trace(("Blizzard selected #%s (%s)"):format(tostring(index), secure and "secure" or "TAINTED"))
  if not (open and isBeast and container and container:IsShown()) then return end
  -- right after a Train click its list may still be shown, and Blizzard selects the next rank
  local picked = revealed and GetTime() - lastTrainClick > 0.5
  if index and callbacks.onSelectIndex then callbacks.onSelectIndex(index, picked) end
end

-- Blizzard's rows changed: ours are bound again, once however many of its rows were set up
local rowsChangedSoon = false
local function rowsChanged()
  if rowsChangedSoon or not (open and isBeast) then return end
  rowsChangedSoon = true
  C_Timer.After(0, function()
    rowsChangedSoon = false
    if open and isBeast and callbacks.onRowsChanged then callbacks.onRowsChanged() end
  end)
end

local hooked = false
local function hookBlizzard()
  if hooked or not ClassTrainer_SetSelection then return end
  hooked = true
  hooksecurefunc("ClassTrainer_SetSelection", blizzardSelected)
  if ClassTrainerFrame then
    ClassTrainerFrame:HookScript("OnShow", function() trace("ClassTrainerFrame shown") end)
    ClassTrainerFrame:HookScript("OnHide", function()
      trace("ClassTrainerFrame hidden" .. (closingByUs and " (by us)" or ""))
      -- closed by the player (its close button, Escape): everything closes with it
      if not closingByUs and container and container:IsShown() then
        C_Timer.After(0, function() if container:IsShown() then H.Close() end end)
      end
    end)
  end
  if ClassTrainerTrainButton then
    ClassTrainerTrainButton:HookScript("PreClick", function()
      lastTrainClick = GetTime()
      local index, secure = blizzardSelection()
      trace(("Train clicked: ours #%s, Blizzard's #%s (%s), enabled %s"):format(tostring(selected),
        tostring(index), secure and "secure" or "TAINTED", tostring(ClassTrainerTrainButton:IsEnabled())))
    end)
  end
  -- Blizzard's rows show other ranks after its list updates: our rows are bound again
  if ClassTrainerFrame_Update then
    hooksecurefunc("ClassTrainerFrame_Update", function()
      if tallList then makeListTall() end -- Blizzard has just set its usual height
      rowsChanged()
    end)
  end
  -- the tall height is applied after that update, so its rows are set up later than it
  if ClassTrainerFrame_InitServiceButton then
    hooksecurefunc("ClassTrainerFrame_InitServiceButton", rowsChanged)
  end
  -- Blizzard enables its Train button by its own rules: ours apply on top
  if ClassTrainerFrame_SetTrainButtonEnabled then
    hooksecurefunc("ClassTrainerFrame_SetTrainButtonEnabled", function()
      if open and isBeast and callbacks.onUpdate then callbacks.onUpdate() end
    end)
  end
end

function H.Hook(cb)
  callbacks = cb
  H.Frame():HookScript("OnHide", function()
    container:StopMovingOrSizing()
    browsing = false
    -- closed with Escape or our close button: the trainer session ends first, so Blizzard's
    -- window is gone before it is made visible again
    if open then endSession("our window hidden") end
    cb.onHide()
  end)
end

function H.Activate(frame, anchor)
  hookBlizzard()
  hideBlizzard()
  if open and isBeast then makeListTall() end
  local b = H.TrainButton()
  b:SetParent(frame)
  b:ClearAllPoints()
  b:SetPoint("RIGHT", anchor, "LEFT", -6, 0)
  b:SetSize(100, 22)
  b:SetFrameLevel(frame:GetFrameLevel() + 5)
  b:Show()
  container:Show()
end

function H.Deactivate()
  revealed = false
  makeListUsual()
  giveButtonBack()
  if container and container:IsShown() then container:Hide() end
  if open then
    restoreBlizzard() -- the trainer stays open (our window turned off): Blizzard's comes back
  else
    -- the trainer is closing: Blizzard hides its window first, then its look is put back
    C_Timer.After(0, function() if not open then restoreBlizzard() end end)
  end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

-- A rank Beast Training lists is one the hunter knows (as in Classic Era)
local function scan()
  -- a cost is only the rank's full cost while the pet knows no rank of that ability
  local trained = ns.petTrainedRanks()
  for _, s in ipairs(H.Services()) do
    local full = s.status ~= "used" and (trained[s.name] or 0) == 0
    ns.recordListed(s.name, ns.rankOf(s.sub), full and s.cost or nil)
  end
  ns.charDB.synced = true
end

local function show()
  if not open then return end
  -- Our rows hold secure buttons (H.BindRow), so the game blocks showing or hiding our window in
  -- combat: it would stay hidden with Blizzard's made invisible. Blizzard's stays until combat ends.
  if InCombatLockdown and InCombatLockdown() then
    trace("opened in combat: Blizzard's window until it ends")
    print("|cffffd100Enhanced Beast Trainer|r: the game says you are in combat, so this is Blizzard's window until combat ends.")
    isBeast, showAfterCombat = false, true
    return
  end
  showAfterCombat = false
  isBeast = detectBeastTraining()
  trace(("show: Beast Training %s, use window %s"):format(tostring(isBeast), tostring(ns.Options.Get("useWindow"))))
  if not isBeast or not ns.Options.Get("useWindow") then
    ns.Window.Deactivate()
    restoreBlizzard()
    return
  end
  scan()
  -- if anything here fails on this client, Blizzard's own window is left as it was
  local ok, err = pcall(ns.Window.Activate)
  if not ok then
    pcall(ns.Window.Deactivate)
    restoreBlizzard()
    print("|cffffd100Enhanced Beast Trainer|r: couldn't open the training window, using Blizzard's. " ..
      "Please report what /beasttrainer debug prints. (" .. tostring(err) .. ")")
  end
end

local function isBeastTrainingSpell(id)
  local ok, yes = pcall(function()
    if id == nil or (issecretvalue and issecretvalue(id)) then return false end
    if id == BEAST_TRAINING then return true end
    local name, ours = ns.SpellName(id), ns.SpellName(BEAST_TRAINING)
    return name ~= nil and ours ~= nil and name == ours
  end)
  return ok and yes
end

-- Casting Beast Training while its window is open: the game closes the trainer and opens it
-- again (Classic Era closed it). Ours closes, and what the cast opens is closed too.
local function castSent(spell)
  if not isBeastTrainingSpell(spell) then return end
  trace(("Beast Training cast (window %s)"):format(container and container:IsShown() and "open" or "closed"))
  if open and isBeast and container and container:IsShown() then
    toggleUntil = GetTime() + 2
    H.Close()
  end
end

-- Our window with no trainer open, or closed again. Blizzard's Train button goes on it as always, so
-- its code is loaded first; the window only keeps one button.
function H.ToggleBrowse()
  if open and isBeast then return end
  if browsing then
    H.Close()
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    print("|cffffd100Enhanced Beast Trainer|r: the training window can't be opened in combat.")
    return
  end
  if C_AddOns and C_AddOns.LoadAddOn then pcall(C_AddOns.LoadAddOn, "Blizzard_TrainerUI") end
  hookBlizzard()
  browsing = true
  local ok, err = pcall(ns.Window.Activate)
  trace(("browse: activate %s %s"):format(tostring(ok), tostring(err)))
  if not ok then
    browsing = false
    pcall(ns.Window.Deactivate)
  end
end

-- The game refuses Beast Training with no pet out, on the client's side: how far that gets as events
-- differs, so what asked for the spell is watched too. All of it can happen for one click.
local lastAttempt = -10
local function beastTrainingAttempted()
  if UnitExists("pet") or not ns.db or not ns.Options.Get("useWindow") then return end
  if GetTime() - lastAttempt < 0.3 then return end
  lastAttempt = GetTime()
  trace("Beast Training asked for with no pet out")
  H.ToggleBrowse()
end
local function watchCalls(owner, name, spellFrom)
  if type(owner[name]) ~= "function" then return end
  hooksecurefunc(owner, name, function(...)
    local ok, spell = pcall(spellFrom, ...)
    if ok and spell and isBeastTrainingSpell(spell) then beastTrainingAttempted() end
  end)
end
local function fromAction(slot)
  local kind, id = GetActionInfo(slot)
  return kind == "spell" and id or nil
end
local function fromSpellbook(slot, bank)
  local item = C_SpellBook.GetSpellBookItemInfo(slot, bank)
  return item and item.spellID
end
local function asGiven(spell) return spell end
watchCalls(_G, "UseAction", fromAction)
watchCalls(_G, "CastSpellByID", asGiven)
watchCalls(_G, "CastSpellByName", asGiven)
if C_SpellBook then watchCalls(C_SpellBook, "CastSpellBookItem", fromSpellbook) end

local events = CreateFrame("Frame")
for _, event in ipairs({ "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED" }) do
  pcall(events.RegisterEvent, events, event)
end
for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED" }) do
  if not (events.RegisterUnitEvent and pcall(events.RegisterUnitEvent, events, event, "player")) then
    pcall(events.RegisterEvent, events, event)
  end
end
for _, event in ipairs({ "ADDON_LOADED", "ADDON_ACTION_FORBIDDEN", "ADDON_ACTION_BLOCKED",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
  pcall(events.RegisterEvent, events, event)
end

local function spellText(spell)
  local ok, text = pcall(function()
    if issecretvalue and issecretvalue(spell) then return "secret" end
    return ("%s %s"):format(tostring(spell), tostring(spell and ns.SpellName(spell)))
  end)
  return ok and text or "?"
end

events:SetScript("OnEvent", function(_, event, ...)
  if event == "UNIT_SPELLCAST_SENT" then
    local unit, _, _, spell = ...
    if unit == "player" then
      trace("cast sent: " .. spellText(spell))
      castSent(spell)
    end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_FAILED" then
    local unit, _, spell = ...
    if unit == "player" then
      trace(event:sub(16):lower() .. ": " .. spellText(spell))
      if event == "UNIT_SPELLCAST_FAILED" and isBeastTrainingSpell(spell) then beastTrainingAttempted() end
    end
  elseif event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then
    local addon, fn = ...
    trace(("%s: %s %s"):format(event, tostring(addon), tostring(fn)))
  elseif event == "ADDON_LOADED" then
    if ... == "Blizzard_TrainerUI" then hookBlizzard() end
  elseif event == "PLAYER_REGEN_DISABLED" then
    -- the last moment the game still allows it (combat's restrictions begin after this event):
    -- past it our open window could not be closed until combat ended
    if ((open and isBeast) or browsing) and container and container:IsShown() then
      trace("combat started: closing")
      H.Close()
      restoreBlizzard()
      print("|cffffd100Enhanced Beast Trainer|r: closed for combat. Cast Beast Training to open it again.")
    end
  elseif event == "PLAYER_REGEN_ENABLED" then
    if showAfterCombat then show() end
  elseif event == "TRAINER_CLOSED" then
    showAfterCombat = false
    local ours = container and container:IsShown()
    trace(("TRAINER_CLOSED (%s, our window %s)"):format(closingByUs and "by us" or "by the game",
      ours and "open" or "closed"))
    if ours and not closingByUs then outsideCloseAt = GetTime() end
    open, isBeast = false, false
    ns.Window.Deactivate()
    -- Blizzard hides its window first, then its look is put back (also when ours wasn't open)
    revealed = false
    C_Timer.After(0, function() if not open then restoreBlizzard() end end)
  elseif event == "TRAINER_SHOW" then
    -- a pet was summoned and Beast Training cast: the window opens for real, as usual
    if browsing then
      browsing = false
      ns.Window.Deactivate()
    end
    -- shown again while our window is open: Beast Training cast again (Forever reopens it
    -- without closing it first); not right after a Train click, which may relist it
    local again = open and isBeast and container and container:IsShown() and GetTime() - lastTrainClick > 2
    open = true
    hookBlizzard()
    -- the game closed the trainer under our open window and opens it again at once: that is
    -- Beast Training cast again, even when the cast itself wasn't seen
    local reopened = GetTime() - outsideCloseAt < 0.6
    trace(("TRAINER_SHOW%s%s%s"):format(GetTime() < toggleUntil and " (after our recast close)" or "",
      reopened and " (right after the game closed it)" or "", again and " (while our window was open)" or ""))
    if GetTime() < toggleUntil or reopened or again then
      outsideCloseAt = -10
      -- reopened by the same cast that closed it
      toggleUntil = 0
      hideBlizzard()
      C_Timer.After(0, function()
        hideBlizzard()
        endSession("recast toggles it closed")
        if container and container:IsShown() then container:Hide() end
      end)
      return
    end
    -- after Blizzard's trainer window has loaded and shown itself
    C_Timer.After(0, show)
  elseif event == "TRAINER_UPDATE" and not isBeast then
    trace("TRAINER_UPDATE")
  elseif isBeast then
    trace("TRAINER_UPDATE")
    scan()
    hideBlizzard()
    ns.Window.Refresh()
  end
end)

function H.Debug(say)
  say(("combat: lockdown %s, player %s, pet %s; waiting for combat to end: %s"):format(
    tostring(InCombatLockdown and InCombatLockdown()), tostring(UnitAffectingCombat("player")),
    tostring(UnitAffectingCombat("pet")), tostring(showAfterCombat)))
  local fns = {}
  for _, name in ipairs({ "GetNumTrainerServices", "GetTrainerServiceInfo", "GetTrainerServiceItemLink",
      "GetTrainerServiceLevelReq", "GetTrainerServiceCost", "SelectTrainerService", "BuyTrainerService",
      "CloseTrainer" }) do
    fns[#fns + 1] = name .. "=" .. tostring(_G[name] ~= nil or (C_Trainer and C_Trainer[name] ~= nil) or false)
  end
  say("trainer API: " .. table.concat(fns, " "))
  local trainerType = C_Trainer and C_Trainer.GetTrainerType and select(2, pcall(C_Trainer.GetTrainerType))
  say(("trainer open: %s, Beast Training: %s, NPC: %s, type: %s"):format(tostring(open), tostring(isBeast),
    tostring(UnitExists("npc") and UnitName("npc") or "none"), tostring(trainerType)))
  local names = {}
  for f in pairs(blizzardFrames()) do names[#names + 1] = f:GetName() end
  say("Blizzard trainer frames shown: " .. (#names > 0 and table.concat(names, ", ") or "none"))
  local bIndex, bSecure = blizzardSelection()
  say(("rows clicking straight through to Blizzard's list: %d"):format(boundRows()))
  local box = ClassTrainerFrame and ClassTrainerFrame.ScrollBox
  say(("Blizzard's list: %s rows, kept tall: %s"):format(
    tostring(type(box) == "table" and box.GetFrameCount and box:GetFrameCount()), tostring(tallList)))
  say(("selected: ours %s, Blizzard's %s (%s), Train button %s on %s; Blizzard's list shown: %s"):format(
    tostring(selected), tostring(bIndex), bSecure and "set by Blizzard" or "TAINTED",
    trainButton == ClassTrainerTrainButton and trainButton ~= nil and "Blizzard's" or "placeholder",
    trainButton and trainButton:GetParent() and (trainButton:GetParent():GetName() or "our window") or "-",
    tostring(revealed)))
  local n = call("GetNumTrainerServices") or 0
  say(("services: %d (first 40 below)"):format(n))
  for i = 1, math.min(n, 40) do
    local name, sub, status = serviceInfo(i)
    local cost = { call("GetTrainerServiceCost", i) }
    for k = 1, #cost do cost[k] = tostring(cost[k]) end
    local spell = spellOf(i)
    say(("  #%d %s | rank=%s | status=%s | level=%s | spell=%s | pet knows=%s | cost=%s"):format(i, tostring(name),
      tostring(sub), tostring(status), tostring(call("GetTrainerServiceLevelReq", i)), tostring(spell),
      tostring(spell and petKnows(spell) or false), table.concat(cost, ",")))
  end
  -- why ranks count as the hunter's (Forever): which game check says so
  for _, a in ipairs({ "Growl", "Great Stamina" }) do
    local info, parts = ns.Abilities[a], {}
    for rank, id in ipairs(info and info.spells or {}) do
      if rank > 4 then break end
      local function ask(fn, ...)
        if not fn then return "-" end
        local ok, v = pcall(fn, ...)
        return ok and tostring(v) or "err"
      end
      parts[#parts + 1] = ("%d:%s/%s/%s"):format(rank, ask(IsPlayerSpell, id),
        ask(C_SpellBook and C_SpellBook.IsSpellKnown, id), ask(IsSpellKnown, id))
    end
    say(("%s known by IsPlayerSpell/C_SpellBook.IsSpellKnown/IsSpellKnown: %s"):format(a, table.concat(parts, " ")))
  end
  if n > 0 then
    local raw = { call("GetTrainerServiceInfo", 1) }
    local parts = {}
    for k = 1, 6 do parts[k] = ("%s(%s)"):format(tostring(raw[k]), type(raw[k])) end
    say("  raw GetTrainerServiceInfo(1): " .. table.concat(parts, ", "))
  end
  say(("recent events (now %.2f):"):format(GetTime()))
  for _, line in ipairs(log) do say("  " .. line) end
  local learnLog = ns.charDB and ns.charDB.learnLog or {}
  say(("learn messages, kept across sessions (%d):"):format(#learnLog))
  for _, line in ipairs(learnLog) do say("  " .. line) end
end
