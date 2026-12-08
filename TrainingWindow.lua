local _, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

-- Beast Training, redrawn as a large two-pane window. Where it sits and how it reads and trains
-- ranks depends on the game: ns.Host is Classic Era's craft window (HostCraft.lua) or WoW
-- Forever's trainer window (HostTrainer.lua).

local W = {}
ns.Window = W
local H = ns.Host

local MARGIN = 10 -- our frame's inset inside the host frame
local ROW_HEIGHT = 18
local MIN_W, MIN_H = 700, 400 -- 700: the search and filter row, with "My pets", fits
local DEFAULTS = { width = 760, height = 500, showKnown = false, showUnlearned = true, showAllFamilies = false,
  showUpcoming = false, onlyHere = false }

local GREEN  = { 0.25, 1, 0.25 }
local YELLOW = { 1, 1, 0 }
local RED    = { 1, 0.35, 0.35 }
local GREY   = { 0.55, 0.55, 0.55 }
local WHITE  = { 1, 1, 1 }
local LABEL  = { 0.75, 0.75, 0.75 }
local ORANGE = { 1, 0.55, 0.15 }  -- no active slot left
local SLATE  = { 0.55, 0.65, 0.85 } -- another pet family's ability

local STATUS_COLOR = { ready = GREEN, level = YELLOW, points = YELLOW, unlearned = RED, upcoming = LABEL, known = GREY,
  full = ORANGE, family = SLATE }

-- The list is split in groups, each with its own sections: the pet's active and passive
-- abilities, and (with "Other families") the ranks only other pet families can learn
local GROUPS = {
  { key = "active",  title = "Active Abilities" },
  { key = "passive", title = "Passive Abilities" },
  { key = "family",  title = "Other Families" },
}

-- title: "%s" is the pet's family
local SECTIONS = {
  { key = "ready",     title = "Ready to train" },
  { key = "full",      title = "No active slot left" },
  { key = "waiting",   title = "Not trainable yet" },
  -- ranks the hunter hasn't learned; "Not learned" shows those up to the hunter's level, "Above my
  -- level" adds the higher ones (status "upcoming") to the same section
  { key = "unlearned", title = "Not learned yet" },
  -- "Other Families" group only: the ranks the hunter knows, then the ones still to learn
  { key = "family",          title = "Learned",     option = "showAllFamilies" },
  { key = "familyUnlearned", title = "Not learned", option = "showAllFamilies" },
  { key = "known",     title = "Known by your pet",  option = "showKnown" },
}

local HAPPINESS = { { "Unhappy", RED }, { "Content", YELLOW }, { "Happy", GREEN } }

local frame, listScroll, listContent, detailScroll, detailContent, searchBox
local rows, display = {}, {}
local selectedKey, current
local active = false
local slots = {}          -- active abilities the pet knows, from the last build
local confirm, confirmKey -- the "new active ability" dialog, and the rank it was opened for

local function keyOf(ability, rank) return ability .. ":" .. rank end
local HEADER_BUTTON_W = 124 -- "Field Guide" / "Trueshot Lodge" and "Add to plan" / "Remove from plan" in the detail pane

local function hex(c) return ("|cff%02x%02x%02x"):format(c[1] * 255, c[2] * 255, c[3] * 255) end

local function settings()
  local s = ns.db.window
  if not s then s = {}; ns.db.window = s end
  for k, v in pairs(DEFAULTS) do
    if s[k] == nil then s[k] = v end
  end
  s.collapsed = s.collapsed or {}
  if s.width < MIN_W then s.width = MIN_W end
  return s
end

local function iconOf(e)
  local icon = e.index and H.Icon(e.index)
  if icon then return icon end
  local info = ns.Abilities[e.ability]
  local spell = info and (info.spell or (info.spells and info.spells[1]))
  return info and (info.icon or (spell and ns.SpellIcon(spell))) or 134400
end

---------------------------------------------------------------------------
-- What to list
---------------------------------------------------------------------------
-- Every Beast Training rank becomes an entry with a status: ready, level (pet too low),
-- points (not enough training points), full (a new active ability, but the pet already has
-- ns.MaxActive) or known (pet has it; only its highest known rank is kept). Ranks the pet's
-- family cannot learn are counted, or listed as family with "Other families". Ranks the pet
-- could use at its level but the hunter never learned are added as unlearned. Entries go in
-- the Active or Passive group.

-- free ranks (Growl) stay trainable even when the pet's points are negative; when the points
-- aren't known ("?"), only free ranks count as affordable
local function affordable(cost, points) return ns.Affordable(cost, points) end

local function sortByName(a, b)
  if a.ability ~= b.ability then return a.ability < b.ability end
  return a.rank < b.rank
end

local function buildDisplay()
  local s = settings()
  local level, points = UnitLevel("pet") or 0, ns.availablePoints()
  local trained = ns.petTrainedRanks()
  local family = ns.petFamily()
  local familyAbilities = family and ns.Families[family]
  slots = ns.petActiveAbilities(trained)
  local slotsFull = ns.SlotsFull(#slots)

  -- abilities this pet's family can learn (its own and the Pet Trainer ones); nil when the pet
  -- or its family is unknown, and then nothing is treated as another family's
  local abilities, allowed = {}, nil
  if familyAbilities then
    for _, a in ipairs(familyAbilities) do abilities[#abilities + 1] = a end
    for _, a in ipairs(ns.TrainerAbilities) do abilities[#abilities + 1] = a end
    allowed = {}
    for _, a in ipairs(abilities) do allowed[a] = true end
  end
  local function forThisPet(a) return not allowed or allowed[a] or not ns.Abilities[a] end

  local search = searchBox and strtrim(searchBox:GetText() or ""):lower() or ""
  local function matches(ability) return search == "" or ability:lower():find(search, 1, true) end

  local groups = {}
  for _, g in ipairs(GROUPS) do
    groups[g.key] = {}
    for _, sec in ipairs(SECTIONS) do groups[g.key][sec.key] = {} end
  end
  local function add(section, e)
    -- "Tame here": only ranks still to learn that a beast in this zone teaches
    if s.onlyHere and not ((section == "unlearned" or section == "familyUnlearned")
        and ns.teachersHere(e.ability, e.rank) > 0) then
      return
    end
    e.passive = ns.isPassive(e.ability)
    local group = (section == "family" or section == "familyUnlearned") and "family"
      or (e.passive and "passive" or "active")
    table.insert(groups[group][section], e)
  end

  local topKnown, topListed, listed = {}, {}, {}
  local stats = { ready = 0, otherFamily = 0, full = 0 }

  -- Training a higher rank refunds the points spent on the rank the pet knows, so a rank costs
  -- its full cost minus that one's. Full costs come from Beast Training's list (it lists the
  -- known rank too), else the recorded/data cost.
  local services = H.Services()
  local listedCost = {}
  for _, service in ipairs(services) do
    if service.cost then listedCost[keyOf(service.name, ns.rankOf(service.sub))] = service.cost end
  end
  -- alreadyNet: the cost is Forever's Beast Training's, which has the points back taken off
  local function setNetCost(e, alreadyNet)
    local have = trained[e.ability] or 0
    e.fullCost = e.cost
    if not e.cost or have == 0 or have >= e.rank then return end
    if alreadyNet then
      local full = ns.costOf(e.ability, e.rank)
      if full and full > e.cost then e.fullCost, e.refund, e.refundRank = full, full - e.cost, have end
      return
    end
    local prev = listedCost[keyOf(e.ability, have)] or ns.costOf(e.ability, have)
    if prev and prev > 0 then
      e.refund, e.refundRank = math.min(prev, e.cost), have
      e.cost = e.cost - e.refund
    end
  end

  -- service.status "used": the pet knows it
  for _, service in ipairs(services) do
    local name, required = service.name, service.level
    local info = ns.Abilities[name]
    local rank = ns.rankOf(service.sub)
    if not required or required == 0 then required = info and info.levels[rank] or 0 end
    local cost = service.cost or ns.costOf(name, rank)
    local e = { ability = name, rank = rank, index = service.index, cost = cost or 0, level = required }
    if not forThisPet(name) then
      -- a rank the hunter knows, for a family this pet isn't
      stats.otherFamily = stats.otherFamily + 1
      if s.showAllFamilies and matches(name) then
        e.status, e.hunterKnows = "family", true
        add("family", e)
      end
    else
      topListed[name] = math.max(topListed[name] or 0, rank)
      listed[keyOf(name, rank)] = true
      if service.status == "used" or rank <= (trained[name] or 0) then
        e.status = "known"
        if not topKnown[name] or rank > topKnown[name].rank then topKnown[name] = e end
      else
        setNetCost(e, H.NetCosts and service.cost ~= nil)
        -- a new active ability takes a slot; with every slot used, the game refuses it
        e.newActive = not ns.isPassive(name) and not trained[name]
        if e.newActive and slotsFull then
          e.status = "full"
          stats.full = stats.full + 1
        else
          e.status = (level < required and "level") or (not affordable(e.cost, points) and "points") or "ready"
          if e.status == "ready" then stats.ready = stats.ready + 1 end
        end
        if matches(name) then
          add((e.status == "ready" and "ready") or (e.status == "full" and "full") or "waiting", e)
        end
      end
    end
  end
  -- Forever's Beast Training leaves out the ranks the pet knows: the pet's spellbook says which
  for name, rank in pairs(trained) do
    if not topKnown[name] or topKnown[name].rank < rank then
      local info = ns.Abilities[name]
      topKnown[name] = { ability = name, rank = rank, level = info.levels[rank] or 0,
        cost = ns.costOf(name, rank), status = "known" }
    end
  end
  for name, e in pairs(topKnown) do
    if matches(name) then add("known", e) end
  end

  -- Ranks the hunter hasn't learned: up to the hunter's level they go under "Not learned
  -- yet", and with "Above my level" the higher ones too. Without Other families: only this pet's family,
  -- and only its next rank up to the pet's level. With it: every rank of every ability, and
  -- another family's ranks under "Other Families".
  local playerLevel = UnitLevel("player") or 0
  local known = ns.charDB.known
  local function isKnown(a, rank) return listed[keyOf(a, rank)] or (known[a] and known[a][rank]) end
  local function addUnlearned(status, a, rank)
    if (status == "unlearned" and not s.showUnlearned and not s.onlyHere)
        or (status == "upcoming" and not s.showUpcoming) then
      return
    end
    local e = { ability = a, rank = rank, level = ns.Abilities[a].levels[rank],
      cost = ns.costOf(a, rank), status = status }
    if status ~= "family" then setNetCost(e) end
    add((status == "upcoming" and "unlearned") or (status == "family" and "familyUnlearned") or status, e)
  end

  -- "Tame here" looks at every rank up to the hunter's level, not only the pet's next one: a lower
  -- rank the hunter still lacks may be the one taught here. With no pet: every family's.
  local scope = abilities
  if s.showAllFamilies or (s.onlyHere and not familyAbilities) then
    scope = {}
    for a in pairs(ns.Abilities) do scope[#scope + 1] = a end
  end
  for _, a in ipairs(scope) do
    if matches(a) then
      local levels = ns.Abilities[a].levels
      if not forThisPet(a) then
        for rank, lvl in ipairs(levels) do
          if not isKnown(a, rank) and (lvl <= playerLevel or s.showUpcoming) then addUnlearned("family", a, rank) end
        end
      else
        if s.showAllFamilies or s.onlyHere then
          for rank, lvl in ipairs(levels) do
            if lvl <= playerLevel and not isKnown(a, rank) then addUnlearned("unlearned", a, rank) end
          end
        else
          local rank = ns.highestRankAt(a, level)
          if rank > math.max(trained[a] or 0, topListed[a] or 0) and not isKnown(a, rank) then
            addUnlearned("unlearned", a, rank)
          end
        end
        for rank, lvl in ipairs(levels) do
          if lvl > playerLevel and not isKnown(a, rank) then addUnlearned("upcoming", a, rank) end
        end
      end
    end
  end

  -- Group header, then its section headers and their entries
  wipe(display)
  for _, g in ipairs(GROUPS) do
    local shown, total = {}, 0
    for _, sec in ipairs(SECTIONS) do
      local list = groups[g.key][sec.key]
      if #list > 0 and (not sec.option or s[sec.option]) then
        shown[#shown + 1] = sec
        total = total + #list
      end
    end
    if total > 0 then
      local groupCollapsed = s.collapsed[g.key]
      display[#display + 1] = { header = true, depth = 1, collapseKey = g.key, collapsed = groupCollapsed,
        text = ("%s (%d)"):format(g.title, total) }
      if not groupCollapsed then
        for _, sec in ipairs(shown) do
          local list = groups[g.key][sec.key]
          table.sort(list, sortByName)
          local key = g.key .. ":" .. sec.key
          local collapsed = s.collapsed[key]
          display[#display + 1] = { header = true, depth = 2, section = sec.key, collapseKey = key, collapsed = collapsed,
            text = ("%s (%d)"):format(sec.title:format(family or "pet"), #list) }
          if not collapsed then
            for _, e in ipairs(list) do display[#display + 1] = e end
          end
        end
      end
    end
  end
  return stats
end

-- the rank the player picked, while it is listed; never one picked for them
local function findSelected()
  if not selectedKey then return end
  for _, e in ipairs(display) do
    if not e.header and keyOf(e.ability, e.rank) == selectedKey then return e end
  end
end

---------------------------------------------------------------------------
-- Train button
---------------------------------------------------------------------------

local function reasonText(e)
  if e and e.status == "ready" then
    local blocked = ns.PetBlocked()
    if blocked == "dead" then return "Your pet is dead" end
    if blocked == "none" then return "You have no pet out" end
  end
  if not e or e.status == "ready" then return "" end
  if e.status == "level" then return ("Pet level %d needed"):format(e.level) end
  if e.status == "points" then
    if not ns.PointsKnown() then return "Your pet's training points aren't known" end
    return ("%d more training points needed"):format(e.cost - ns.availablePoints())
  end
  if e.status == "known" then return "Your pet already knows this" end
  if e.status == "upcoming" then return ("You need to be level %d"):format(e.level) end
  if e.status == "full" then return ("No active slot left (%s used)"):format(ns.SlotsText(#slots, " of ")) end
  if e.status == "family" then return ("A %s can't learn this"):format(ns.petFamily() or "pet") end
  return "You have not learned this rank"
end

-- A new active ability uses up one of the pet's slots: ask first (the option is on by default)
local function needsConfirm(e)
  return e and e.status == "ready" and e.newActive and ns.Options.Get("confirmNewActive")
end

-- Where the Train button sits: on the window, or in the confirmation dialog. In Classic Era it
-- is Blizzard's own button (only its click may train), so it is moved, never clicked for the
-- player. Someone else (Skillet) may hold it: then it is left alone.
local function placeTrainButton(inDialog)
  local b = H.TrainButton()
  local parent = b:GetParent()
  if parent ~= frame and not (confirm and parent == confirm.box) then return end
  b:SetParent(inDialog and confirm.box or frame)
  b:ClearAllPoints()
  if inDialog then
    b:SetPoint("BOTTOMRIGHT", confirm.box, "BOTTOM", -6, 16)
  else
    b:SetPoint("RIGHT", frame.closeButton, "LEFT", -6, 0)
  end
  b:SetSize(100, 22)
  b:SetFrameLevel(b:GetParent():GetFrameLevel() + 5)
end

-- Blizzard enables Train for anything not already known; only allow ranks that can be trained
local function applyButtonState()
  if not active then return end
  local button = H.TrainButton()
  local trainable = current and current.status == "ready" and current.index == H.Selected()
    and not ns.PetBlocked() -- the game takes the click on a dead pet and says nothing
  -- Forever: Blizzard's Train trains what Blizzard's list has selected, and only a click in that
  -- list can select it. Another rank: pick it there first.
  local needsPick = trainable and H.Ready and not H.Ready(current.index)
  if needsPick then trainable = false end
  if frame.pick then
    frame.pick:SetShown(needsPick and not (confirm and confirm:IsShown()) or false)
  end
  if needsPick and not (confirm and confirm:IsShown()) then
    button:Hide()
    frame.trainProxy:Hide()
    frame.reason:SetText(H.BlizzardListShown() and
      ("Click %s (Rank %d) in Blizzard's list"):format(current.ability, current.rank) or "")
    return
  end
  if confirm and confirm:IsShown() then
    -- the dialog's Train only trains the rank it was opened for
    button:Show()
    button:SetEnabled(trainable and confirmKey == keyOf(current.ability, current.rank) or false)
    frame.trainProxy:Hide()
  elseif needsConfirm(current) then
    button:Hide()
    frame.trainProxy:Show()
    frame.trainProxy:SetEnabled(trainable or false)
  else
    frame.trainProxy:Hide()
    button:Show()
    button:SetEnabled(trainable or false)
  end
  frame.reason:SetText(reasonText(current))
end

---------------------------------------------------------------------------
-- Detail pane
---------------------------------------------------------------------------
-- A small line writer with GameTooltip's AddLine/AddDoubleLine, so ns.addTeachers can write
-- into the pane as well as into a tooltip.

local writer = { y = 0, n = 0, nd = 0, lines = {}, doubles = {} }

function writer:Reset()
  for _, fs in ipairs(self.lines) do fs:Hide() end
  for _, d in ipairs(self.doubles) do d[1]:Hide(); d[2]:Hide() end
  for _, fs in ipairs(self.cells or {}) do fs:Hide() end
  self.y, self.n, self.nd, self.nc = 0, 0, 0, 0
end

function writer:Width() return math.max(50, detailScroll:GetWidth() - 6) end

function writer:Line(text, c, font)
  self.n = self.n + 1
  local fs = self.lines[self.n]
  if not fs then
    fs = detailContent:CreateFontString(nil, "OVERLAY")
    fs:SetJustifyH("LEFT")
    self.lines[self.n] = fs
  end
  fs:SetFontObject(font)
  fs:SetWidth(self:Width())
  fs:ClearAllPoints()
  fs:SetPoint("TOPLEFT", detailContent, "TOPLEFT", 0, -self.y)
  fs:SetText(text)
  fs:SetTextColor(c[1], c[2], c[3])
  fs:Show()
  self.y = self.y + fs:GetStringHeight() + 4
end

function writer:AddLine(text, r, g, b)
  self:Line(text, { r or 1, g or 1, b or 1 }, "GameFontHighlight")
end

function writer:AddHeading(text)
  self:Line(text, { 1, 0.82, 0 }, "GameFontNormal")
end

function writer:AddDoubleLine(left, right, lr, lg, lb, rr, rg, rb)
  self.nd = self.nd + 1
  local d = self.doubles[self.nd]
  if not d then
    d = { detailContent:CreateFontString(nil, "OVERLAY", "GameFontHighlight"),
          detailContent:CreateFontString(nil, "OVERLAY", "GameFontHighlight") }
    d[1]:SetJustifyH("LEFT")
    d[2]:SetJustifyH("RIGHT")
    self.doubles[self.nd] = d
  end
  local width = self:Width()
  d[1]:SetWidth(width * 0.62)
  d[2]:SetWidth(width * 0.38)
  d[1]:ClearAllPoints()
  d[1]:SetPoint("TOPLEFT", detailContent, "TOPLEFT", 0, -self.y)
  d[2]:ClearAllPoints()
  d[2]:SetPoint("TOPRIGHT", detailContent, "TOPLEFT", width, -self.y)
  d[1]:SetText(left)
  d[2]:SetText(right)
  d[1]:SetTextColor(lr or 1, lg or 1, lb or 1)
  d[2]:SetTextColor(rr or 1, rg or 1, rb or 1)
  d[1]:Show()
  d[2]:Show()
  self.y = self.y + math.max(d[1]:GetStringHeight(), d[2]:GetStringHeight()) + 3
end

function writer:Pair(left, right, c)
  c = c or WHITE
  self:AddDoubleLine(left, right, LABEL[1], LABEL[2], LABEL[3], c[1], c[2], c[3])
end

function writer:Space(h) self.y = self.y + (h or 8) end

-- A table row: texts in columns, each a share of the width (fractions summing to 1)
writer.cells = {}
function writer:Columns(texts, widths, colors, font)
  local width, x, tallest = self:Width(), 0, 0
  self.nc = (self.nc or 0)
  for i, text in ipairs(texts) do
    self.nc = self.nc + 1
    local fs = self.cells[self.nc]
    if not fs then
      fs = detailContent:CreateFontString(nil, "OVERLAY")
      self.cells[self.nc] = fs
    end
    fs:SetFontObject(font or "GameFontHighlightSmall")
    fs:SetWidth(width * widths[i] - 4)
    fs:SetJustifyH(i == 1 and "LEFT" or "RIGHT")
    fs:SetWordWrap(false)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", detailContent, "TOPLEFT", x, -self.y)
    fs:SetText(text)
    local c = colors and colors[i] or WHITE
    fs:SetTextColor(c[1], c[2], c[3])
    fs:Show()
    tallest = math.max(tallest, fs:GetStringHeight())
    x = x + width * widths[i]
  end
  self.y = self.y + tallest + 3
end

local STATUS_TEXT = {
  ready = "Ready to train",
  level = "Your pet is not high enough level",
  points = "Not enough training points",
  unlearned = "You have not learned this rank",
  upcoming = "Above your level",
  known = "Your pet knows this rank",
  full = "No active slot left",
  family = "Your pet's family can't learn this",
}

-- What untraining this pet costs, and what re-teaching the plan would take
local function writeUntrain()
  local P = ns.Pets
  local rec = P.Current()
  local cost, how = P.UntrainCost(rec)
  local count = rec and rec.untrains or 0
  writer:AddHeading("Untraining at a Pet Trainer")
  local note = (how == "offered" and "the trainer's price")
    or (how == "estimated" and ("after %d untrain%s"):format(count, count == 1 and "" or "s"))
    or "if never untrained before"
  writer:Pair("Cost", ("%s  |cff8c8c8c(%s)|r"):format(P.Money(cost), note))
  writer:AddLine("It costs more each time the same pet is untrained: 10s, 50s, 1g, 2g, 3g ... up to 10g.",
    LABEL[1], LABEL[2], LABEL[3])
  local total, spent = ns.TrainingPoints()
  if not total then return end
  writer:Pair("Points back", ("%d  (you would have %d)"):format(spent, total))
  local summary, plan = P.PlanSummary(rec)
  if #summary == 0 then
    writer:AddLine("Make this pet's plan in the Planner to see what re-teaching it costs.", LABEL[1], LABEL[2], LABEL[3])
    return
  end
  local planCost, planComplete = P.PlanCost(plan)
  writer:Pair("Re-teach the plan", (planComplete and "%d TP" or "at least %d TP"):format(planCost))
  local left = total - planCost
  writer:Pair("Left after that", left, left >= 0 and WHITE or RED)
end

-- The ability header (icon, name, buttons) belongs to a rank. Without it (My pets, the planner,
-- nothing selected) the text starts at the top of the pane, not under an empty band.
local function showDetailHeader(shown)
  if detailScroll.headerShown == shown then return end
  detailScroll.headerShown = shown
  frame.detailHeader:SetShown(shown)
  frame.detailDivider:SetShown(shown)
  detailScroll:ClearAllPoints()
  detailScroll:SetPoint("TOPLEFT", 12, shown and -70 or -12)
  detailScroll:SetPoint("BOTTOMRIGHT", -28, 8)
end

-- Training points as text: "15 TP", "free", "? TP"
local function tpText(cost)
  if cost == nil then return "? TP" end
  return cost == 0 and "free" or (cost .. " TP")
end

-- "My pets": every pet this character has had out, with what it knew then
local function renderPets()
  writer:Reset()
  showDetailHeader(false)
  writer:AddHeading("My pets")
  writer:AddLine("Abilities are remembered while a pet is out; stabled pets can't be read until you summon them.",
    LABEL[1], LABEL[2], LABEL[3])
  local all = ns.Pets.All()
  if #all == 0 then
    writer:Space(8)
    writer:AddLine("No pet remembered yet. Summon your pets, or visit a Stable Master.", GREY[1], GREY[2], GREY[3])
  end
  for _, p in ipairs(all) do
    local rec = p.rec
    writer:Space(10)
    local where = p.current and "out now" or (rec.stabled and "stabled" or "not out")
    writer:Line(("%s  |cff8c8c8cLevel %s %s, %s|r"):format(rec.name or "?", tostring(rec.level or "?"), rec.family or "", where),
      p.current and GREEN or WHITE, "GameFontNormal")
    local loyalty = ns.Pets.ParseLoyalty(rec.loyalty)
    if rec.loyalty then
      writer:Pair("Loyalty", loyalty and ("%d of %d"):format(loyalty, ns.Pets.MaxLoyalty) or rec.loyalty)
    end
    local active, passive = {}, {}
    for ability, rank in pairs(rec.abilities or {}) do
      table.insert(ns.isPassive(ability) and passive or active, ("%s %d"):format(ability, rank))
    end
    table.sort(active)
    table.sort(passive)
    if rec.abilities then
      writer:Pair(("Active (%s)"):format(ns.SlotsText(#active, "/")), #active > 0 and table.concat(active, ", ") or "none",
        ns.SlotsFull(#active) and ORANGE or WHITE)
      writer:Pair("Passive", #passive > 0 and table.concat(passive, ", ") or "none")
    else
      writer:Pair("Abilities", "not seen yet: summon it once", GREY)
    end
    local plan = ns.Pets.PlanSummary(rec)
    if #plan > 0 then writer:Pair("Plan", table.concat(plan, ", ")) end
    if (rec.untrains or 0) > 0 or rec.offeredUntrainCost then
      local cost = ns.Pets.UntrainCost(rec)
      writer:Pair("Untrained", ("%d time%s, next: %s"):format(rec.untrains or 0, (rec.untrains or 0) == 1 and "" or "s",
        ns.Pets.Money(cost)))
    end
  end
  detailContent:SetHeight(math.max(1, writer.y))
end

local petsMode = false -- the detail pane shows "My pets"
local plannerMode = false -- the planner covers the list, and the detail pane shows the plan
local renderPlanner -- (the planner's detail pane, further down)

local function renderDetail(e)
  if plannerMode then return renderPlanner() end
  if petsMode then return renderPets() end
  writer:Reset()
  local header = frame.detailHeader
  if not e then
    showDetailHeader(false)
    local listed = false
    for _, d in ipairs(display) do
      if not d.header then listed = true break end
    end
    writer:AddLine(listed and "Select an ability in the list."
      or settings().onlyHere and "No beast in this zone teaches a rank you still need."
      or "Nothing to show. Try the filters above the list.", GREY[1], GREY[2], GREY[3])
    detailContent:SetHeight(writer.y)
    return
  end

  showDetailHeader(true)
  header.icon:SetTexture(iconOf(e))
  header.name:SetText(("%s  %sRank %d|r"):format(e.ability, hex(LABEL), e.rank))
  local sc = STATUS_COLOR[e.status]
  header.status:SetText(STATUS_TEXT[e.status])
  header.status:SetTextColor(sc[1], sc[2], sc[3])
  local sourceWindow = ns.teacherWindow(e.ability)
  if sourceWindow then header.fieldGuide:SetText(sourceWindow) end
  header.fieldGuide:SetShown(sourceWindow ~= nil)

  -- the text column ends where the button column begins
  local reserve = header.fieldGuide:IsShown() and (HEADER_BUTTON_W + 8) or 0
  header.name:ClearAllPoints()
  header.name:SetPoint("TOPLEFT", header.iconButton, "TOPRIGHT", 10, -1)
  header.name:SetPoint("TOPRIGHT", header, "TOPRIGHT", -reserve, -3)

  local petLevel, points = UnitLevel("pet") or 0, ns.availablePoints()

  local description = e.index and H.Description(e.index)
  if description and description ~= "" then
    writer:AddLine(description)
    writer:Space(10)
  end

  local trainedRank = ns.petTrainedRanks()[e.ability] or 0

  if e.status == "full" then
    writer:Line("No active slot left", ORANGE, "GameFontNormal")
    writer:AddLine(("Your pet already knows %d active abilities, the most a pet can have: %s."):format(
      #slots, table.concat(slots, ", ")))
    writer:AddLine("Passive abilities, and higher ranks of the abilities it already knows, still train as usual.",
      LABEL[1], LABEL[2], LABEL[3])
    writer:AddLine("To make room, a Pet Trainer can untrain your pet: it forgets every ability and gets all its " ..
      "training points back. Then teach it the ones you want.", LABEL[1], LABEL[2], LABEL[3])
    writer:Space(10)
    writeUntrain()
    writer:Space(10)
  elseif e.status == "family" then
    local families = ns.familiesFor(e.ability)
    writer:Line(("A %s can't learn %s"):format(ns.petFamily() or "pet", e.ability), SLATE, "GameFontNormal")
    if families and #families > 0 then
      writer:AddLine(("Learned by: %s."):format(table.concat(families, ", ")))
    end
    writer:AddLine(e.hunterKnows and "You have learned this rank." or "You have not learned this rank yet.",
      LABEL[1], LABEL[2], LABEL[3])
    writer:Space(10)
  end

  writer:AddHeading("Requirements")
  if e.passive then
    writer:Pair("Type", "Passive (no action slot)")
  elseif trainedRank > 0 then
    writer:Pair("Type", "Active (your pet has it)")
  elseif not ns.MaxActive then
    writer:Pair("Type", "Active (new for your pet)")
  else
    local free = math.max(0, ns.MaxActive - #slots)
    writer:Pair("Type", ("Active, needs a slot (%d of %d free)"):format(free, ns.MaxActive), free > 0 and WHITE or ORANGE)
  end
  if e.level and e.level > 0 then
    writer:Pair("Pet level", ("%d  (your pet: %d)"):format(e.level, petLevel), petLevel >= e.level and WHITE or RED)
  end
  if not e.cost then
    writer:Pair("Training points", "unknown", GREY)
  elseif e.status == "known" then
    writer:Pair("Training points", e.cost == 0 and "Free" or e.cost, GREY)
  elseif not ns.PointsKnown() then
    writer:Pair("Training points", e.cost == 0 and "Free" or (e.cost .. "  (your pet's points: unknown)"),
      e.cost == 0 and WHITE or RED)
  else
    writer:Pair("Training points", e.cost == 0 and "Free" or e.cost, affordable(e.cost, points) and WHITE or RED)
    if e.refund then
      writer:Pair("", ("%d, minus %d back from Rank %d"):format(e.fullCost, e.refund, e.refundRank), GREY)
    end
    writer:Pair("Available", points)
    if e.cost == 0 then
      writer:Pair("Left after training", points)
    elseif e.cost <= points then
      writer:Pair("Left after training", points - e.cost)
    else
      writer:Pair("Short by", e.cost - points, RED)
    end
  end

  local info = ns.Abilities[e.ability]
  if info then
    local trained = ns.petTrainedRanks()[e.ability] or 0
    local known = ns.charDB.known[e.ability] or {}
    writer:Space(10)
    writer:AddHeading("All ranks")
    if trained > 0 then
      writer:AddLine(("Your pet knows Rank %d."):format(trained), LABEL[1], LABEL[2], LABEL[3])
    else
      writer:AddLine(("Your pet does not know %s yet."):format(e.ability), LABEL[1], LABEL[2], LABEL[3])
    end
    for r, lvl in ipairs(info.levels) do
      local cost = ns.costOf(e.ability, r)
      local state, c
      if r <= trained then
        state, c = "Pet knows", GREY
      elseif known[r] then
        state, c = "Learned", lvl <= petLevel and GREEN or YELLOW
      else
        state, c = info.trainer and "Pet Trainer" or "Not learned", RED
      end
      local left = ("Rank %d   level %d%s"):format(r, lvl, cost and ("   %d TP"):format(cost) or "")
      local lc = r == e.rank and WHITE or LABEL
      writer:AddDoubleLine((r == e.rank and "> " or "   ") .. left, state, lc[1], lc[2], lc[3], c[1], c[2], c[3])
    end
  end

  if e.status == "unlearned" or e.status == "upcoming" or (e.status == "family" and not e.hunterKnows) then
    writer:Space(10)
    ns.addTeachers(writer, e.ability, e.rank, 25)
    if ns.fieldGuideAbility(e.ability) then
      writer:Space(6)
      writer:AddLine("Double-click it in the list to open it in Hunter's Field Guide.", GREY[1], GREY[2], GREY[3])
    end
  end

  detailContent:SetHeight(math.max(1, writer.y))
end

---------------------------------------------------------------------------
-- List rows
---------------------------------------------------------------------------

local function Row_OnClick(self)
  local e = self.entry
  if not e then return end
  if e.header then
    local collapsed = settings().collapsed
    collapsed[e.collapseKey] = not collapsed[e.collapseKey] or nil
  else
    selectedKey = keyOf(e.ability, e.rank)
    petsMode = false
  end
  W.Refresh()
end

local function Row_OnDoubleClick(self)
  local e = self.entry
  if e and (e.status == "unlearned" or e.status == "upcoming" or e.status == "family") then
    ns.openFieldGuide(e.ability, e.rank)
  end
end

local function createRow(i)
  local row = CreateFrame("Button", nil, listContent)
  row:SetHeight(ROW_HEIGHT)
  row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
  row:SetPoint("RIGHT", listContent, "RIGHT", 0, 0)
  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

  row.selected = row:CreateTexture(nil, "BACKGROUND")
  row.selected:SetAllPoints()
  row.selected:SetColorTexture(1, 1, 1, 0.15)

  row.expand = row:CreateTexture(nil, "ARTWORK")
  row.expand:SetSize(14, 14)
  row.expand:SetPoint("LEFT", 2, 0)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("LEFT", 4, 0)
  row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

  row.tp = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.tp:SetPoint("RIGHT", -4, 0)
  row.tp:SetWidth(44)
  row.tp:SetJustifyH("RIGHT")
  row.lvl = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.lvl:SetPoint("RIGHT", row.tp, "LEFT", -4, 0)
  row.lvl:SetWidth(40)
  row.lvl:SetJustifyH("RIGHT")
  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  row.name:SetPoint("RIGHT", row.lvl, "LEFT", -4, 0)
  row.name:SetJustifyH("LEFT")
  row.name:SetWordWrap(false)

  row:SetScript("OnClick", Row_OnClick)
  row:SetScript("OnDoubleClick", Row_OnDoubleClick)
  return row
end

local function setRow(row, e)
  row.entry = e
  if e.header then
    -- depth 1: Active / Passive group, depth 2: a section inside it
    row.icon:Hide()
    row.expand:Show()
    row.expand:ClearAllPoints()
    row.expand:SetPoint("LEFT", 2 + (e.depth - 1) * 14, 0)
    row.expand:SetTexture(e.collapsed and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
    row.name:SetPoint("LEFT", row.expand, "RIGHT", 4, 0)
    row.name:SetText(e.text)
    if e.depth == 1 then
      row.name:SetFontObject("GameFontHighlight")
      row.name:SetTextColor(1, 1, 1)
    else
      row.name:SetFontObject("GameFontNormal")
      local c = (e.section == "full" and ORANGE) or ((e.section == "family" or e.section == "familyUnlearned") and SLATE) or { 1, 0.82, 0 }
      row.name:SetTextColor(c[1], c[2], c[3])
    end
    row.lvl:SetText("")
    row.tp:SetText("")
    row.selected:Hide()
    if H.BindRow then H.BindRow(row, nil) end
    return
  end

  row.expand:Hide()
  row.icon:Show()
  row.icon:ClearAllPoints()
  row.icon:SetPoint("LEFT", 30, 0)
  row.icon:SetTexture(iconOf(e))
  row.name:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
  row.name:SetFontObject("GameFontHighlight")
  local c = STATUS_COLOR[e.status]
  local planned = ns.Pets.PlannedRank(e.ability)
  local star = planned and e.rank <= planned and"|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12|t " or ""
  local here = ""
  if (e.status == "unlearned" or e.status == "upcoming" or (e.status == "family" and not e.hunterKnows))
      and ns.teachersHere(e.ability, e.rank) > 0 then
    here = "  |cff40ff40tame here|r"
  end
  row.name:SetText(("%s%s |cff8c8c8c(Rank %d)|r%s"):format(star, e.ability, e.rank, here))
  row.name:SetTextColor(c[1], c[2], c[3])

  local known = e.status == "known" or e.status == "family"
  local lc = (known and GREY) or ((e.status == "level" or e.status == "upcoming") and RED) or WHITE
  row.lvl:SetText(e.level and e.level > 0 and e.level or "-")
  row.lvl:SetTextColor(lc[1], lc[2], lc[3])

  local tc = (known and GREY) or (not affordable(e.cost or 0, ns.availablePoints()) and RED) or WHITE
  row.tp:SetText(not e.cost and "?" or e.cost == 0 and "Free" or e.cost)
  row.tp:SetTextColor(tc[1], tc[2], tc[3])

  row.selected:SetShown(keyOf(e.ability, e.rank) == selectedKey)
  -- Forever: a click on this row also selects the rank in Blizzard's hidden list
  if H.BindRow then H.BindRow(row, e.index) end
end

local function updateList()
  for i, e in ipairs(display) do
    rows[i] = rows[i] or createRow(i)
    setRow(rows[i], e)
    rows[i]:Show()
  end
  for i = #display + 1, #rows do
    rows[i]:Hide()
    if H.BindRow then H.BindRow(rows[i], nil) end
  end
  listContent:SetHeight(math.max(1, #display * ROW_HEIGHT))
end

---------------------------------------------------------------------------
-- Header and footer
---------------------------------------------------------------------------

local function updateHeader()
  local level = UnitLevel("pet") or 0
  SetPortraitTexture(frame.portrait, "pet")
  local blocked = ns.PetBlocked()
  local petName = UnitName("pet") or "No pet"
  frame.petName:SetText(blocked == "dead" and ("%s %s(dead)|r"):format(petName, hex(RED)) or petName)
  frame.petInfo:SetText(blocked == "none" and "" or ("Level %d %s"):format(level, ns.petFamily() or ""))

  local mood = {}
  local happiness, damage
  happiness, damage = ns.PetHappiness()
  local h = happiness and HAPPINESS[happiness]
  if h then
    mood[#mood + 1] = ("%s%s|r%s"):format(hex(h[2]), h[1], damage and (" (%d%% damage)"):format(damage) or "")
  end
  local loyaltyText = ns.Pets.LoyaltyText()
  local loyalty = ns.Pets.ParseLoyalty(loyaltyText)
  if loyalty then
    mood[#mood + 1] = ("Loyalty %d of %d"):format(loyalty, ns.Pets.MaxLoyalty)
  elseif loyaltyText then
    mood[#mood + 1] = loyaltyText
  end
  -- an unhappy pet loses loyalty (and runs away at the bottom); a happy one gains it fastest
  if happiness == 1 then
    mood[#mood + 1] = hex(RED) .. "losing loyalty: feed it!|r"
  elseif happiness == 2 and loyalty and loyalty < ns.Pets.MaxLoyalty then
    mood[#mood + 1] = hex(YELLOW) .. "feed it to keep it happy|r"
  end
  frame.mood:SetText(table.concat(mood, "   "))
  local foods = ns.PetFoods()
  frame.foods:SetText(#foods > 0 and ("%sEats:|r %s"):format(hex(LABEL), table.concat(foods, ", ")) or "")

  local xp, nextXP
  if GetPetExperience then xp, nextXP = GetPetExperience() end
  if nextXP and nextXP > 0 then
    frame.xp:SetMinMaxValues(0, nextXP)
    frame.xp:SetValue(xp)
    frame.xp.text:SetText(("XP  %d / %d  (%d%%)"):format(xp, nextXP, xp / nextXP * 100))
    frame.xp:Show()
  else
    frame.xp:Hide()
  end

  local used = #slots
  local sc = (ns.SlotsFull(used) and ORANGE) or (used > 0 and WHITE) or LABEL
  frame.slots.text:SetText(("Active abilities: %s%s|r"):format(hex(sc), ns.SlotsText(used)))
  frame.slots:SetShown(UnitExists("pet"))

  local total, spent = ns.TrainingPoints()
  if not total then
    frame.points:SetText("?")
    frame.points:SetTextColor(unpack(GREY))
    frame.pointsDetail:SetText("not shown by this game version")
    return
  end
  local points = total - spent
  frame.points:SetText(points)
  frame.points:SetTextColor(unpack(points > 0 and GREEN or WHITE))
  local forecast = ns.Pets.Forecast()
  frame.pointsDetail:SetText(("%d total, %d spent%s"):format(total, spent,
    forecast and ("  |  +%d per level"):format(forecast.perLevel) or ""))
end

local function updateFooter(stats)
  local blocked = ns.PetBlocked()
  if blocked == "dead" then
    frame.footer:SetText(hex(RED) .. "Your pet is dead. Revive it to train.|r")
    return
  elseif blocked == "none" then
    frame.footer:SetText(hex(YELLOW) .. "No pet out. Summon your pet and cast Beast Training to train.|r")
    return
  elseif H.Browsing and H.Browsing() then
    frame.footer:SetText(hex(YELLOW) .. "Cast Beast Training to train.|r")
    return
  end
  local text = stats.ready == 1 and "1 rank ready to train" or ("%d ranks ready to train"):format(stats.ready)
  if stats.full > 0 then
    text = text .. ("   %s%d blocked: no active slot left|r"):format(hex(ORANGE), stats.full)
  end
  if stats.otherFamily > 0 and not settings().showAllFamilies then
    text = text .. ("   |cff8c8c8c%d hidden: a %s cannot learn them|r"):format(stats.otherFamily, ns.petFamily() or "pet")
  end
  frame.footer:SetText(text)
end

---------------------------------------------------------------------------
-- Building the frame
---------------------------------------------------------------------------

local SOLID = "Interface\\Buttons\\WHITE8X8"

local function applySize()
  local s = settings()
  H.Frame():SetSize(s.width + 2 * MARGIN, s.height + 2 * MARGIN)
end

-- Classic Era's panel manager places CraftFrame whenever panels open or close. Once the window
-- has been dragged, it is put back at the saved spot after each of those placements.
local positioning = false

local function applyPosition()
  local pos = settings().position
  if not pos or positioning then return end
  positioning = true
  H.Frame():ClearAllPoints()
  H.Frame():SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.x, pos.y)
  positioning = false
end

local function startMoving()
  H.Frame():SetMovable(true)
  H.Frame():StartMoving()
end

local function stopMoving()
  local host = H.Frame()
  host:StopMovingOrSizing()
  host:SetUserPlaced(false) -- the saved setting places it, not layout-local.txt
  settings().position = { x = math.floor(host:GetLeft() + 0.5), y = math.floor(host:GetTop() + 0.5) }
  applyPosition()
end

local function makePane()
  local pane = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  pane:SetBackdrop({ bgFile = SOLID, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  pane:SetBackdropColor(0, 0, 0, 0.5)
  pane:SetBackdropBorderColor(0.45, 0.45, 0.45, 1)
  return pane
end

local function makeScroll(name, parent)
  local scroll = CreateFrame("ScrollFrame", name, parent, "UIPanelScrollFrameTemplate")
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(1, 1)
  scroll:SetScrollChild(content)
  return scroll, content
end

local function makeCheckbox(label, key, anchor, x)
  local cb = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  cb:SetPoint("LEFT", anchor, "RIGHT", x, 0)
  cb.label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cb.label:SetPoint("LEFT", cb, "RIGHT", 0, 1)
  cb.label:SetText(label)
  cb:SetHitRectInsets(0, -cb.label:GetStringWidth() - 4, 0, 0)
  cb:SetScript("OnShow", function(self) self:SetChecked(settings()[key]) end)
  cb:SetScript("OnClick", function(self)
    settings()[key] = self:GetChecked() and true or false
    W.Refresh()
  end)
  return cb
end

---------------------------------------------------------------------------
-- "New active ability" confirmation
---------------------------------------------------------------------------
-- Covers the window (nothing else can be clicked) and borrows the Train button as its confirm
-- button: in Classic Era only Blizzard's button may train, so the player's click on it is the
-- confirmation. Cancel, or closing the window, dismisses it.

local function hideConfirm()
  if confirm and confirm:IsShown() then confirm:Hide() end
end

local function createConfirm()
  confirm = CreateFrame("Frame", nil, frame)
  confirm:SetAllPoints(frame)
  confirm:SetFrameLevel(frame:GetFrameLevel() + 60)
  confirm:EnableMouse(true)
  local shade = confirm:CreateTexture(nil, "BACKGROUND")
  shade:SetAllPoints()
  shade:SetColorTexture(0, 0, 0, 0.6)
  confirm:Hide()

  local box = CreateFrame("Frame", nil, confirm, "BackdropTemplate")
  box:SetSize(400, 200)
  box:SetPoint("CENTER")
  box:SetBackdrop({ bgFile = SOLID, edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 32,
    insets = { left = 8, right = 8, top = 8, bottom = 8 } })
  box:SetBackdropColor(0.07, 0.07, 0.08, 1)
  confirm.box = box

  box.title = box:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  box.title:SetPoint("TOP", 0, -20)
  box.title:SetText("Teach a new active ability?")

  box.icon = box:CreateTexture(nil, "ARTWORK")
  box.icon:SetSize(36, 36)
  box.icon:SetPoint("TOPLEFT", 24, -50)
  box.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  box.name = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  box.name:SetPoint("LEFT", box.icon, "RIGHT", 10, 0)

  box.body = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  box.body:SetPoint("TOPLEFT", box.icon, "BOTTOMLEFT", 0, -10)
  box.body:SetPoint("RIGHT", -24, 0)
  box.body:SetJustifyH("LEFT")
  box.body:SetSpacing(3)

  box.cancel = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  box.cancel:SetSize(100, 22)
  box.cancel:SetPoint("BOTTOMLEFT", box, "BOTTOM", 6, 16)
  box.cancel:SetText(CANCEL or "Cancel")
  box.cancel:SetScript("OnClick", hideConfirm)

  confirm:SetScript("OnHide", function()
    confirmKey = nil
    placeTrainButton(false)
    applyButtonState()
  end)

  -- after the Train click has done its work, close the dialog (a post-hook: Blizzard's click runs
  -- untouched)
  H.TrainButton():HookScript("OnClick", function()
    if confirm:IsShown() then C_Timer.After(0, hideConfirm) end
  end)
end

local function openConfirm(e)
  if not e or e.status ~= "ready" or ns.PetBlocked() then return end
  if not confirm then createConfirm() end
  local box = confirm.box
  confirmKey = keyOf(e.ability, e.rank)
  box.icon:SetTexture(iconOf(e))
  box.name:SetText(("%s |cff8c8c8c(Rank %d)|r"):format(e.ability, e.rank))

  local lines = {}
  if not ns.HasTrainingPoints then
    lines[#lines + 1] = ("Training points: %s"):format(e.cost == 0 and "free" or e.cost)
  else
    local points = ns.availablePoints()
    lines[#lines + 1] = e.cost == 0 and "Training points: free"
      or ("Training points: %d  |cff8c8c8c(%d available, %d left after)|r"):format(e.cost, points, points - e.cost)
  end
  local after = #slots + 1
  local left = ns.MaxActive and ns.MaxActive - after
  if not ns.MaxActive then
    lines[#lines + 1] = ("Active abilities: %d now, %d after."):format(#slots, after)
  else
    lines[#lines + 1] = ("Active abilities: %d of %d now, %d after."):format(#slots, ns.MaxActive, after)
  end
  if not left then
    -- no limit: nothing to warn about
  elseif left <= 0 then
    lines[#lines + 1] = hex(ORANGE) .. "After this, your pet can't learn any more active abilities.|r"
  else
    lines[#lines + 1] = ("After this, your pet can learn %d more active %s."):format(left,
      left == 1 and "ability" or "abilities")
  end
  local planned = ns.Pets.PlannedRank(e.ability)
  if planned == 0 then
    lines[#lines + 1] = hex(ORANGE) .. ("Not in this pet's plan (%s).|r"):format(table.concat(ns.Pets.PlanSummary(), ", "))
  elseif planned and e.rank > planned then
    lines[#lines + 1] = hex(ORANGE) .. ("Above this pet's plan, which stops at rank %d: the extra points are spent for nothing.|r"):format(planned)
  end
  lines[#lines + 1] = "|cff8c8c8cPassive abilities and higher ranks don't use a slot.|r"
  box.body:SetText(table.concat(lines, "\n"))
  box:SetHeight(math.max(200, 100 + box.body:GetStringHeight() + 56))

  confirm:Show()
  placeTrainButton(true)
  applyButtonState()
end

-- The window's parent. Classic Era: UIParent, lined up over CraftFrame instead of inside it, so
-- addons that sweep up CraftFrame's children (What's Training moves them all into a frame of its
-- own) leave it alone. Forever: the host frame.
local function windowParent() return H.WindowParent and H.WindowParent() or H.Frame() end

-- same layer as Blizzard's frame, above it and its (faded) children
local function placeOverHost()
  local host = H.Frame()
  frame:SetFrameStrata(host:GetFrameStrata())
  if frame:GetFrameLevel() <= host:GetFrameLevel() then frame:SetFrameLevel(host:GetFrameLevel() + 30) end
  if windowParent() ~= host and host.GetEffectiveScale then
    frame:SetScale(host:GetEffectiveScale() / windowParent():GetEffectiveScale())
  end
end

---------------------------------------------------------------------------
-- The planner: like a talent calculator, plan the rank of each ability a pet should end up with,
-- within the points it has at max loyalty (level x 5), so none are wasted. The plan is in Pets.lua.
---------------------------------------------------------------------------

local planner        -- the panel over the list
local planTarget     -- what is planned: a pet's key, or "family:<family>"
local planSelected   -- the ability selected in the planner
local planRows = {}
local PLAN_ROW_H = 22

local function planTargetName(target)
  local rec = ns.Pets.TargetRecord(target)
  if rec then return ("%s (%s)"):format(rec.name or "?", rec.family or "?") end
  return ("Any %s"):format(ns.Pets.TargetFamily(target) or "?")
end

-- The plan on screen; a pet that was forgotten (released) falls back to the default
local function currentPlan()
  if not planTarget or not ns.Pets.TargetFamily(planTarget) then
    planTarget = ns.Pets.DefaultTarget()
  end
  return ns.Pets.PlanFor(planTarget), planTarget
end

-- How the pet planned for stands with an ability: what it has now (nil: a family plan)
local function petRankFor(ability)
  local rec = ns.Pets.TargetRecord(planTarget)
  if not rec then return nil end
  return rec.abilities and rec.abilities[ability] or 0
end

local function changeRank(ability, delta, all)
  local plan = currentPlan()
  local rank = plan.ranks[ability] or 0
  local max = ns.Pets.MaxRankAt(ability, plan.level)
  if all then rank = delta > 0 and max or 0 else rank = rank + delta end
  if delta > 0 then
    -- not past the budget: the highest rank that still fits
    local spent = ns.Pets.PlanCost(plan) - (ns.costOf(ability, plan.ranks[ability] or 0) or 0)
    local budget = ns.Pets.PlanBudget(plan)
    while rank > (plan.ranks[ability] or 0) and spent + (ns.costOf(ability, rank) or 0) > budget do rank = rank - 1 end
  end
  ns.Pets.SetPlanRank(plan, ability, rank)
  planSelected = ability
  W.Refresh()
end

-- What a rank does, in the game's words ("Increases your pet's armor by 240."). The client may not
-- have a spell's text yet: it is asked for once, and the planner redraws when it arrives.
local descRequested = {}
local function rankDescription(ability, rank)
  local info = ns.Abilities[ability]
  local id = info and info.spells and info.spells[rank]
  if not id then return nil end
  local text
  if C_Spell and C_Spell.GetSpellDescription then text = C_Spell.GetSpellDescription(id) end
  if (not text or text == "") and GetSpellDescription then text = GetSpellDescription(id) end
  if text and text ~= "" then return text end
  if not descRequested[id] and Spell and Spell.CreateFromSpellID then
    descRequested[id] = true
    local spell = Spell:CreateFromSpellID(id)
    if spell and not spell:IsSpellEmpty() then
      spell:ContinueOnSpellLoad(function() if plannerMode and active then W.Refresh() end end)
    end
  end
  return nil
end

local function planRowColor(ability, rank)
  local have = petRankFor(ability)
  if have == nil then return rank > 0 and WHITE or GREY end
  if rank == 0 and have == 0 then return GREY end
  if have > rank then return ORANGE end -- it knows more than the plan: only untraining removes it
  if have == rank then return GREEN end
  return YELLOW
end

local function createPlanRow(i)
  local row = CreateFrame("Button", nil, planner.content)
  row:SetHeight(PLAN_ROW_H)
  row:SetPoint("TOPLEFT", 0, -(i - 1) * PLAN_ROW_H)
  row:SetPoint("RIGHT", planner.content, "RIGHT", 0, 0)
  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  row.selected = row:CreateTexture(nil, "BACKGROUND")
  row.selected:SetAllPoints()
  row.selected:SetColorTexture(1, 1, 1, 0.15)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(18, 18)
  row.icon:SetPoint("LEFT", 4, 0)
  row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  row.tp = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.tp:SetPoint("RIGHT", -4, 0)
  row.tp:SetWidth(34)
  row.tp:SetJustifyH("RIGHT")
  row.lvl = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.lvl:SetPoint("RIGHT", row.tp, "LEFT", -2, 0)
  row.lvl:SetWidth(34)
  row.lvl:SetJustifyH("RIGHT")
  row.plus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  row.plus:SetSize(20, 18)
  row.plus:SetPoint("RIGHT", row.lvl, "LEFT", -6, 0)
  row.plus:SetText("+")
  row.rank = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  row.rank:SetPoint("RIGHT", row.plus, "LEFT", -2, 0)
  row.rank:SetWidth(36)
  row.rank:SetJustifyH("CENTER")
  row.minus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  row.minus:SetSize(20, 18)
  row.minus:SetPoint("RIGHT", row.rank, "LEFT", -2, 0)
  row.minus:SetText("-")
  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
  row.name:SetPoint("RIGHT", row.minus, "LEFT", -4, 0)
  row.name:SetJustifyH("LEFT")
  row.name:SetWordWrap(false)
  row:SetScript("OnClick", function(self)
    if self.ability then planSelected = self.ability; W.Refresh() end
  end)
  row.plus:SetScript("OnClick", function() changeRank(row.ability, 1, IsShiftKeyDown()) end)
  row.minus:SetScript("OnClick", function() changeRank(row.ability, -1, IsShiftKeyDown()) end)
  return row
end

local function setPlanRow(row, item, plan, spent, budget)
  row.ability = item.ability
  if item.header then
    row.icon:Hide()
    row.plus:Hide(); row.minus:Hide()
    row.name:SetFontObject("GameFontNormal")
    row.name:SetText(item.header)
    row.name:SetTextColor(1, 0.82, 0)
    row.rank:SetText(""); row.lvl:SetText(""); row.tp:SetText("")
    row.selected:Hide()
    return
  end
  local ability = item.ability
  local info = ns.Abilities[ability]
  local rank, max = plan.ranks[ability] or 0, ns.Pets.MaxRankAt(ability, plan.level)
  row.icon:Show()
  row.icon:SetTexture(iconOf({ ability = ability, rank = math.max(rank, 1) }))
  row.icon:SetDesaturated(rank == 0)
  row.name:SetFontObject("GameFontHighlight")
  row.name:SetText(ability)
  local c = planRowColor(ability, rank)
  row.name:SetTextColor(c[1], c[2], c[3])
  row.rank:SetText(("%d/%d"):format(rank, max))
  row.rank:SetTextColor(unpack(rank == max and max > 0 and GREEN or rank > 0 and WHITE or GREY))
  row.lvl:SetText(rank > 0 and info.levels[rank] or "")
  local cost = rank > 0 and ns.costOf(ability, rank)
  row.tp:SetText(rank == 0 and "" or (cost == nil and "?") or (cost == 0 and "Free") or cost)
  row.minus:Show(); row.plus:Show()
  row.minus:SetEnabled(rank > 0)
  local nextCost = rank < max and ns.costOf(ability, rank + 1)
  row.plus:SetEnabled(rank < max and (spent - (cost or 0) + (nextCost or 0)) <= budget)
  row.selected:SetShown(ability == planSelected)
end

local function updatePlanner()
  local plan = currentPlan()
  local family = ns.Pets.TargetFamily(planTarget)
  local spent, complete = ns.Pets.PlanCost(plan)
  local budget = ns.Pets.PlanBudget(plan)
  local left = budget - spent

  planner.target:SetText(planTargetName(planTarget) .. "  |TInterface\\Buttons\\Arrow-Down-Up:12|t")
  if not planner.level:HasFocus() then planner.level:SetText(plan.level) end
  local lc = (left < 0 and RED) or (left == 0 and GREEN) or YELLOW
  planner.points:SetText(("Points %s%d|r / %d  %s(%s)|r"):format(hex(lc), spent, budget, hex(lc),
    left < 0 and ("%d over"):format(-left) or left == 0 and "none left" or ("%d left"):format(left)))
  if not complete then planner.points:SetText(planner.points:GetText() .. " |cff8c8c8c+?|r") end
  local rec = ns.Pets.TargetRecord(planTarget)
  planner.fromPet:SetEnabled(rec ~= nil and rec.abilities ~= nil)

  local items = {}
  local active, passive = ns.Pets.PlanAbilities(family)
  items[#items + 1] = { header = "Active abilities" }
  for _, a in ipairs(active) do items[#items + 1] = { ability = a } end
  items[#items + 1] = { header = "Passive abilities" }
  for _, a in ipairs(passive) do items[#items + 1] = { ability = a } end
  for i, item in ipairs(items) do
    planRows[i] = planRows[i] or createPlanRow(i)
    setPlanRow(planRows[i], item, plan, spent, budget)
    planRows[i]:Show()
  end
  for i = #items + 1, #planRows do planRows[i]:Hide() end
  planner.content:SetHeight(#items * PLAN_ROW_H)
end

-- The menu of what can be planned: my pets, then any family
local function togglePlanMenu()
  local menu = planner.menu
  if menu:IsShown() then menu:Hide() return end
  for _, b in ipairs(menu.buttons) do b:Hide() end
  local entries = {}
  for _, p in ipairs(ns.Pets.All()) do
    entries[#entries + 1] = { text = ("%s  |cff8c8c8c%s, %s|r"):format(p.rec.name or "?", p.rec.family or "?",
      p.current and "out" or (p.rec.stabled and "stabled" or "not out")), target = p.key, wide = true }
  end
  local families = {}
  for family in pairs(ns.Families) do families[#families + 1] = family end
  table.sort(families)
  entries[#entries + 1] = { heading = "Any pet of a family" }
  for _, family in ipairs(families) do entries[#entries + 1] = { text = family, target = ns.Pets.FamilyTarget(family) } end

  local y, col, width = -10, 0, 260
  for i, e in ipairs(entries) do
    local b = menu.buttons[i]
    if not b then
      b = CreateFrame("Button", nil, menu)
      b:SetHeight(18)
      b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
      b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      b.text:SetPoint("LEFT", 4, 0)
      b.text:SetJustifyH("LEFT")
      menu.buttons[i] = b
    end
    b:ClearAllPoints()
    if e.heading or e.wide then
      if col == 1 then y, col = y - 18, 0 end
      b:SetPoint("TOPLEFT", 10, y)
      b:SetWidth(width - 20)
      y = y - 18
    else
      b:SetPoint("TOPLEFT", 10 + col * (width - 20) / 2, y)
      b:SetWidth((width - 20) / 2)
      if col == 1 then y = y - 18 end
      col = 1 - col
    end
    b.text:SetText(e.heading and (hex({ 1, 0.82, 0 }) .. e.heading .. "|r") or e.text)
    b:SetEnabled(e.target ~= nil)
    b:SetScript("OnClick", function()
      planTarget, planSelected = e.target, nil
      menu:Hide()
      W.Refresh()
    end)
    b:Show()
  end
  if col == 1 then y = y - 18 end
  menu:SetSize(width, -y + 10)
  menu:Show()
end

local function createPlanner()
  planner = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  planner:SetAllPoints(frame.left)
  -- above the list and the buttons it binds to Blizzard's rows, so no click reaches them
  planner:SetFrameLevel(frame.left:GetFrameLevel() + 20)
  planner:EnableMouse(true)
  planner:SetBackdrop({ bgFile = SOLID, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  planner:SetBackdropColor(0.07, 0.07, 0.08, 1)
  planner:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)
  planner:Hide()

  planner.target = CreateFrame("Button", nil, planner, "UIPanelButtonTemplate")
  planner.target:SetSize(190, 22)
  planner.target:SetPoint("TOPLEFT", 8, -8)
  planner.target:SetScript("OnClick", togglePlanMenu)
  planner.target:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Plan for", 1, 0.82, 0)
    GameTooltip:AddLine("One of your pets (each keeps its own plan), or any pet of a family, to plan one you haven't tamed yet.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  planner.target:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local levelLabel = planner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  levelLabel:SetPoint("LEFT", planner.target, "RIGHT", 12, 0)
  levelLabel:SetText("Level")
  planner.level = CreateFrame("EditBox", nil, planner, "InputBoxTemplate")
  planner.level:SetSize(28, 20)
  planner.level:SetPoint("LEFT", levelLabel, "RIGHT", 8, 0)
  planner.level:SetAutoFocus(false)
  planner.level:SetNumeric(true)
  planner.level:SetMaxLetters(2)
  local function applyLevel(self)
    local plan = currentPlan()
    local level = tonumber(self:GetText())
    if level and level > 0 then ns.Pets.SetPlanLevel(plan, level) end
    self:ClearFocus()
    W.Refresh()
  end
  planner.level:SetScript("OnEnterPressed", applyLevel)
  planner.level:SetScript("OnEditFocusLost", function(self) if self:GetText() ~= tostring(currentPlan().level) then applyLevel(self) end end)
  planner.level:SetScript("OnEscapePressed", function(self) self:SetText(currentPlan().level); self:ClearFocus() end)
  planner.level:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Pet level", 1, 0.82, 0)
    GameTooltip:AddLine(("The plan's points are this level x %d (loyalty %d, the most). Plan for %d to see the final build, or a lower level for what to train on the way."):format(
      ns.Pets.PlanPointsPerLevel, ns.Pets.MaxLoyalty, ns.Pets.MaxLevel()), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  planner.level:SetScript("OnLeave", function() GameTooltip:Hide() end)

  planner.points = planner:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  planner.points:SetPoint("TOPLEFT", planner.target, "BOTTOMLEFT", 2, -8)

  planner.reset = CreateFrame("Button", nil, planner, "UIPanelButtonTemplate")
  planner.reset:SetSize(60, 20)
  planner.reset:SetPoint("TOPRIGHT", -8, -8)
  planner.reset:SetText("Reset")
  planner.reset:SetScript("OnClick", function()
    wipe(currentPlan().ranks)
    W.Refresh()
  end)
  planner.fromPet = CreateFrame("Button", nil, planner, "UIPanelButtonTemplate")
  planner.fromPet:SetSize(70, 20)
  planner.fromPet:SetPoint("TOPRIGHT", planner.reset, "BOTTOMRIGHT", 0, -4)
  planner.fromPet:SetText("From pet")
  planner.fromPet:SetScript("OnClick", function()
    ns.Pets.PlanFromPet(currentPlan(), ns.Pets.TargetRecord(planTarget))
    W.Refresh()
  end)
  planner.fromPet:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Start the plan from what this pet knows now.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  planner.fromPet:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- column titles
  local colTP = planner:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  colTP:SetPoint("TOPRIGHT", -32, -64)
  colTP:SetWidth(34)
  colTP:SetJustifyH("RIGHT")
  colTP:SetText("TP")
  local colLevel = planner:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  colLevel:SetPoint("RIGHT", colTP, "LEFT", -2, 0)
  colLevel:SetWidth(34)
  colLevel:SetJustifyH("RIGHT")
  colLevel:SetText("Level")
  local colRank = planner:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  colRank:SetPoint("RIGHT", colLevel, "LEFT", -22, 0)
  colRank:SetWidth(36)
  colRank:SetText("Rank")

  planner.scroll, planner.content = makeScroll("BeastTrainerPlannerScroll", planner)
  planner.scroll:SetPoint("TOPLEFT", 6, -80)
  planner.scroll:SetPoint("BOTTOMRIGHT", -28, 6)
  planner.scroll:HookScript("OnSizeChanged", function(_, w) planner.content:SetWidth(w) end)

  planner.menu = CreateFrame("Frame", nil, planner, "BackdropTemplate")
  planner.menu:SetPoint("TOPLEFT", planner.target, "BOTTOMLEFT", 0, -2)
  planner.menu:SetFrameStrata("DIALOG")
  planner.menu:SetBackdrop({ bgFile = SOLID, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
    insets = { left = 4, right = 4, top = 4, bottom = 4 } })
  planner.menu:SetBackdropColor(0.05, 0.05, 0.06, 0.97)
  planner.menu:EnableMouse(true)
  planner.menu.buttons = {}
  planner.menu:Hide()
  planner:SetScript("OnHide", function() planner.menu:Hide() end)
end

renderPlanner = function()
  writer:Reset()
  showDetailHeader(false)
  local plan = currentPlan()
  local P = ns.Pets
  local rec = P.TargetRecord(planTarget)

  if planSelected and ns.Abilities[planSelected] then
    local ability, info = planSelected, ns.Abilities[planSelected]
    local rank, max = plan.ranks[ability] or 0, P.MaxRankAt(ability, plan.level)
    writer:Line(ability, { 1, 0.82, 0 }, "GameFontNormalLarge")
    writer:AddLine(rank > 0 and ("Planned: rank %d of %d, %s"):format(rank, #info.levels, tpText(ns.costOf(ability, rank)))
      or "Not in the plan.", LABEL[1], LABEL[2], LABEL[3])
    local have = petRankFor(ability)
    if have and have > 0 then
      writer:AddLine(("%s knows rank %d."):format(rec.name or "Your pet", have),
        unpack(have > rank and ORANGE or GREEN))
    end
    -- the description once, with the numbers that change between ranks as X; the amounts go in the table
    local texts, loaded = {}, true
    for r = 1, #info.levels do
      texts[r] = rankDescription(ability, r)
      if not texts[r] then loaded = false end
    end
    local general, column, amounts
    if loaded then general, column, amounts = P.RankEffects(texts) end
    writer:Space(6)
    if general then
      writer:AddLine(general)
    elseif loaded then
      writer:AddLine(texts[rank > 0 and rank or 1]) -- one rank only, or ranks worded differently
    else
      writer:AddLine("Loading the description...", GREY[1], GREY[2], GREY[3])
    end
    writer:Space(10)

    local known = ns.charDB.known[ability] or {}
    local widths = amounts and { 0.13, 0.13, 0.13, 0.25, 0.36 } or { 0.16, 0.16, 0.16, 0.52 }
    local gold = { 1, 0.82, 0 }
    local head = amounts and { "Rank", "Level", "TP", column, "Status" } or { "Rank", "Level", "TP", "Status" }
    local headColors = {}
    for i = 1, #head do headColors[i] = gold end
    writer:Columns(head, widths, headColors, "GameFontNormalSmall")
    for r, lvl in ipairs(info.levels) do
      local cost = ns.costOf(ability, r)
      local status, c
      if r > max then status, c = ("above level %d"):format(plan.level), GREY
      elseif have and have >= r then status, c = "pet has it", GREEN
      elseif info.trainer then status, c = known[r] and "you know it" or "Pet Trainer", WHITE
      elseif known[r] then status, c = "you know it", WHITE
      else status, c = "tame a beast", RED end
      local tc = r == rank and WHITE or LABEL
      local cells = { (r == rank and "> " or "") .. r, lvl, cost == nil and "?" or cost == 0 and "free" or cost }
      local colors = { tc, tc, tc }
      if amounts then cells[#cells + 1] = amounts[r]; colors[#colors + 1] = tc end
      cells[#cells + 1] = status
      colors[#colors + 1] = c
      writer:Columns(cells, widths, colors, r == rank and "GameFontHighlight" or "GameFontHighlightSmall")
    end
    if rank > 0 and not (known[rank] or info.trainer) then
      writer:Space(10)
      ns.addTeachers(writer, ability, rank, 12)
    end
    writer:Space(10)
    writer:AddLine("- and + change the planned rank (Shift-click: none or the highest).",
      GREY[1], GREY[2], GREY[3])
    detailContent:SetHeight(math.max(1, writer.y))
    return
  end

  local spent, complete = P.PlanCost(plan)
  local budget = P.PlanBudget(plan)
  writer:Line(("Plan for %s"):format(planTargetName(planTarget)), { 1, 0.82, 0 }, "GameFontNormalLarge")
  writer:AddLine(("At level %d and loyalty %d (the most), a pet has %d training points: %d per level."):format(
    plan.level, P.MaxLoyalty, budget, P.PlanPointsPerLevel), LABEL[1], LABEL[2], LABEL[3])
  writer:Space(6)
  writer:Pair("Planned", (complete and "%d TP" or "at least %d TP"):format(spent))
  local left = budget - spent
  writer:Pair(left < 0 and "Over the points by" or "Left over", math.abs(left), (left < 0 and RED) or (left == 0 and GREEN) or YELLOW)
  if left > 0 then
    writer:AddLine("Points left over are wasted: another rank or a passive could use them.", LABEL[1], LABEL[2], LABEL[3])
  end
  local summary = {}
  for ability, rank in pairs(plan.ranks) do summary[#summary + 1] = { ability, rank } end
  table.sort(summary, function(a, b) return a[1] < b[1] end)
  if #summary > 0 then
    writer:Space(8)
    writer:AddHeading("Abilities")
    for _, s in ipairs(summary) do
      local cost = ns.costOf(s[1], s[2])
      writer:Pair(s[1], ("rank %d, %s"):format(s[2], tpText(cost)))
    end
  else
    writer:Space(8)
    writer:AddLine("Nothing planned yet: add ranks with + in the list.", GREY[1], GREY[2], GREY[3])
  end

  if rec then
    local train, extra = P.PlanDiff(plan, rec)
    writer:Space(10)
    writer:AddHeading(("%s now"):format(rec.name or "Your pet"))
    if not rec.abilities then
      writer:AddLine("Not seen yet: summon it once to compare.", GREY[1], GREY[2], GREY[3])
    elseif #train == 0 and #extra == 0 then
      writer:AddLine("It knows exactly the plan.", GREEN[1], GREEN[2], GREEN[3])
    else
      for _, t in ipairs(train) do
        writer:Pair(t.ability, t.from > 0 and ("rank %d to %d"):format(t.from, t.rank) or ("learn rank %d"):format(t.rank), YELLOW)
      end
      if #extra > 0 then
        local names = {}
        for _, x in ipairs(extra) do
          names[#names + 1] = x.planned > 0 and ("%s %d (plan: %d)"):format(x.ability, x.rank, x.planned) or ("%s %d"):format(x.ability, x.rank)
        end
        writer:Space(4)
        writer:Line("Beyond the plan: " .. table.concat(names, ", "), ORANGE, "GameFontHighlight")
        writer:AddLine(("Only untraining at a Pet Trainer takes these back (%s): the pet forgets everything, then you teach it the plan."):format(
          P.Money(P.UntrainCost(rec))), LABEL[1], LABEL[2], LABEL[3])
      end
    end
    if (rec.level or 0) < plan.level then
      writer:AddLine(("It is level %d: ranks above that wait until it levels."):format(rec.level or 0), LABEL[1], LABEL[2], LABEL[3])
    end
  end
  writer:Space(10)
  writer:AddLine("Click an ability for its ranks and where to learn them.", GREY[1], GREY[2], GREY[3])
  detailContent:SetHeight(math.max(1, writer.y))
end

local function createFrame()
  frame = CreateFrame("Frame", "BeastTrainerFrame", windowParent(), "BackdropTemplate")
  frame:SetPoint("TOPLEFT", H.Frame(), "TOPLEFT", MARGIN, -MARGIN)
  frame:SetPoint("BOTTOMRIGHT", H.Frame(), "BOTTOMRIGHT", -MARGIN, MARGIN)
  frame:SetFrameLevel(H.Frame():GetFrameLevel() + 30)
  frame:SetToplevel(true)
  frame:EnableMouse(true) -- nothing reaches the Blizzard frame underneath
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", startMoving)
  frame:SetScript("OnDragStop", stopMoving)
  frame:SetBackdrop({ bgFile = SOLID, edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 32,
    insets = { left = 8, right = 8, top = 8, bottom = 8 } })
  frame:SetBackdropColor(0.07, 0.07, 0.08, 1)
  frame:Hide()
  -- something has been leaving the window fully transparent: log who (/beasttrainer debug)
  -- another addon has been re-attaching the window to an invisible frame of its own: log who,
  -- and put it back on the next frame (not right away: a hook that moves it again would loop)
  local reparenting = false
  hooksecurefunc(frame, "SetParent", function(self, parent)
    local host = windowParent()
    if parent == host then return end
    if H.Trace then
      H.Trace(("our window moved to %s"):format(parent and (parent.GetName and parent:GetName() or tostring(parent)) or "nothing"), true, true)
    end
    if active and not reparenting then
      reparenting = true
      C_Timer.After(0, function()
        reparenting = false
        if active and self:GetParent() ~= host then
          self:SetParent(host)
          placeOverHost()
          if H.Cover then H.Cover() end -- back above Blizzard's list
        end
      end)
    end
  end)

  local restoring = false
  hooksecurefunc(frame, "SetAlpha", function(_, alpha)
    if not alpha or alpha >= 1 then return end
    if H.Trace then H.Trace(("our window alpha set to %.2f"):format(alpha), true, true) end
    -- put it back on the next frame (not right away: a hook that re-fades it would loop)
    if active and not restoring then
      restoring = true
      C_Timer.After(0, function()
        restoring = false
        if active and frame:GetAlpha() < 1 then frame:SetAlpha(1) end
      end)
    end
  end)

  -- Watch: the window has turned up invisible (effective alpha 0) without SetAlpha being called on
  -- it. While open, check a few times a second; when it's invisible but Blizzard's frame isn't,
  -- log what is going on and make it visible again.
  local since, reported = 0, false
  frame:HookScript("OnUpdate", function(self, elapsed)
    since = since + elapsed
    W.watchRuns = (W.watchRuns or 0) + 1
    if since < 0.25 or not active or not self.GetEffectiveAlpha then return end
    since = 0
    -- not inside Blizzard's frame any more, so it doesn't hide with it: close if it went away
    -- without telling us
    if not H.IsOpen() then
      W.Deactivate()
      return
    end
    local host = windowParent()
    local parent = self:GetParent()
    if parent ~= host then
      if H.Trace then H.Trace(("our window was moved to %s: put back"):format(parent and (parent:GetName() or tostring(parent)) or "nothing"), false) end
      self:SetParent(host)
      placeOverHost()
      parent = host
    end
    local mine, parentAlpha = self:GetEffectiveAlpha(), H.Frame():GetEffectiveAlpha()
    if mine >= parentAlpha * 0.99 then return end
    local playing = 0
    for _, group in ipairs({ self:GetAnimationGroups() }) do
      if group:IsPlaying() then playing = playing + 1; group:Stop() end
    end
    if not reported and H.Trace then
      reported = true
      H.Trace(("our window invisible: own alpha %.2f, effective %.2f, parent %s at %.2f, animations playing %d, ignores parent alpha %s"):format(
        self:GetAlpha(), mine, parent and (parent:GetName() or "?") or "none", parentAlpha, playing,
        tostring(self.IsIgnoringParentAlpha and self:IsIgnoringParentAlpha())))
    end
    -- the frame type's own method, in case an instance method was replaced
    local mt = getmetatable(self)
    local methods = mt and type(mt.__index) == "table" and mt.__index
    local setAlpha = methods and methods.SetAlpha or self.SetAlpha
    setAlpha(self, 1)
    if self:GetEffectiveAlpha() < parentAlpha * 0.99 and H.Trace then
      H.Trace(("still invisible after the reset (effective %.2f)"):format(self:GetEffectiveAlpha()))
    end
  end)

  -- pet and training points
  frame.portrait = frame:CreateTexture(nil, "ARTWORK")
  frame.portrait:SetSize(48, 48)
  frame.portrait:SetPoint("TOPLEFT", 16, -14)
  if frame.portrait.SetMask then frame.portrait:SetMask("Interface\\CharacterFrame\\TempPortraitAlphaMask") end

  frame.petName = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  frame.petName:SetPoint("TOPLEFT", frame.portrait, "TOPRIGHT", 10, -1)
  frame.petInfo = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.petInfo:SetPoint("TOPLEFT", frame.petName, "BOTTOMLEFT", 0, -3)
  frame.mood = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.mood:SetPoint("TOPLEFT", frame.petInfo, "BOTTOMLEFT", 0, -3)
  frame.foods = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  -- below the portrait's text, also while the mood line is empty
  frame.foods:SetPoint("TOPLEFT", frame.portrait, "BOTTOMRIGHT", 10, -3)

  frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  frame.title:SetPoint("TOP", 0, -16)
  frame.title:SetText(ns.SpellName(5149) or "Beast Training")

  frame.xp = CreateFrame("StatusBar", nil, frame)
  frame.xp:SetSize(180, 12)
  -- ends above the mood line, which can reach under it
  frame.xp:SetPoint("TOP", frame.title, "BOTTOM", 0, -3)
  frame.xp:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  frame.xp:SetStatusBarColor(0.58, 0, 0.55)
  frame.xp.bg = frame.xp:CreateTexture(nil, "BACKGROUND")
  frame.xp.bg:SetAllPoints()
  frame.xp.bg:SetColorTexture(0, 0, 0, 0.6)
  frame.xp.text = frame.xp:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.xp.text:SetPoint("CENTER", 0, 1)

  frame.close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  frame.close:SetPoint("TOPRIGHT", -6, -6)
  frame.close:SetScript("OnClick", function() H.Close() end)

  frame.points = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  frame.points:SetPoint("TOPRIGHT", -44, -18)
  frame.pointsLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  frame.pointsLabel:SetPoint("RIGHT", frame.points, "LEFT", -6, 0)
  frame.pointsLabel:SetText("Training points:")
  frame.pointsDetail = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  frame.pointsDetail:SetPoint("TOPRIGHT", frame.points, "BOTTOMRIGHT", 0, -4)

  -- the training point forecast, on hover
  frame.pointsHover = CreateFrame("Frame", nil, frame)
  frame.pointsHover:SetPoint("TOPLEFT", frame.pointsLabel, "TOPLEFT", 0, 2)
  frame.pointsHover:SetPoint("BOTTOMRIGHT", frame.pointsDetail, "BOTTOMRIGHT", 0, -2)
  frame.pointsHover:EnableMouse(true)
  frame.pointsHover:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("Training points", 1, 0.82, 0)
    GameTooltip:AddLine("A pet's total is its level x (loyalty level - 1).", 0.75, 0.75, 0.75, true)
    local f = ns.Pets.Forecast()
    if f then
      GameTooltip:AddDoubleLine("Per level now", ("%d (loyalty %d)"):format(f.perLevel, f.loyalty), 1, 1, 1, 1, 1, 1)
      GameTooltip:AddDoubleLine(("At level %d"):format(f.maxLevel), ("%d at this loyalty"):format(f.atMaxLevel), 1, 1, 1, 1, 1, 1)
      GameTooltip:AddDoubleLine(" ", ("%d at loyalty %d"):format(f.atMaxLevelMaxLoyalty, ns.Pets.MaxLoyalty), 1, 1, 1, 0.25, 1, 0.25)
      if f.loyalty < ns.Pets.MaxLoyalty then
        GameTooltip:AddDoubleLine("At loyalty " .. ns.Pets.MaxLoyalty .. " now", f.nowAtMaxLoyalty, 1, 1, 1, 0.25, 1, 0.25)
        GameTooltip:AddLine("Loyalty grows while the pet is out, fighting and kept happy.", 0.75, 0.75, 0.75, true)
      end
    else
      GameTooltip:AddLine("This game version doesn't tell the pet's loyalty.", 0.55, 0.55, 0.55, true)
    end
    if ns.PointsKnown() and ns.availablePoints() < 0 then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("Below zero: the abilities it came with cost more than its loyalty gives yet. " ..
        "It catches up as loyalty grows; until then only free ranks train.", 1, 0.35, 0.35, true)
    end
    GameTooltip:Show()
  end)
  frame.pointsHover:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- active ability slots in use; hover for the list
  frame.slots = CreateFrame("Button", nil, frame)
  frame.slots:SetSize(200, 14)
  frame.slots:SetPoint("TOPRIGHT", frame.pointsDetail, "BOTTOMRIGHT", 0, -4)
  frame.slots.text = frame.slots:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.slots.text:SetPoint("RIGHT")
  frame.slots.text:SetJustifyH("RIGHT")
  frame.slots:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine(("Active abilities: %s"):format(ns.SlotsText(#slots, " of ")), 1, 0.82, 0)
    for _, name in ipairs(slots) do GameTooltip:AddLine(name, 1, 1, 1) end
    if ns.MaxActive then
      GameTooltip:AddLine(("A pet can know at most %d active abilities. Passive ones (Great Stamina, Natural " ..
        "Armor, resistances) don't count, and neither do higher ranks of an ability it already has."):format(ns.MaxActive),
        0.75, 0.75, 0.75, true)
    else
      GameTooltip:AddLine("No limit on active abilities on this server.", 0.75, 0.75, 0.75, true)
    end
    local summary, plan = ns.Pets.PlanSummary()
    GameTooltip:AddLine(" ")
    if #summary > 0 then
      local cost, complete = ns.Pets.PlanCost(plan)
      GameTooltip:AddDoubleLine("Plan", table.concat(summary, ", "), 1, 0.82, 0, 1, 1, 1)
      GameTooltip:AddDoubleLine(" ", (complete and "%d of %d TP" or "at least %d of %d TP"):format(cost, ns.Pets.PlanBudget(plan)), 1, 1, 1, 0.75, 0.75, 0.75)
    else
      GameTooltip:AddLine("No plan yet: open the Planner.", 0.75, 0.75, 0.75, true)
    end
    local untrainCost = ns.Pets.UntrainCost()
    GameTooltip:AddDoubleLine("Untrain at a Pet Trainer", ns.Pets.Money(untrainCost), 1, 0.82, 0, 1, 1, 1)
    GameTooltip:Show()
  end)
  frame.slots:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- search and filters
  searchBox = CreateFrame("EditBox", "BeastTrainerSearchBox", frame, "InputBoxTemplate")
  searchBox:SetSize(90, 20)
  searchBox:SetPoint("TOPLEFT", 24, -86)
  searchBox:SetAutoFocus(false)
  searchBox.hint = searchBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  searchBox.hint:SetPoint("LEFT", 2, 0)
  searchBox.hint:SetText("Search")
  local function updateHint(self) self.hint:SetShown(self:GetText() == "" and not self:HasFocus()) end
  searchBox:SetScript("OnTextChanged", function(self) updateHint(self); W.Refresh() end)
  searchBox:SetScript("OnEditFocusGained", updateHint)
  searchBox:SetScript("OnEditFocusLost", updateHint)
  searchBox:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  searchBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

  local cb1 = makeCheckbox("Known by pet", "showKnown", searchBox, 14)
  local cb2 = makeCheckbox("Not learned", "showUnlearned", cb1.label, 12)
  local cb3 = makeCheckbox("Other families", "showAllFamilies", cb2.label, 12)
  local cb4 = makeCheckbox("Above my level", "showUpcoming", cb3.label, 12)
  local cb5 = makeCheckbox("Tame here", "onlyHere", cb4.label, 12)
  frame.filters = { searchBox, cb1, cb2, cb3, cb4, cb5 } -- hidden while the planner is open
  frame.petsButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.petsButton:SetSize(80, 20)
  frame.petsButton:SetPoint("LEFT", cb5.label, "RIGHT", 14, 0)
  frame.petsButton:SetText("My pets")
  frame.petsButton:SetScript("OnClick", function()
    petsMode = not (petsMode and not plannerMode)
    plannerMode = false
    W.Refresh()
  end)

  -- left pane: the list
  local left = makePane()
  left:SetPoint("TOPLEFT", 16, -114)
  left:SetPoint("BOTTOMLEFT", 16, 44)
  frame.left = left

  listScroll, listContent = makeScroll("BeastTrainerListScroll", left)
  listScroll:SetPoint("TOPLEFT", 6, -26)
  listScroll:SetPoint("BOTTOMRIGHT", -28, 6)
  listScroll:HookScript("OnSizeChanged", function(_, w) listContent:SetWidth(w) end)

  local columns = CreateFrame("Frame", nil, left)
  columns:SetHeight(16)
  columns:SetPoint("BOTTOMLEFT", listScroll, "TOPLEFT", 0, 4)
  columns:SetPoint("BOTTOMRIGHT", listScroll, "TOPRIGHT", 0, 4)
  local colTP = columns:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  colTP:SetPoint("RIGHT", -4, 0)
  colTP:SetWidth(44)
  colTP:SetJustifyH("RIGHT")
  colTP:SetText("TP")
  local colLevel = columns:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  colLevel:SetPoint("RIGHT", colTP, "LEFT", -4, 0)
  colLevel:SetWidth(40)
  colLevel:SetJustifyH("RIGHT")
  colLevel:SetText("Level")
  local colName = columns:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  colName:SetPoint("LEFT", 51, 0)
  colName:SetText("Ability")

  -- right pane: details
  local right = makePane()
  right:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
  right:SetPoint("BOTTOMRIGHT", -16, 44)

  local header = CreateFrame("Frame", nil, right)
  header:SetPoint("TOPLEFT", 8, -8)
  header:SetPoint("TOPRIGHT", -8, -8)
  header:SetHeight(48)
  frame.detailHeader = header

  local iconButton = CreateFrame("Button", nil, header)
  iconButton:SetSize(44, 44)
  iconButton:SetPoint("TOPLEFT", 2, -2)
  header.icon = iconButton:CreateTexture(nil, "ARTWORK")
  header.icon:SetAllPoints()
  iconButton:SetScript("OnEnter", function(self)
    if not current then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if not (current.index and H.SetTooltip(GameTooltip, current.index)) then
      GameTooltip:AddLine(("%s (Rank %d)"):format(current.ability, current.rank))
    end
    GameTooltip:Show()
  end)
  iconButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- name and rank on one line, status below; both stop short of the buttons on the right
  -- (renderDetail sets how far) and cut long text instead of running under them
  header.name = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  header.name:SetJustifyH("LEFT")
  header.name:SetWordWrap(false)
  header.status = header:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  header.status:SetPoint("TOPLEFT", header.name, "BOTTOMLEFT", 0, -6)
  header.status:SetPoint("TOPRIGHT", header.name, "BOTTOMRIGHT", 0, -6)
  header.status:SetJustifyH("LEFT")
  header.status:SetWordWrap(false)
  header.iconButton = iconButton

  -- the buttons stack in a column on the right
  header.fieldGuide = CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
  header.fieldGuide:SetSize(HEADER_BUTTON_W, 20)
  header.fieldGuide:SetPoint("TOPRIGHT", 0, -2)
  header.fieldGuide:SetText("Field Guide")

  header.fieldGuide:SetScript("OnClick", function()
    if current then ns.openTeacherWindow(current.ability, current.rank) end
  end)

  local divider = right:CreateTexture(nil, "ARTWORK")
  divider:SetColorTexture(1, 0.82, 0, 0.25)
  divider:SetHeight(1)
  divider:SetPoint("TOPLEFT", 10, -62)
  divider:SetPoint("TOPRIGHT", -10, -62)
  frame.detailDivider = divider

  detailScroll, detailContent = makeScroll("BeastTrainerDetailScroll", right)
  detailScroll:SetPoint("TOPLEFT", 12, -70)
  detailScroll:SetPoint("BOTTOMRIGHT", -28, 8)
  detailScroll:HookScript("OnSizeChanged", function(_, w)
    detailContent:SetWidth(w)
    if active then renderDetail(current) end
  end)

  createPlanner()

  -- footer
  frame.closeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.closeButton:SetSize(90, 22)
  frame.closeButton:SetPoint("BOTTOMRIGHT", -30, 14)
  frame.closeButton:SetText(CLOSE or "Close")
  frame.closeButton:SetScript("OnClick", function() H.Close() end)

  -- stands in for Train when the rank needs confirming; opens the dialog, which holds Train
  frame.trainProxy = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.trainProxy:SetSize(100, 22)
  frame.trainProxy:SetPoint("RIGHT", frame.closeButton, "LEFT", -6, 0)
  frame.trainProxy:SetFrameLevel(frame:GetFrameLevel() + 5)
  frame.trainProxy:SetText((TRAIN or "Train") .. "...")
  frame.trainProxy:SetScript("OnClick", function() openConfirm(current) end)
  frame.trainProxy:Hide()

  -- Forever: stands in for Train when Blizzard's list has another rank selected; shows that list
  -- beside the window so the rank can be clicked there
  if H.ShowBlizzardList then
    frame.pick = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.pick:SetSize(100, 22)
    frame.pick:SetPoint("RIGHT", frame.closeButton, "LEFT", -6, 0)
    frame.pick:SetFrameLevel(frame:GetFrameLevel() + 5)
    frame.pick:SetText((TRAIN or "Train") .. "...")
    frame.pick:SetScript("OnClick", function() H.ShowBlizzardList(not H.BlizzardListShown()) end)
    frame.pick:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText(TRAIN or "Train")
      GameTooltip:AddLine("WoW Forever only lets Blizzard's own trainer list choose the rank to train. " ..
        "This shows that list beside this window: click the rank there, then Train here.", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    frame.pick:SetScript("OnLeave", function() GameTooltip:Hide() end)
    frame.pick:Hide()
  end

  frame.reason = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.reason:SetPoint("RIGHT", frame.closeButton, "LEFT", -116, 0)
  frame.reason:SetTextColor(YELLOW[1], YELLOW[2], YELLOW[3])

  frame.optionsButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.optionsButton:SetSize(80, 22)
  frame.optionsButton:SetPoint("BOTTOMLEFT", 20, 14)
  frame.optionsButton:SetText(OPTIONS or "Options")
  frame.optionsButton:SetScript("OnClick", function() ns.Options.Open() end)
  frame.optionsButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Enhanced Beast Trainer options")
    GameTooltip:AddLine("Same as left-clicking the minimap button.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  frame.optionsButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  frame.planButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.planButton:SetSize(80, 22)
  frame.planButton:SetPoint("LEFT", frame.optionsButton, "RIGHT", 6, 0)
  frame.planButton:SetText("Planner")
  frame.planButton:SetScript("OnClick", function()
    plannerMode = not plannerMode
    petsMode = false
    if plannerMode then
      planTarget, planSelected = ns.Pets.CurrentKey() or planTarget, nil
      selectedKey = nil -- nothing to train from the planner
    end
    W.Refresh()
  end)
  frame.planButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Planner")
    GameTooltip:AddLine("Plan the abilities and ranks a pet should end up with, within its training points at max loyalty, like a talent calculator. Click again to go back to training.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  frame.planButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  frame.footer = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.footer:SetPoint("LEFT", frame.planButton, "RIGHT", 10, 0)
  frame.footer:SetPoint("RIGHT", frame.reason, "LEFT", -10, 0)
  frame.footer:SetJustifyH("LEFT")
  frame.footer:SetWordWrap(false)

  -- resizing
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -8, 8)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function(self)
    local scale = frame:GetEffectiveScale()
    local x, y = GetCursorPosition()
    local s = settings()
    local startW, startH = s.width, s.height
    self:SetScript("OnUpdate", function()
      local cx, cy = GetCursorPosition()
      s.width = math.floor(math.min(UIParent:GetWidth() - 40, math.max(MIN_W, startW + (cx - x) / scale)))
      s.height = math.floor(math.min(UIParent:GetHeight() - 40, math.max(MIN_H, startH + (y - cy) / scale)))
      applySize()
    end)
  end)
  grip:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)

  -- the list gets half of the width
  frame:SetScript("OnSizeChanged", function(self, w)
    left:SetWidth(math.floor((w - 40) * 0.5))
  end)

  H.Hook({
    onHide = function() W.Deactivate() end,
    onMoved = function() if active then applyPosition() end end,
    onUpdate = applyButtonState,
    -- Forever: Blizzard's rows changed, so which of ours click through changes too
    onRowsChanged = function() if active then updateList() end end,
    -- Forever: Blizzard's list selected a rank. picked: the player clicked it there. Otherwise
    -- it is the click-through of a click on our row (whose own click comes next), or Blizzard
    -- selected by itself (opening, after training, a list update): a rank ours has ready that
    -- Train would no longer train is dropped, so the player picks again.
    onSelectIndex = function(index, picked)
      if not active then return end
      if not picked then
        W.Refresh()
        if current and current.status == "ready" and not H.Ready(current.index) then W.ClearSelection() end
        return
      end
      for _, e in ipairs(display) do
        if not e.header and e.index == index then
          selectedKey = keyOf(e.ability, e.rank)
          petsMode = false
          break
        end
      end
      W.Refresh()
    end,
  })
end

---------------------------------------------------------------------------
-- Public
---------------------------------------------------------------------------

function W.Refresh()
  if not active then return end
  if not H.IsOpen() then
    W.Deactivate()
    return
  end
  if H.Cover then H.Cover() end -- Blizzard's own list and detail stay hidden
  -- never invisible (see the SetAlpha trace in createFrame)
  if frame:GetAlpha() < 1 then
    if H.Trace then H.Trace(("our window was at alpha %.2f: reset to 1"):format(frame:GetAlpha())) end
    frame:SetAlpha(1)
  end
  local stats = buildDisplay()
  current = findSelected()
  selectedKey = current and keyOf(current.ability, current.rank) or nil
  if not current then
    if H.ClearSelected then H.ClearSelected() end
  elseif current.index then
    H.Select(current.index)
  end
  updateHeader()
  updateList()
  planner:SetShown(plannerMode)
  if plannerMode then updatePlanner() end
  for _, f in ipairs(frame.filters) do f:SetShown(not plannerMode) end
  frame.planButton:SetText(plannerMode and "Training" or "Planner")
  renderDetail(current)
  updateFooter(stats)
  applyButtonState()
end

function W.ClearSelection()
  selectedKey = nil
  W.Refresh()
end

-- After a Train click nothing is selected: the player picks the next rank (a post-hook, one frame
-- later: Blizzard's click runs untouched)
local trainHooked = {}
local function hookTrain()
  local b = H.TrainButton()
  if trainHooked[b] then return end
  trainHooked[b] = true
  b:HookScript("OnClick", function()
    if active then C_Timer.After(0, W.ClearSelection) end
  end)
end

function W.Activate()
  if not (ns.db and H.IsOpen()) then
    W.Deactivate()
    return
  end
  if not frame then createFrame() end
  if not active then
    active = true
    H.Activate(frame, frame.closeButton)
    hookTrain()
    applySize()
    applyPosition()
    placeOverHost()
    frame:Show()
    frame:Raise()
    frame.left:SetWidth(math.floor((frame:GetWidth() - 40) * 0.5))
    selectedKey = nil
    searchBox:SetText("")
    -- no pet to list abilities for: start on the remembered pets and their plans
    -- (Forever: otherwise always on the abilities, as before)
    if ns.PetBlocked() == "none" then petsMode = true elseif H.ShowBlizzardList then petsMode = false end
  end
  W.Refresh()
end

-- Without a trainer: the game refuses Beast Training with no pet out, so nothing would open it
function W.OpenWithoutTrainer()
  if H.ToggleBrowse then
    H.ToggleBrowse()
  else
    print("|cffffd100Enhanced Beast Trainer|r: open Beast Training from your spellbook (or an action bar).")
  end
end

function W.Deactivate()
  if not active then return end
  hideConfirm() -- gives the Train button back to the window first
  active = false
  frame:Hide()
  frame.trainProxy:Hide()
  local b = H.TrainButton()
  if b:GetParent() == frame then b:Show() end -- the confirm flow may have hidden it
  H.Deactivate(frame)
end

-- shared with the options panel
W.Settings = settings
-- the ranks listed right now, for /beasttrainer debug
function W.ListedRanks()
  local out = {}
  for _, e in ipairs(display) do
    if not e.header then out[#out + 1] = e end
  end
  return out
end

function W.ResetLayout()
  local s = settings()
  s.width, s.height, s.position = DEFAULTS.width, DEFAULTS.height, nil
  if active then
    applySize()
    H.ResetPosition()
  end
  print("|cffffd100Enhanced Beast Trainer|r: training window size and position reset.")
end

-- What this game client gives, for reports from new game versions
local function debugReport()
  local function say(text) print("|cffffd100Enhanced Beast Trainer|r " .. text) end
  local version, build, _, interface = GetBuildInfo()
  local total, spent = ns.TrainingPoints()
  say(("game %s (%s), interface %s, data: %s"):format(tostring(version), tostring(build), tostring(interface), ns.Flavor))
  say(("pet: %s, family: %s (%s), level %s, training points: %s"):format(tostring(UnitName("pet")),
    tostring(UnitCreatureFamily("pet")), ns.petFamily() and (ns.Families[ns.petFamily()] and "known" or "NOT in data") or "-",
    tostring(UnitLevel("pet")), total and ("%d total, %d spent"):format(total, spent) or "not available"))
  local known, ranks = 0, {}
  for ability, set in pairs(ns.charDB.known) do
    for r in pairs(set) do known = known + 1 end
  end
  for name, r in pairs(ns.petTrainedRanks()) do ranks[#ranks + 1] = name .. " " .. r end
  table.sort(ranks)
  say(("ranks you know: %d; your pet knows: %s"):format(known, #ranks > 0 and table.concat(ranks, ", ") or "nothing"))
  local actives = ns.petActiveAbilities()
  say(("active abilities: %s (%s)"):format(ns.SlotsText(#actives, " of "), #actives > 0 and table.concat(actives, ", ") or "none"))
  local loyaltyText = ns.Pets.LoyaltyText()
  local f = ns.Pets.Forecast()
  say(("loyalty text: %s -> level %s; points by formula: %s (game says %s)"):format(tostring(loyaltyText),
    tostring(ns.Pets.ParseLoyalty(loyaltyText)), f and tostring((UnitLevel("pet") or 0) * f.perLevel) or "-",
    total and tostring(total) or "-"))
  say(("pets remembered: %d; this pet's key: %s"):format(#ns.Pets.All(), (tostring(ns.Pets.CurrentKey()):gsub("|", "||"))))
  H.Debug(say)
  -- where the window is, for "it doesn't show" reports
  local host = H.Frame()
  local function where(f)
    if not f then return "not created" end
    local l, t = f:GetLeft(), f:GetTop()
    return ("shown %s, visible %s, alpha %.2f (own %.2f), level %d, strata %s, left/top %s/%s, size %dx%d"):format(
      tostring(f:IsShown()), tostring(f:IsVisible()), f.GetEffectiveAlpha and f:GetEffectiveAlpha() or f:GetAlpha(), f:GetAlpha(),
      f:GetFrameLevel(), tostring((f:GetFrameStrata())), l and math.floor(l) or "-", t and math.floor(t) or "-",
      f:GetWidth() or 0, f:GetHeight() or 0)
  end
  say(("window active: %s, use window: %s; screen %dx%d"):format(tostring(active), tostring(ns.Options.Get("useWindow")),
    UIParent:GetWidth() or 0, UIParent:GetHeight() or 0))
  say(("ranks listed: %d; Tame here: %s"):format(#W.ListedRanks(), tostring(settings().onlyHere)))
  say("Blizzard frame: " .. (host and where(host) or "none"))
  say("our window: " .. where(frame))
  if frame then
    local chain, f = {}, frame
    while f and #chain < 6 do
      chain[#chain + 1] = ("%s (own %.2f, effective %.2f%s)"):format(f:GetName() or tostring(f), f:GetAlpha(),
        f.GetEffectiveAlpha and f:GetEffectiveAlpha() or -1,
        f.IsIgnoringParentAlpha and f:IsIgnoringParentAlpha() and ", ignores parent" or "")
      f = f:GetParent()
    end
    say("parents: " .. table.concat(chain, " > "))
    local groups, playing = { frame:GetAnimationGroups() }, 0
    for _, g in ipairs(groups) do if g:IsPlaying() then playing = playing + 1 end end
    say(("animations on it: %d (%d playing); watcher ticks: %d; has OnUpdate: %s"):format(#groups, playing,
      W.watchRuns or 0, tostring(frame:GetScript("OnUpdate") ~= nil)))
  end
end

SLASH_BEASTTRAINER1 = "/beasttrainer"
SlashCmdList.BEASTTRAINER = function(msg)
  local cmd = strtrim(msg or ""):lower()
  if cmd == "" or cmd == "options" then
    ns.Options.Open()
  elseif cmd == "open" then
    W.OpenWithoutTrainer()
  elseif cmd == "toast" then
    ns.Toast.Test()
  elseif cmd == "reset" then
    W.ResetLayout()
  elseif cmd == "debug" then
    debugReport()
  elseif cmd == "forget" or cmd:match("^forget%s") then
    local name = strtrim(strtrim(msg):sub(7))
    if name == "" then
      local names = {}
      for _, p in ipairs(ns.Pets.All()) do names[#names + 1] = p.rec.name or "?" end
      print("|cffffd100Enhanced Beast Trainer|r: /beasttrainer forget <pet name>  - remembered: "
        .. (#names > 0 and table.concat(names, ", ") or "none"))
    else
      local n = ns.Pets.Forget(name)
      print(("|cffffd100Enhanced Beast Trainer|r: %s"):format(n > 0 and ("forgot %s."):format(name)
        or ("no remembered pet is called %s."):format(name)))
    end
  else
    print("|cffffd100Enhanced Beast Trainer|r: /beasttrainer  - open the options")
    print("|cffffd100Enhanced Beast Trainer|r: /beasttrainer open  - open the training window, also with no pet out")
    print("|cffffd100Enhanced Beast Trainer|r: /beasttrainer reset  - reset the training window size and position")
    print("|cffffd100Enhanced Beast Trainer|r: /beasttrainer toast  - show a sample \"learned\" toast")
    print("|cffffd100Enhanced Beast Trainer|r: /beasttrainer forget <pet name>  - forget a pet you released (\"My pets\")")
    print("|cffffd100Enhanced Beast Trainer|r: /beasttrainer debug  - show what this game version gives (for bug reports)")
  end
end
