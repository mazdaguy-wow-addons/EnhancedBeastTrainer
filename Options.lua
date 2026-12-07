local _, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

-- Beast Trainer settings: a panel under Options > AddOns. Settings are account-wide, in
-- BeastTrainerDB.options; the list filters are the same ones as the checkboxes on the
-- training window (BeastTrainerDB.window).

local O = {}
ns.Options = O

local FIELD_GUIDE = "HuntersFieldGuide"
local TRUESHOT = "TrueshotLodge"

local DEFAULTS = {
  useWindow = true,
  confirmNewActive = true,
  readyReminder = true,
  toast = true,
  toastSound = true,
  toastSoundChoice = 1,
  toastDuration = 5,
  toastScale = 1,
  fieldGuide = true,
  teacherSource = "trueshot",
}

local GREEN = { 0.25, 1, 0.25 }
local YELLOW = { 1, 0.82, 0 }
local GREY = { 0.55, 0.55, 0.55 }

local panel, category
local refreshers = {}

function O.Get(key)
  local opts = ns.db and ns.db.options
  if opts and opts[key] ~= nil then return opts[key] end
  return DEFAULTS[key]
end

function O.Set(key, value)
  ns.db.options[key] = value
end

---------------------------------------------------------------------------
-- Hunter's Field Guide: optional, so every use checks it is there
---------------------------------------------------------------------------

local IsAddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
local GetAddOnInfo = C_AddOns and C_AddOns.GetAddOnInfo or GetAddOnInfo
local GetAddOnMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata

---@return "loaded"|"disabled"|"missing"
function O.FieldGuideState()
  if IsAddOnLoaded(FIELD_GUIDE) then return "loaded" end
  local ok, name, _, _, _, reason = pcall(GetAddOnInfo, FIELD_GUIDE)
  if not ok or not name or reason == "MISSING" then return "missing" end
  return "disabled"
end

-- Where the beasts that teach a rank come from: "trueshot" or "fieldguide". Trueshot Lodge's data
-- ships with this addon on Forever (Data_Trueshot.lua); Classic Era only has Field Guide. Field
-- Guide chosen but no longer loaded falls back to the data that is always there.
function O.TeacherSource()
  if not ns.Trueshot then return "fieldguide" end
  if O.Get("teacherSource") == "fieldguide" and _G.HuntersFieldGuide then return "fieldguide" end
  return "trueshot"
end

-- Field Guide is the source, is loaded and the player wants it used
function O.UseFieldGuide()
  return O.TeacherSource() == "fieldguide" and O.Get("fieldGuide") and _G.HuntersFieldGuide ~= nil
end

-- What toggles Trueshot Lodge's window when that addon is loaded, or nil
function O.TrueshotOpener()
  return IsAddOnLoaded(TRUESHOT) and SlashCmdList and SlashCmdList.TRUESHOTLODGE or nil
end

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------

local function tooltip(widget, text)
  widget:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function label(parent, font, text)
  local fs = parent:CreateFontString(nil, "OVERLAY", font)
  fs:SetJustifyH("LEFT")
  fs:SetText(text or "")
  return fs
end

-- get/set read and write the setting; enabled (optional) greys the box out when false
local function check(parent, text, tip, get, set, enabled)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(26, 26)
  cb.label = label(cb, "GameFontHighlight", text)
  cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 1)
  cb:SetHitRectInsets(0, -cb.label:GetStringWidth() - 4, 0, 0)
  if tip then tooltip(cb, tip) end
  cb:SetScript("OnClick", function(self)
    set(self:GetChecked() and true or false)
    O.Refresh()
  end)
  refreshers[#refreshers + 1] = function()
    cb:SetChecked(get())
    local on = not enabled or enabled()
    cb:SetEnabled(on)
    cb.label:SetFontObject(on and "GameFontHighlight" or "GameFontDisable")
  end
  return cb
end

local function button(parent, text, width, onClick, tip)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  b:SetScript("OnClick", function(self) onClick(self); O.Refresh() end)
  if tip then tooltip(b, tip) end
  return b
end

-- "-" and "+" buttons around a value, as Hunter's Field Guide does it; format turns the
-- value into its text
local function stepper(parent, text, key, min, max, step, format, onChange)
  local row = CreateFrame("Frame", nil, parent)
  row:SetSize(400, 22)
  local title = label(row, "GameFontHighlight", text)
  title:SetPoint("LEFT", 4, 0)
  title:SetWidth(150)

  local function change(delta)
    local value = O.Get(key) + delta
    value = math.max(min, math.min(max, math.floor(value / step + 0.5) * step))
    O.Set(key, value)
    if onChange then onChange(value) end
  end
  local minus = button(row, "-", 26, function() change(-step) end)
  minus:SetPoint("LEFT", title, "RIGHT", 4, 0)
  local plus = button(row, "+", 26, function() change(step) end)
  plus:SetPoint("LEFT", minus, "RIGHT", 4, 0)
  local value = label(row, "GameFontHighlight")
  value:SetPoint("LEFT", plus, "RIGHT", 10, 0)

  refreshers[#refreshers + 1] = function()
    local v = O.Get(key)
    value:SetText(format(v))
    minus:SetEnabled(v > min + step / 2)
    plus:SetEnabled(v < max - step / 2)
  end
  return row
end

-- "<" and ">" through the toast sounds, with a button to hear the one shown
local function soundPicker(parent)
  local row = CreateFrame("Frame", nil, parent)
  row:SetSize(500, 22)
  local title = label(row, "GameFontHighlight", "Sound")
  title:SetPoint("LEFT", 4, 0)
  title:SetWidth(150)

  local function change(delta)
    local count = #ns.Toast.Sounds
    local index = (O.Get("toastSoundChoice") - 1 + delta) % count + 1
    O.Set("toastSoundChoice", index)
    ns.Toast.PlaySound(index)
  end
  local prev = button(row, "<", 26, function() change(-1) end)
  prev:SetPoint("LEFT", title, "RIGHT", 4, 0)
  local nextButton = button(row, ">", 26, function() change(1) end)
  nextButton:SetPoint("LEFT", prev, "RIGHT", 4, 0)
  local play = button(row, "Play", 50, function() ns.Toast.PlaySound() end)
  play:SetPoint("LEFT", nextButton, "RIGHT", 4, 0)
  local name = label(row, "GameFontHighlight")
  name:SetPoint("LEFT", play, "RIGHT", 10, 0)

  refreshers[#refreshers + 1] = function()
    local sound = ns.Toast.Sounds[O.Get("toastSoundChoice")] or ns.Toast.Sounds[1]
    name:SetText(sound.name)
    local on = O.Get("toast") and O.Get("toastSound")
    prev:SetEnabled(on)
    nextButton:SetEnabled(on)
    play:SetEnabled(on)
    title:SetFontObject(on and "GameFontHighlight" or "GameFontDisable")
  end
  return row
end

---------------------------------------------------------------------------
-- The panel
---------------------------------------------------------------------------

function O.Refresh()
  if not panel or not panel:IsVisible() then return end
  for _, refresh in ipairs(refreshers) do refresh() end
end

local function createPanel()
  panel = CreateFrame("Frame")
  panel.name = "Enhanced Beast Trainer"

  local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -8)
  scroll:SetPoint("BOTTOMRIGHT", -28, 8)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(560, 1)
  scroll:SetScrollChild(content)

  -- widgets stack down the page; gap is the space above each one
  local last, height = nil, 0
  local function place(widget, gap, indent)
    widget:ClearAllPoints()
    if last then
      widget:SetPoint("TOPLEFT", last, "BOTTOMLEFT", (indent or 0) - (last.indent or 0), -(gap or 4))
    else
      widget:SetPoint("TOPLEFT", content, "TOPLEFT", 16 + (indent or 0), -8)
    end
    widget.indent = indent or 0
    height = height + (gap or 4) + widget:GetHeight()
    last = widget
    return widget
  end
  local function heading(text) place(label(content, "GameFontNormal", text), 22) end
  local function note(text, indent)
    local fs = label(content, "GameFontHighlightSmall", text)
    fs:SetWidth(500 - (indent or 0))
    fs:SetTextColor(0.75, 0.75, 0.75)
    place(fs, 2, indent)
    return fs
  end

  local title = label(content, "GameFontNormalLarge", "Enhanced Beast Trainer")
  place(title)
  local version = GetAddOnMetadata("EnhancedBeastTrainer", "Version")
  note(version and ("Version " .. version) or "")

  -- Training window
  heading("Training window")
  place(check(content, "Use the Enhanced Beast Trainer window for Beast Training",
    "Off: Beast Training opens in Blizzard's own small window. Takes effect the next time you open Beast Training.",
    function() return O.Get("useWindow") end,
    function(v) O.Set("useWindow", v) end), 6)
  local windowOn = function() return O.Get("useWindow") end
  place(check(content, "Ask before teaching a new active ability",
    (ns.MaxActive and ("A pet can know at most " .. ns.MaxActive .. " active abilities. Before one of them is used up, a dialog shows the training point cost and how many active slots will be left. ")
      or "Before your pet learns a new active ability, a dialog shows the training point cost. ") ..
    "Passive abilities and higher ranks of abilities your pet already has train without asking.",
    function() return O.Get("confirmNewActive") end,
    function(v) O.Set("confirmNewActive", v); ns.Window.Refresh() end, windowOn), 0, 16)
  place(check(content, "Remind me when a rank becomes trainable",
    "When your pet levels up or gains training points and can now learn a rank you know, a chat line (and the toast, if it is on) tells you to visit Beast Training.",
    function() return O.Get("readyReminder") end,
    function(v) O.Set("readyReminder", v) end), 0, 16)
  local function listOption(text, key, tip)
    place(check(content, text, tip,
      function() return ns.Window.Settings()[key] end,
      function(v) ns.Window.Settings()[key] = v; ns.Window.Refresh() end, windowOn), 0, 16)
  end
  listOption("List what your pet already knows", "showKnown",
    "Shows the \"Known by your pet\" section. Same as the \"Known by pet\" box on the window.")
  listOption("List ranks you have not learned yet", "showUnlearned",
    "Lists ranks up to your level that you still have to learn, under \"Not learned yet\". Same as the \"Not learned\" box on the window.")
  listOption("List ranks above your level", "showUpcoming",
    "Adds ranks above your level to \"Not learned yet\", so you can see what's to come. Same as the \"Above my level\" box on the window.")
  listOption("List only ranks you can tame in this zone", "onlyHere",
    "Lists only the ranks you still have to learn that a beast in your current zone teaches, up to your level, and follows you as you change zones. \"Above my level\" and \"Other families\" add to it. Same as the \"Tame here\" box on the window.")
  listOption("List abilities of other pet families", "showAllFamilies",
    "Adds an \"Other Families\" group (Learned / Not learned) with the ranks your current pet's family can't learn (and which families can), and the not-learned sections cover every ability up to your level. Same as the \"Other families\" box on the window.")
  place(button(content, "Reset window size and position", 220, function() ns.Window.ResetLayout() end), 8, 4)

  -- Minimap button
  heading("Minimap button")
  place(check(content, "Show the minimap button",
    "Left-click it to open these options. Drag it to move it around the minimap.",
    function() return ns.Minimap.IsShown() end,
    function(v)
      ns.Minimap.SetShown(v)
    end), 6)
  place(button(content, "Reset button position", 160, function() ns.Minimap.ResetPosition() end), 8, 4)

  -- Toast
  heading("\"Learned\" toast")
  note("Shown when you learn a rank from a tamed beast that you did not know yet.")
  place(check(content, "Show the toast", nil,
    function() return O.Get("toast") end,
    function(v) O.Set("toast", v) end), 6)
  local toastOn = function() return O.Get("toast") end
  place(check(content, "Play a sound", nil,
    function() return O.Get("toastSound") end,
    function(v) O.Set("toastSound", v) end, toastOn), 0, 16)
  place(soundPicker(content), 4, 16)
  place(stepper(content, "Time on screen", "toastDuration", 2, 15, 1,
    function(v) return ("%d seconds"):format(v) end), 6, 16)
  place(stepper(content, "Size", "toastScale", 0.6, 1.6, 0.1,
    function(v) return ("%d%%"):format(v * 100 + 0.5) end, ns.Toast.ApplyScale), 4, 16)

  local testButton = button(content, "Show a test toast", 140, function() ns.Toast.Test() end)
  place(testButton, 10, 4)
  local moveButton = button(content, "Move toast", 110, function() ns.Toast.SetMoving(not ns.Toast.IsMoving()) end,
    "Shows the toast so you can drag it. Click again (or close the options) to lock it in place.")
  moveButton:SetPoint("LEFT", testButton, "RIGHT", 6, 0)
  local resetButton = button(content, "Reset position", 110, function() ns.Toast.ResetPosition() end)
  resetButton:SetPoint("LEFT", moveButton, "RIGHT", 6, 0)
  refreshers[#refreshers + 1] = function()
    moveButton:SetText(ns.Toast.IsMoving() and "Lock toast" or "Move toast")
  end

  -- Where beasts come from: Forever has two sources to choose from, Classic Era only Field Guide
  if ns.Trueshot then
    heading("Beast data")
    note("Which beasts teach each rank you have not learned, and where to find them.", 0)
    local function sourceOption(text, tip, source, enabled)
      place(check(content, text, tip,
        function() return O.TeacherSource() == source end,
        function()
          O.Set("teacherSource", source)
          if source == "fieldguide" then O.Set("fieldGuide", true) end
          ns.Window.Refresh()
        end, enabled), 2)
    end
    sourceOption("Trueshot Lodge", "A copy of Trueshot Lodge's data comes with Enhanced Beast Trainer, so this works without installing it.", "trueshot")
    sourceOption("Hunter's Field Guide", "Needs Hunter's Field Guide installed and enabled. Beasts you have not studied in its discovery mode stay unnamed.", "fieldguide",
      function() return O.FieldGuideState() == "loaded" end)

    local trueshotStatus = label(content, "GameFontHighlightSmall")
    trueshotStatus:SetWidth(500)
    place(trueshotStatus, 6)
    local openTrueshot = button(content, "Open Trueshot Lodge", 160, function()
      local open = O.TrueshotOpener()
      if open then open("") end
    end)
    place(openTrueshot, 6, 4)
    refreshers[#refreshers + 1] = function()
      local built = ns.Trueshot.version
      local installed = IsAddOnLoaded(TRUESHOT) and GetAddOnMetadata(TRUESHOT, "Version")
      if installed and installed ~= built then
        trueshotStatus:SetText(("Trueshot Lodge's data here is from version %s; you have version %s installed."):format(built, installed))
        trueshotStatus:SetTextColor(YELLOW[1], YELLOW[2], YELLOW[3])
      else
        trueshotStatus:SetText(("Trueshot Lodge's data here is from version %s."):format(built))
        trueshotStatus:SetTextColor(0.75, 0.75, 0.75)
      end
      openTrueshot:SetShown(O.TrueshotOpener() ~= nil)
    end
  end

  -- Hunter's Field Guide
  heading("Hunter's Field Guide  |cff8c8c8c(optional addon)|r")
  local status = label(content, "GameFontHighlight")
  place(status, 6)
  note(ns.Trueshot and "Enhanced Beast Trainer works without it. When it is installed, enabled and chosen under \"Beast data\", Enhanced Beast Trainer also:"
    or "Enhanced Beast Trainer works without it. When it is installed and enabled, Enhanced Beast Trainer also:", 0)
  note("-  lists the beasts that teach each rank you have not learned, and where to find them", 8)
  note("-  opens a rank in the Field Guide when you double-click it or press \"Field Guide\"", 8)
  note("-  borrows the ranks you know from it until you first open Beast Training", 8)
  if not ns.Trueshot then
    place(check(content, "Use Hunter's Field Guide", "Turn off to keep Enhanced Beast Trainer from using it, even when it is installed.",
      function() return O.Get("fieldGuide") end,
      function(v) O.Set("fieldGuide", v); ns.Window.Refresh() end,
      function() return O.FieldGuideState() == "loaded" end), 6)
  end
  local openGuide = button(content, "Open Field Guide", 140, function()
    local fg = _G.HuntersFieldGuide
    if fg and fg.ToggleUI and not (FieldGuideFrame and FieldGuideFrame:IsShown()) then fg:ToggleUI() end
  end)
  place(openGuide, 6, 4)
  refreshers[#refreshers + 1] = function()
    local state = O.FieldGuideState()
    if state == "loaded" then
      local v = GetAddOnMetadata(FIELD_GUIDE, "Version")
      status:SetText(("Status: installed and enabled%s"):format(v and (" (version " .. v .. ")") or ""))
      status:SetTextColor(GREEN[1], GREEN[2], GREEN[3])
    elseif state == "disabled" then
      status:SetText("Status: installed but not enabled. Turn it on in the AddOns list at character select.")
      status:SetTextColor(YELLOW[1], YELLOW[2], YELLOW[3])
    else
      status:SetText("Status: not installed")
      status:SetTextColor(GREY[1], GREY[2], GREY[3])
    end
    openGuide:SetShown(state == "loaded" and _G.HuntersFieldGuide ~= nil)
  end

  content:SetHeight(height + 30)

  panel:SetScript("OnShow", O.Refresh)
  -- closing the options locks the toast if it was being moved
  panel:SetScript("OnHide", function() if ns.Toast.IsMoving() then ns.Toast.SetMoving(false) end end)

  if Settings and Settings.RegisterCanvasLayoutCategory then
    category = Settings.RegisterCanvasLayoutCategory(panel, "Enhanced Beast Trainer")
    Settings.RegisterAddOnCategory(category)
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(panel)
  end
end

function O.Open()
  if category and Settings and Settings.OpenToCategory then
    Settings.OpenToCategory(category:GetID())
  elseif InterfaceOptionsFrame_OpenToCategory then
    -- called twice: the first call only opens the frame on some clients
    InterfaceOptionsFrame_OpenToCategory(panel)
    InterfaceOptionsFrame_OpenToCategory(panel)
  end
end

-- after BeastTrainerDB is loaded (Core's ADDON_LOADED)
function O.Init()
  ns.db.options = ns.db.options or {}
  createPanel()
end
