local ADDON_NAME, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

local db, charDB

local function rankOf(text) return tonumber(tostring(text or ""):match("%d+")) or 1 end
local function costKey(ability, rank) return ability .. ":" .. rank end

-- spell ID -> ability, rank (Forever's data has spell IDs; Classic Era's doesn't)
ns.BySpell = {}
for ability, info in pairs(ns.Abilities) do
  for rank, id in ipairs(info.spells or {}) do ns.BySpell[id] = { ability = ability, rank = rank } end
end

---------------------------------------------------------------------------
-- What the pet has, and what the hunter knows
---------------------------------------------------------------------------

---@return table<string, integer> trained Highest rank of each ability in the pet's spellbook
local function petTrainedRanks()
  local trained = {}
  ns.ForEachPetSpell(function(name, sub)
    if ns.Abilities[name] then
      local r = rankOf(sub)
      if r > (trained[name] or 0) then trained[name] = r end
    end
  end)
  return trained
end

local function isKnown(ability, rank)
  return charDB.known[ability] and charDB.known[ability][rank] or false
end

-- Records that the hunter knows a rank. announce: it was just learned, so a rank from a tamed
-- beast that wasn't known before gets the toast. Returns true when it was new.
local function learnRank(ability, rank, announce)
  if not charDB or not ns.Abilities[ability] or isKnown(ability, rank) then return false end
  charDB.known[ability] = charDB.known[ability] or {}
  charDB.known[ability][rank] = true
  if announce and not ns.Abilities[ability].trainer then ns.Toast.Show(ability, rank) end
  return true
end

-- A rank listed by Beast Training: the hunter knows it. cost: its training points, if given.
local function recordListed(ability, rank, cost)
  learnRank(ability, rank, false)
  if cost then db.costs[costKey(ability, rank)] = cost end
end

-- Forever lists pet ranks as the hunter's spells. The first check after logging in only fills
-- in what is already known; later ones announce what was just learned.
local synced = false
local function syncKnownSpells()
  if not charDB then return end
  local changed = false
  for id, r in pairs(ns.BySpell) do
    if not isKnown(r.ability, r.rank) and ns.IsPlayerSpell(id) then
      changed = learnRank(r.ability, r.rank, synced) or changed
      if synced and ns.Host and ns.Host.Trace then
        ns.Host.Trace(("spellbook: learned %s %d"):format(r.ability, r.rank))
      end
    end
  end
  synced = true
  return changed
end

-- Until Beast Training has been opened once, borrow what Field Guide read from it
local function importFieldGuide()
  if not ns.Options.UseFieldGuide() then return end
  local craft = FieldGuideCharDB and FieldGuideCharDB.knownBy and FieldGuideCharDB.knownBy.craft
  if charDB.synced or type(craft) ~= "table" then return end
  for ability, ranks in pairs(craft) do
    if ns.Abilities[ability] then
      charDB.known[ability] = charDB.known[ability] or {}
      for r in pairs(ranks) do charDB.known[ability][r] = true end
    end
  end
end

-- 0 when the game doesn't tell (see ns.PointsKnown)
local function availablePoints()
  local total, spent = ns.TrainingPoints()
  return (total or 0) - (spent or 0)
end

-- Training points of a rank: what Beast Training said, or the data's
local function costOf(ability, rank)
  local cost = db.costs[costKey(ability, rank)]
  if cost then return cost end
  local info = ns.Abilities[ability]
  return info and info.costs and info.costs[rank]
end

local function petFamily()
  local family = UnitCreatureFamily("pet")
  return family and (ns.FamilyAlias[family] or family)
end

---------------------------------------------------------------------------
-- Active ability slots
---------------------------------------------------------------------------

-- nil: no limit (the data says false)
if ns.MaxActiveAbilities ~= false then ns.MaxActive = ns.MaxActiveAbilities or 4 end

-- true when a pet with this many active abilities has no slot left for another
function ns.SlotsFull(count)
  return ns.MaxActive ~= nil and count >= ns.MaxActive
end

-- "3 / 4", or just "3" with no limit
function ns.SlotsText(count, sep)
  if not ns.MaxActive then return tostring(count) end
  return ("%d%s%d"):format(count, sep or " / ", ns.MaxActive)
end

local function isPassive(ability)
  local info = ns.Abilities[ability]
  return info ~= nil and info.passive == true
end

---@return string[] active The active abilities the pet knows (each uses one of ns.MaxActive slots), sorted
local function petActiveAbilities(trained)
  local list = {}
  for name in pairs(trained or petTrainedRanks()) do
    if not isPassive(name) then list[#list + 1] = name end
  end
  table.sort(list)
  return list
end

---@return string[]|nil families The pet families that can learn an ability; nil: every family (Pet Trainer abilities)
local function familiesFor(ability)
  local info = ns.Abilities[ability]
  if info and info.trainer then return nil end
  local out = {}
  for family, list in pairs(ns.Families) do
    for _, a in ipairs(list) do
      if a == ability then out[#out + 1] = family; break end
    end
  end
  table.sort(out)
  return out
end

local function highestRankAt(ability, level)
  local best = 0
  for r, lvl in ipairs(ns.Abilities[ability].levels) do
    if lvl <= level then best = r end
  end
  return best
end

---------------------------------------------------------------------------
-- Where a rank is learned: Trueshot Lodge's data or Hunter's Field Guide
---------------------------------------------------------------------------

-- Field Guide is optional: nil when it isn't the chosen source, isn't loaded, or doesn't have
-- this ability
local function fieldGuideAbility(ability)
  if not ns.Options.UseFieldGuide() then return end
  local fg = _G.HuntersFieldGuide
  return fg and fg.Abilities and fg.Abilities[ability] and fg or nil
end

local function openFieldGuide(ability, rank)
  local fg = fieldGuideAbility(ability)
  if not fg then return end
  if FieldGuideFrame and not FieldGuideFrame:IsShown() then fg:ToggleUI() end
  fg:OpenAbility(ability, rank)
end

-- What the source's button is called; nil when there is no window to open for this ability
local function teacherWindow(ability)
  if ns.Options.TeacherSource() == "trueshot" then
    local listed = ns.Trueshot.teachers[ability] or (ns.Trueshot.pages and ns.Trueshot.pages[ability])
    return listed and ns.Options.TrueshotOpener() and "Trueshot Lodge" or nil
  end
  return fieldGuideAbility(ability) and "Field Guide" or nil
end

-- Trueshot Lodge keeps its window to itself: other addons can only toggle it (its slash command). But
-- each of its side tabs (Common, Unique, Passive) reopens on the ability and rank saved for it in
-- TrueshotLodgeDB.global.selections ("sticky selections", on by default) whenever the tab is chosen.
-- So the rank is saved there, the window opened, and the tab chosen afresh: another tab, then its own.
-- The side tabs are the window's children that carry a tab key; choosing one runs their click handler.
local function trueshotTab(key)
  local frame = _G.TrueshotLodgeFrame
  if not (frame and frame.GetChildren) then return nil end
  for _, child in ipairs({ frame:GetChildren() }) do
    if child.key == key and (child.customMouseUpHandler or child:GetScript("OnMouseUp")) then return child end
  end
end

local function chooseTrueshotTab(key)
  local tab = trueshotTab(key)
  if not tab then return false end
  local handler = tab.customMouseUpHandler or tab:GetScript("OnMouseUp")
  return (pcall(handler, tab, "LeftButton", true))
end

---@return boolean opened on the rank (false: only the window could be shown)
local function openTrueshot(ability, rank)
  local open = ns.Options.TrueshotOpener()
  if not open then return false end
  local page = ns.Trueshot.pages and ns.Trueshot.pages[ability]
  local db = _G.TrueshotLodgeDB
  local saved = type(db) == "table" and type(db.global) == "table" and db.global
  if not (page and saved) then
    open("") -- an ability it doesn't list: the window as before
    return false
  end
  local key, tab, ranks = page[1], page[2], page[3]
  local index = 1
  for i, r in ipairs(ranks) do
    if r == rank then index = i end
  end
  if type(saved.selections) ~= "table" then saved.selections = {} end
  saved.selections[tab] = { ability = key, rank = index }
  local frame = _G.TrueshotLodgeFrame
  if not (frame and frame:IsShown()) then open("") end -- shown, not toggled shut
  frame = _G.TrueshotLodgeFrame
  if not (frame and frame:IsShown()) then return false end
  -- choosing the tab it is already on does nothing, so another one first
  chooseTrueshotTab(tab == "FAMILIES" and "UNIQUE" or "FAMILIES")
  return chooseTrueshotTab(tab)
end
ns.OpenTrueshot = openTrueshot

-- The source's window on this ability and rank
local function openTeacherWindow(ability, rank)
  if ns.Options.TeacherSource() == "trueshot" then
    openTrueshot(ability, rank)
  else
    openFieldGuide(ability, rank)
  end
end

local function levelOf(text) return tonumber(tostring(text or ""):match("%d+")) or 0 end

-- The zone of these the hunter is in, or nil
local function zoneHere(zones)
  local real = GetRealZoneText and GetRealZoneText()
  local sub = GetZoneText and GetZoneText()
  real, sub = real and real:lower(), sub and sub:lower()
  for _, zone in ipairs(zones) do
    local name = zone:lower()
    if name == real or name == sub then return zone end
  end
end

-- Trueshot Lodge's beasts for a rank, ready to show. The data never changes, so they are kept.
local trueshotTeachers = {}
local function fromTrueshot(ability, rank)
  local ranks = ns.Trueshot.teachers[ability]
  if not (ranks and ranks[rank]) then return end
  local key = costKey(ability, rank)
  local list = trueshotTeachers[key]
  if list then return list end
  list = {}
  for i, id in ipairs(ranks[rank]) do
    local beast = ns.Trueshot.beasts[id]
    local zones = {}
    for _, area in ipairs(beast.z or {}) do
      -- the game names the zone, in the player's language
      local name = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
      if name and name ~= "" then zones[#zones + 1] = name end
    end
    list[i] = { name = beast.n, level = beast.l or "?", zones = zones }
  end
  trueshotTeachers[key] = list
  return list
end

-- Field Guide's beasts for a rank, and how many of them its discovery mode still hides: beasts
-- not studied yet stay unnamed
local function fromFieldGuide(ability, rank)
  local fg = fieldGuideAbility(ability)
  local info = fg and fg.Abilities[ability].ranks[rank]
  if not info then return end
  local list, hidden = {}, 0
  for _, t in ipairs(info.by or {}) do -- { beast, zone, level }
    local ok, visible = pcall(fg.TeacherVisible, fg, t[1], ability, rank)
    if ok and visible == false then
      hidden = hidden + 1
    else
      list[#list + 1] = { name = t[1], level = t[3], zones = { t[2] } }
    end
  end
  return list, hidden
end

-- The beasts the chosen source names for a rank, each { name, level, zones }, and how many it
-- hides; nil when the source has nothing to say about this ability
local function teachersOf(ability, rank)
  if ns.Options.TeacherSource() == "trueshot" then return fromTrueshot(ability, rank) end
  return fromFieldGuide(ability, rank)
end

-- How many beasts in the hunter's zone teach this rank (only beasts the source shows)
local function teachersHere(ability, rank)
  local count = 0
  for _, t in ipairs(teachersOf(ability, rank) or {}) do
    if zoneHere(t.zones) then count = count + 1 end
  end
  return count
end

-- Writes where a rank can be learned; out has GameTooltip's AddLine/AddDoubleLine
local function addTeachers(out, ability, rank, limit)
  if ns.Abilities[ability].trainer then
    out:AddLine("Taught by any Pet Trainer.", 1, 1, 1)
    return
  end
  local teachers, hidden = teachersOf(ability, rank)
  if not teachers then
    out:AddLine("Learned by taming a beast that knows this rank.", 1, 1, 1)
    if ns.Options.TeacherSource() == "fieldguide" and ns.Options.FieldGuideState() == "missing" then
      out:AddLine("Install Hunter's Field Guide to see which beasts.", 0.6, 0.6, 0.6)
    end
    return
  end
  hidden = hidden or 0

  -- beasts in the zone the hunter is in come first
  table.sort(teachers, function(a, b)
    local ha, hb = zoneHere(a.zones) ~= nil, zoneHere(b.zones) ~= nil
    if ha ~= hb then return ha end
    local la, lb = levelOf(a.level), levelOf(b.level)
    if la ~= lb then return la < lb end
    return a.name < b.name
  end)

  out:AddLine("Tame a beast that teaches it:", 1, 0.82, 0)
  local shown = math.min(#teachers, limit or 8)
  for i = 1, shown do
    local t = teachers[i]
    local beast = ("%s (%s)"):format(t.name, t.level)
    local here = zoneHere(t.zones)
    if here then
      out:AddDoubleLine(beast, here .. " - you are here", 0.25, 1, 0.25, 0.25, 1, 0.25)
    else
      local where = t.zones[1] or "Unknown zone"
      if #t.zones > 1 then where = ("%s +%d"):format(where, #t.zones - 1) end
      out:AddDoubleLine(beast, where, 1, 1, 1, 0.7, 0.7, 0.7)
    end
  end
  if #teachers > shown then
    out:AddLine(("...and %d more"):format(#teachers - shown), 0.6, 0.6, 0.6)
  end
  if hidden > 0 then
    out:AddLine(("%d not yet discovered in Field Guide"):format(hidden), 0.6, 0.6, 0.6)
  end
  if #teachers + hidden == 0 then
    -- WoW Forever is new: many teachers past level 30 haven't been found yet
    out:AddLine("No beast is known to teach this rank yet.", 0.6, 0.6, 0.6)
  end
  if ns.Trueshot then
    local source = ns.Options.TeacherSource() == "trueshot" and "Trueshot Lodge" or "Hunter's Field Guide"
    out:AddLine("Source: " .. source, 0.6, 0.6, 0.6)
  end
end

-- shared with the training window, the hosts and the toast
ns.rankOf, ns.costKey, ns.costOf = rankOf, costKey, costOf
ns.petTrainedRanks, ns.learnRank, ns.recordListed = petTrainedRanks, learnRank, recordListed
ns.highestRankAt, ns.petFamily, ns.availablePoints = highestRankAt, petFamily, availablePoints

-- The game tells the pet's training points right now ("?" in the window when not)
function ns.PointsKnown() return ns.TrainingPoints() ~= nil end

-- A rank the pet can pay for: free ones always; others only when the points are known and
-- enough (unknown or negative points: not trainable)
function ns.Affordable(cost, points)
  if cost == 0 then return true end
  if cost == nil or not ns.PointsKnown() then return false end
  return cost <= (points or availablePoints())
end

-- Why the pet can't be trained right now: "none" (no pet out), "dead", or nil when it can
function ns.PetBlocked()
  if not UnitExists("pet") then return "none" end
  local dead = UnitIsDead("pet")
  if issecretvalue and issecretvalue(dead) then return nil end
  return dead and "dead" or nil
end

ns.fieldGuideAbility, ns.openFieldGuide, ns.addTeachers = fieldGuideAbility, openFieldGuide, addTeachers
ns.isPassive, ns.petActiveAbilities, ns.familiesFor = isPassive, petActiveAbilities, familiesFor
ns.teachersHere, ns.teacherWindow, ns.openTeacherWindow = teachersHere, teacherWindow, openTeacherWindow

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("UNIT_PET")
events:RegisterEvent("UNIT_LEVEL")
events:RegisterEvent("SPELLS_CHANGED")
-- not every client has these; only the training window's header uses the last two
pcall(events.RegisterEvent, events, "UNIT_PET_TRAINING_POINTS")
pcall(events.RegisterEvent, events, "UNIT_PET_EXPERIENCE")
pcall(events.RegisterEvent, events, "UNIT_HAPPINESS")
pcall(events.RegisterEvent, events, "UNIT_HEALTH") -- the pet died or was revived
local lastBlocked
events:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 ~= ADDON_NAME then return end
    BeastTrainerDB = BeastTrainerDB or {}
    BeastTrainerCharDB = BeastTrainerCharDB or {}
    db, charDB = BeastTrainerDB, BeastTrainerCharDB
    db.costs = db.costs or {}
    -- before 3.5.5, Forever's reduced costs (a pet with the rank below) were saved as full ones
    if (db.costsVersion or 1) < 2 then wipe(db.costs); db.costsVersion = 2 end
    db.diagLog = nil -- left by the diagnostic build 3.3.3
    charDB.known = charDB.known or {}
    charDB.pets = charDB.pets or {} -- see Pets.lua
    ns.db, ns.charDB = db, charDB
    ns.Options.Init()
    return
  elseif event == "PLAYER_LOGIN" then
    importFieldGuide()
    syncKnownSpells()
    return
  elseif event == "SPELLS_CHANGED" then
    syncKnownSpells()
  elseif event == "UNIT_HEALTH" then
    if arg1 ~= "pet" then return end
    local blocked = ns.PetBlocked()
    if blocked == lastBlocked then return end
    lastBlocked = blocked
  elseif (event == "UNIT_PET" and arg1 ~= "player")
      or ((event == "UNIT_LEVEL" or event == "UNIT_PET_EXPERIENCE" or event == "UNIT_HAPPINESS") and arg1 ~= "pet") then
    return
  end
  ns.Window.Refresh()
end)
