local _, ns = ...
if select(2, UnitClass("player")) ~= "HUNTER" then return end

-- What Beast Trainer remembers about each of the hunter's pets (per character, in
-- BeastTrainerCharDB.pets), and what it works out from it:
--   * the pet's abilities, recorded while it is out (stabled pets can't be read), for "My pets"
--   * loyalty and the training point forecast: total points = pet level x (loyalty level - 1)
--   * untraining at a Pet Trainer: how often, and what the next one costs (10s, 50s, 1g, 2g,
--     ... up to 10g, rising each time for the same pet)
--   * the plan (the planner): which rank of each ability a pet should end up with
--   * the "ready to train" reminder
-- Pets are told apart by name and family (the game gives nothing steadier to Classic addons).

local P = {}
ns.Pets = P

P.MaxLoyalty = 6

-- Loyalty level names, for a client whose text has no number
local LOYALTY_NAMES = { ["rebellious"] = 1, ["unruly"] = 2, ["submissive"] = 3, ["dependable"] = 4,
  ["faithful"] = 5, ["best friend"] = 6 }

-- Untrain prices in copper, in order; the last one repeats
local UNTRAIN_COSTS = { 1000, 5000, 10000, 20000, 30000, 40000, 50000, 60000, 70000, 80000, 90000, 100000 }

local function pets() return ns.charDB.pets end

function P.MaxLevel()
  local max = GetMaxPlayerLevel and GetMaxPlayerLevel()
  return (type(max) == "number" and max > 0) and max or 60
end

function P.Key(name, family)
  if not name or name == "" or not family then return nil end
  return name .. "|" .. (ns.FamilyAlias[family] or family)
end

function P.CurrentKey()
  if not UnitExists("pet") then return nil end
  return P.Key(UnitName("pet"), ns.petFamily())
end

---------------------------------------------------------------------------
-- Loyalty and training points
---------------------------------------------------------------------------

function P.LoyaltyText()
  return ns.PetLoyalty()
end

---@return integer|nil level 1 to 6
function P.ParseLoyalty(text)
  if type(text) ~= "string" then return nil end
  local n = tonumber(text:match("%d+"))
  if n and n >= 1 and n <= P.MaxLoyalty then return n end
  local lower = text:lower()
  for name, level in pairs(LOYALTY_NAMES) do
    if lower:find(name, 1, true) then return level end
  end
end

-- nil when the client doesn't tell the loyalty
function P.Forecast()
  local loyalty = P.ParseLoyalty(P.LoyaltyText())
  if not loyalty then return nil end
  local level, maxLevel = UnitLevel("pet") or 0, P.MaxLevel()
  return {
    loyalty = loyalty,
    perLevel = loyalty - 1,
    perLevelMax = P.MaxLoyalty - 1,
    atMaxLevel = maxLevel * (loyalty - 1),
    atMaxLevelMaxLoyalty = maxLevel * (P.MaxLoyalty - 1),
    nowAtMaxLoyalty = level * (P.MaxLoyalty - 1),
    maxLevel = maxLevel,
  }
end

---------------------------------------------------------------------------
-- The pet records
---------------------------------------------------------------------------

local lastKey -- the last pet seen out, for when it is gone by the time a release is noticed

-- The current pet's record, created and refreshed from what is on screen
function P.Record()
  local key = P.CurrentKey()
  if not key then return nil end
  local rec = pets()[key]
  if not rec then
    rec = {}
    pets()[key] = rec
  end
  rec.name, rec.family, rec.level = UnitName("pet"), ns.petFamily(), UnitLevel("pet")
  rec.loyalty = P.LoyaltyText() or rec.loyalty
  rec.stabled = false
  -- the spellbook can be empty for a moment after summoning: keep what was there. But an empty
  -- spellbook with no training point spent is a pet that knows nothing: untrained. Forever's Pet
  -- Trainer untrains without Blizzard's ConfirmPetUnlearn, so that is how the untrain is noticed.
  local trained = ns.petTrainedRanks()
  local spent, total = ns.SpentPoints()
  -- (a total of 0 too may just be the points not filled in yet)
  if not next(trained) and not rec.untrainedAt and spent == 0 and (total or 0) > 0 then
    if rec.abilities and next(rec.abilities) then
      rec.untrains = (rec.untrains or 0) + 1
      rec.lastUntrainCost = rec.offeredUntrainCost or rec.lastUntrainCost
      rec.offeredUntrainCost = nil
      rec.notified = {}
    end
    rec.untrainedAt = time()
  end
  if next(trained) or rec.untrainedAt then
    rec.abilities = trained
    if next(trained) then rec.untrainedAt = nil end
  end
  rec.seen = time()
  lastKey = key
  return rec
end

function P.Current()
  local key = P.CurrentKey()
  return key and pets()[key]
end

-- Every remembered pet, the current one first, then by name
function P.All()
  local list, current = {}, P.CurrentKey()
  for key, rec in pairs(pets()) do
    list[#list + 1] = { key = key, rec = rec, current = key == current }
  end
  table.sort(list, function(a, b)
    if a.current ~= b.current then return a.current end
    return (a.rec.name or "") < (b.rec.name or "")
  end)
  return list
end

-- Forgets every pet not in `seen`, except the one that is out
local function forgetOthers(seen)
  local current = P.CurrentKey()
  for key in pairs(pets()) do
    if not seen[key] and key ~= current then pets()[key] = nil end
  end
end

-- Remembers one pet a stable list gave (stabled: in a stable slot, not one of the pets you can call)
local function takePet(seen, name, family, level, icon, loyalty, stabled)
  if type(name) ~= "string" or name == "" or type(family) ~= "string" or family == "" then return end
  local key = P.Key(name, family)
  if not key then return end
  local rec = pets()[key] or {}
  pets()[key] = rec
  rec.name, rec.family = name, ns.FamilyAlias[family] or family
  if type(level) == "number" and level > 0 then rec.level = level end -- a pet not through a stable yet says 0
  rec.icon = icon or rec.icon
  if type(loyalty) == "string" and loyalty ~= "" then rec.loyalty = loyalty end
  rec.stabled = stabled
  seen[key] = true
end

local stableOpen = false

local function atStableMaster()
  if stableOpen then return true end
  local f = (C_StableInfo and C_StableInfo.IsAtStableMaster) or IsAtStableMaster
  if type(f) ~= "function" then return false end
  local ok, at = pcall(f)
  return ok and at == true
end

-- Forever (C_StableInfo, as Hunter's Field Guide and Trueshot Lodge read it): the pets you can call (the
-- current one among them, out or dismissed) and the stabled ones. The client can answer away from a stable
-- master too, but the stabled list may then be empty, so a pet missing from the lists (released, ran away)
-- is only forgotten when they can be believed: at a stable master, or when both lists name pets. Lists with
-- no pet at all are only believed when the client also counts none.
local function scanStableInfo()
  local C = C_StableInfo
  local function list(fn)
    if type(C[fn]) ~= "function" then return nil end
    local ok, l = pcall(C[fn])
    return ok and type(l) == "table" and l or nil
  end
  local active, stabled = list("GetActivePetList"), list("GetStabledPetList")
  local seen = {}
  for _, p in ipairs(active or {}) do takePet(seen, p.name, p.familyName, p.level, p.icon, p.loyaltyName, false) end
  for _, p in ipairs(stabled or {}) do takePet(seen, p.name, p.familyName, p.level, p.icon, p.loyaltyName, true) end
  if not (active and stabled) then return end
  local trusted
  if next(seen) == nil then
    local ok, count = pcall(C.GetNumActivePets or error)
    trusted = atStableMaster() and ok and count == 0 and #stabled == 0
  else
    trusted = atStableMaster() or (#active > 0 and #stabled > 0)
  end
  if trusted then forgetOthers(seen) end
end

-- Names, levels, loyalty of every pet, from the stable. A pet no longer there (released) is forgotten.
local function scanStable()
  if InCombatLockdown and InCombatLockdown() then return end
  if C_StableInfo and C_StableInfo.GetActivePetList then
    scanStableInfo()
    ns.Window.Refresh()
    return
  end
  -- Classic Era: only at the stable master, and only when it listed the current pet too (the whole picture)
  if not GetStablePetInfo then return end
  local seen, sawCurrent = {}, false
  local function take(slot)
    local ok, icon, name, level, family, loyalty = pcall(GetStablePetInfo, slot)
    if not ok or not name then return end
    local key = P.Key(name, family)
    if not key then return end
    local rec = pets()[key] or {}
    pets()[key] = rec
    rec.name, rec.family, rec.level, rec.icon = name, ns.FamilyAlias[family] or family, level, icon
    rec.loyalty = loyalty or rec.loyalty
    rec.stabled = slot > 0
    seen[key] = true
    if slot == 0 then sawCurrent = true end
  end
  take(0)
  for slot = 1, NUM_PET_STABLE_SLOTS or 2 do take(slot) end
  if sawCurrent then forgetOthers(seen) end
  ns.Window.Refresh()
end

-- Forgets the remembered pets with this name (any case), whatever their family; returns how many
function P.Forget(name)
  local n, want = 0, (name or ""):lower()
  for key, rec in pairs(pets()) do
    if (rec.name or ""):lower() == want then
      pets()[key] = nil
      n = n + 1
    end
  end
  if n > 0 then ns.Window.Refresh() end
  return n
end

-- The pet that is out was released: forget it
local function onAbandon()
  local key = P.CurrentKey() or lastKey
  if key and pets()[key] then pets()[key] = nil end
  lastKey = nil
  ns.Window.Refresh()
end

---------------------------------------------------------------------------
-- Untraining
---------------------------------------------------------------------------

local function nextCost(cost)
  for i, c in ipairs(UNTRAIN_COSTS) do
    if c == cost then return UNTRAIN_COSTS[i + 1] or c end
  end
end

---@return integer copper
---@return string how "offered" (the trainer quoted it), "estimated" (from the untrains seen) or "first" (none seen)
function P.UntrainCost(rec)
  rec = rec or P.Current()
  if rec and rec.offeredUntrainCost then return rec.offeredUntrainCost, "offered" end
  if rec and rec.lastUntrainCost then
    local after = nextCost(rec.lastUntrainCost)
    if after then return after, "estimated" end
  end
  local count = rec and rec.untrains or 0
  if count > 0 then
    return UNTRAIN_COSTS[math.min(count + 1, #UNTRAIN_COSTS)], "estimated"
  end
  return UNTRAIN_COSTS[1], "first"
end

function P.Money(copper)
  if not copper then return "?" end
  if GetCoinTextureString then return GetCoinTextureString(copper) end
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
  return table.concat(parts, " ")
end

---------------------------------------------------------------------------
-- The plan (the planner): which rank of each ability a pet should end up with, like a talent
-- calculator. A pet's points are spent on the highest rank of each ability it knows, so a plan
-- costs the sum of its ranks' costs; at max loyalty a pet gets (6 - 1) = 5 points per level.
-- Plans are kept per pet (its record's key) and per family ("family:Cat", for a pet not tamed
-- yet), in BeastTrainerCharDB.plans.
---------------------------------------------------------------------------

P.PlanPointsPerLevel = P.MaxLoyalty - 1

local function plans()
  ns.charDB.plans = ns.charDB.plans or {}
  return ns.charDB.plans
end

function P.FamilyTarget(family) return "family:" .. family end

-- The family a plan target is for: the pet's, or the one named
function P.TargetFamily(target)
  if not target then return nil end
  local family = target:match("^family:(.+)$")
  if family then return family end
  local rec = pets()[target]
  return rec and rec.family or target:match("|(.+)$")
end

-- The pet's record for a pet target (nil for a family)
function P.TargetRecord(target)
  return target and not target:match("^family:") and pets()[target] or nil
end

-- What the planner opens on: the pet that is out, else the first remembered one, else a Cat
function P.DefaultTarget()
  local key = P.CurrentKey()
  if key then return key end
  local all = P.All()
  if all[1] then return all[1].key end
  return P.FamilyTarget("Cat")
end

-- Every ability a family can learn: its own and the Pet Trainer's, active ones first
---@return string[] active, string[] passive
function P.PlanAbilities(family)
  local active, passive, seen = {}, {}, {}
  local function add(ability)
    if seen[ability] or not ns.Abilities[ability] then return end
    seen[ability] = true
    table.insert(ns.isPassive(ability) and passive or active, ability)
  end
  for _, ability in ipairs(ns.Families[family] or {}) do add(ability) end
  for _, ability in ipairs(ns.TrainerAbilities or {}) do add(ability) end
  table.sort(active)
  table.sort(passive)
  return active, passive
end

-- Highest rank of an ability a pet of this level can have
function P.MaxRankAt(ability, level)
  return ns.highestRankAt(ability, level)
end

-- A target's plan, created on first use: a pet's starts from what it knows (up to the plan's level)
function P.PlanFor(target)
  if not target then return nil end
  local plan = plans()[target]
  if plan then return plan end
  plan = { level = P.MaxLevel(), ranks = {} }
  local rec = P.TargetRecord(target)
  -- before 3.8: a pet's plan was a set of active abilities ({ Bite = true }): take each at its top rank
  if rec and type(rec.plan) == "table" then
    for ability, wanted in pairs(rec.plan) do
      if wanted == true and ns.Abilities[ability] then plan.ranks[ability] = P.MaxRankAt(ability, plan.level) end
    end
    rec.plan = nil
  elseif rec and rec.abilities then
    for ability, rank in pairs(rec.abilities) do
      if ns.Abilities[ability] then plan.ranks[ability] = math.min(rank, P.MaxRankAt(ability, plan.level)) end
    end
  end
  plans()[target] = plan
  return plan
end

function P.PlanBudget(plan) return (plan and plan.level or P.MaxLevel()) * P.PlanPointsPerLevel end

-- Training points a plan spends
---@return integer points
---@return boolean complete false when a rank's cost isn't known
function P.PlanCost(plan)
  local total, complete = 0, true
  for ability, rank in pairs(plan and plan.ranks or {}) do
    if rank > 0 then
      local cost = ns.costOf(ability, rank)
      if cost then total = total + cost else complete = false end
    end
  end
  return total, complete
end

-- Sets an ability's planned rank (0: not in the plan), kept within what the plan's level allows
function P.SetPlanRank(plan, ability, rank)
  rank = math.max(0, math.min(rank, P.MaxRankAt(ability, plan.level)))
  plan.ranks[ability] = rank > 0 and rank or nil
  return rank
end

-- After the plan's level changed: ranks above it come down
function P.SetPlanLevel(plan, level)
  plan.level = math.max(1, math.min(level, P.MaxLevel()))
  for ability, rank in pairs(plan.ranks) do
    local max = P.MaxRankAt(ability, plan.level)
    if rank > max then plan.ranks[ability] = max > 0 and max or nil end
  end
end

-- The plan made from what a pet knows now
function P.PlanFromPet(plan, rec)
  wipe(plan.ranks)
  for ability, rank in pairs(rec and rec.abilities or {}) do
    if ns.Abilities[ability] then P.SetPlanRank(plan, ability, rank) end
  end
end

-- Every rank of an ability has the same description but for its numbers ("Increases your pet's
-- Stamina by 3." ... "by 33."). From all ranks' texts: the text once with the numbers that change
-- as X, a name for them (Damage, Armor, ...), and each rank's values ("4-6", "240").
---@param texts string[] one description per rank, all present
---@return string|nil general, string column, string[] amounts (nil when the texts don't line up)
local function numbersIn(text)
  local out = {}
  local pos = 1
  while true do
    local s, e = text:find("%d+", pos)
    if not s then break end
    -- thousands ("1,240") and decimals ("2.5"), but not a sentence's comma or full stop
    while text:find("^,%d%d%d", e + 1) do e = e + 4 end
    local decimals = text:match("^%.%d+", e + 1)
    if decimals then e = e + #decimals end
    out[#out + 1] = { s = s, e = e, v = text:sub(s, e) }
    pos = e + 1
  end
  return out
end

local UNITS = { { "damage", "Damage" }, { "armor", "Armor" }, { "stamina", "Stamina" }, { "health", "Health" },
  { "resist", "Resistance" }, { "threat", "Threat" }, { "speed", "Speed" }, { "attack power", "Attack power" } }

function P.RankEffects(texts)
  local first = texts[1]
  if not first or #texts < 2 then return nil end
  local base = numbersIn(first)
  local all = {}
  for r, text in ipairs(texts) do
    all[r] = numbersIn(text)
    if #all[r] ~= #base then return nil end -- not the same sentence
  end
  local varies = {}
  for i = 1, #base do
    for r = 2, #texts do
      if all[r][i].v ~= base[i].v then varies[i] = true break end
    end
  end
  if not next(varies) then return nil end

  -- groups of changing numbers: a "N to M" pair is one range
  local groups, i = {}, 1
  while i <= #base do
    if varies[i] then
      local g = { i }
      if varies[i + 1] and first:sub(base[i].e + 1, base[i + 1].s - 1) == " to " then g[2] = i + 1 end
      groups[#groups + 1] = g
      i = i + #g
    else
      i = i + 1
    end
  end

  -- the general text: each group as X (rebuilt from the end so positions stay right)
  local general = first
  for gi = #groups, 1, -1 do
    local g = groups[gi]
    local stop = base[g[#g]].e
    if general:sub(stop + 1, stop + 1) == "%" then stop = stop + 1 end -- the % goes with the amount
    general = general:sub(1, base[g[1]].s - 1) .. "X" .. general:sub(stop + 1)
  end

  -- each rank's values, a "%" kept with its number
  local amounts = {}
  for r, text in ipairs(texts) do
    local parts = {}
    for _, g in ipairs(groups) do
      local a, b = all[r][g[1]], all[r][g[#g]]
      local percent = text:sub(b.e + 1, b.e + 1) == "%" and "%" or ""
      parts[#parts + 1] = (#g == 2 and (a.v .. "-" .. b.v) or a.v) .. percent
    end
    amounts[r] = table.concat(parts, " / ")
  end

  -- what the numbers are: the word right after the first group
  local column = "Effect"
  if #groups == 1 then
    local after = first:sub(base[groups[1][#groups[1]]].e + 1, base[groups[1][#groups[1]]].e + 30):lower()
    local before = first:sub(math.max(1, base[groups[1][1]].s - 30), base[groups[1][1]].s - 1):lower()
    for _, u in ipairs(UNITS) do
      if after:find(u[1], 1, true) or before:find(u[1], 1, true) then column = u[2] break end
    end
  end
  return general, column, amounts
end

-- The current pet's planned rank of an ability (nil: no plan made for it, 0: not in it)
function P.PlannedRank(ability, rec)
  local key = rec and P.Key(rec.name, rec.family) or P.CurrentKey()
  local plan = key and plans()[key]
  if not plan or not next(plan.ranks) then return nil end
  return plan.ranks[ability] or 0
end

function P.InPlan(ability, rec)
  return (P.PlannedRank(ability, rec) or 0) > 0
end

-- The abilities in the current pet's plan, as "Bite 8"
function P.PlanSummary(rec)
  local key = rec and P.Key(rec.name, rec.family) or P.CurrentKey()
  local plan = key and plans()[key]
  local list = {}
  for ability, rank in pairs(plan and plan.ranks or {}) do list[#list + 1] = ("%s %d"):format(ability, rank) end
  table.sort(list)
  return list, plan
end

-- What a pet still has to train, and what it knows beyond the plan (which only untraining removes)
---@return table train { { ability, rank, from }, ... } planned ranks above the pet's
---@return table extra { { ability, rank, planned }, ... } abilities or ranks the plan doesn't have
function P.PlanDiff(plan, rec)
  local train, extra, have = {}, {}, rec and rec.abilities or {}
  for ability, rank in pairs(plan.ranks) do
    if (have[ability] or 0) < rank then train[#train + 1] = { ability = ability, rank = rank, from = have[ability] or 0 } end
  end
  for ability, rank in pairs(have) do
    local planned = plan.ranks[ability] or 0
    if rank > planned then extra[#extra + 1] = { ability = ability, rank = rank, planned = planned } end
  end
  table.sort(train, function(a, b) return a.ability < b.ability end)
  table.sort(extra, function(a, b) return a.ability < b.ability end)
  return train, extra
end

-- Highest rank the pet could have now: at or below its level, and known by the hunter
local function bestRankNow(ability)
  local info = ns.Abilities[ability]
  local level, known = UnitLevel("pet") or 0, ns.charDB.known[ability] or {}
  local best = 0
  for rank, lvl in ipairs(info and info.levels or {}) do
    if lvl <= level and known[rank] then best = rank end
  end
  return best
end

-- Training points for a set of abilities at the best rank each could have now
---@return integer points
---@return boolean complete false when a cost isn't known yet
function P.CostOf(abilities)
  local total, complete = 0, true
  for _, ability in ipairs(abilities) do
    local rank = bestRankNow(ability)
    if rank > 0 then
      local cost = ns.costOf(ability, rank)
      if cost then total = total + cost else complete = false end
    end
  end
  return total, complete
end

-- The passive abilities the pet has
function P.Passives(trained)
  local list = {}
  for ability in pairs(trained or ns.petTrainedRanks()) do
    if ns.isPassive(ability) then list[#list + 1] = ability end
  end
  table.sort(list)
  return list
end

---------------------------------------------------------------------------
-- "Ready to train" reminder
---------------------------------------------------------------------------

-- Ranks the current pet could train right now, from what is known without Beast Training
-- open: the hunter's ranks, the pet's level, points and free active slots.
function P.TrainableNow()
  local family = ns.petFamily()
  local own = family and ns.Families[family]
  if not own then return {} end
  local trained = ns.petTrainedRanks()
  local full = ns.SlotsFull(#ns.petActiveAbilities(trained))
  local points = ns.availablePoints()
  local out = {}
  local scope = {}
  for _, a in ipairs(own) do scope[#scope + 1] = a end
  for _, a in ipairs(ns.TrainerAbilities) do scope[#scope + 1] = a end
  for _, a in ipairs(scope) do
    local have = trained[a] or 0
    local rank = bestRankNow(a)
    local newActive = have == 0 and not ns.isPassive(a)
    if rank > have and not (newActive and full) then
      local cost = ns.costOf(a, rank)
      local prev = have > 0 and ns.costOf(a, have) or 0
      local net = cost and prev and math.max(0, cost - prev) or nil
      local affordable = ns.Affordable(net, points)
      if affordable then out[#out + 1] = { ability = a, rank = rank, cost = net } end
    end
  end
  table.sort(out, function(x, y) return x.ability < y.ability end)
  return out
end

-- announce: say so for ranks not seen ready before; otherwise only remember them (on login and
-- summon, so what was already ready isn't announced again)
function P.CheckReady(announce)
  local rec = P.Record()
  if not rec then return end
  rec.notified = rec.notified or {}
  -- also quiet while the pet is untrained: every rank it knew is "ready" again, and announcing them
  -- all would flood the screen. They are marked as announced, so retraining stays quiet too.
  local quiet = not announce or not ns.Options.Get("readyReminder") or (ns.Host and ns.Host.IsOpen and ns.Host.IsOpen())
    or rec.untrainedAt ~= nil
  for _, r in ipairs(P.TrainableNow()) do
    local key = r.ability .. ":" .. r.rank
    if not rec.notified[key] then
      rec.notified[key] = true
      if not quiet then
        print(("|cffffd100Enhanced Beast Trainer|r: %s can now learn |cff40ff40%s (Rank %d)|r%s. Open Beast Training to teach it.")
          :format(rec.name or "Your pet", r.ability, r.rank, r.cost == nil and " (cost not known yet)" or ""))
        ns.Toast.Show(r.ability, r.rank, false, "Ready to Train")
      end
    end
  end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local pendingCost -- what the trainer just asked for an untrain

local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "UNIT_PET", "UNIT_LEVEL", "UNIT_PET_TRAINING_POINTS",
    "PET_STABLE_SHOW", "PET_STABLE_UPDATE", "PET_STABLE_CLOSED", "CONFIRM_PET_UNLEARN", "ZONE_CHANGED_NEW_AREA",
    "ZONE_CHANGED" }) do
  pcall(events.RegisterEvent, events, e)
end
-- Forever's stable lists answer anywhere: read them when pets change too (a moment later, once they are filled)
local function scanSoon(delay)
  if C_StableInfo and C_StableInfo.GetActivePetList then
    C_Timer.After(delay, function() if ns.charDB then scanStable() end end)
  end
end
events:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" or not ns.charDB then return end -- Core sets up the saved data
  if event == "PLAYER_LOGIN" or (event == "UNIT_PET" and arg1 == "player") then
    -- the pet's spellbook and loyalty arrive a moment later
    C_Timer.After(1, function() P.CheckReady(false) end)
    scanSoon(event == "PLAYER_LOGIN" and 3 or 1.5)
  elseif (event == "UNIT_LEVEL" or event == "UNIT_PET_TRAINING_POINTS") and (arg1 == "pet" or arg1 == nil) then
    C_Timer.After(0.5, function() P.CheckReady(true) end)
  elseif event == "PET_STABLE_SHOW" or event == "PET_STABLE_UPDATE" then
    if event == "PET_STABLE_SHOW" then stableOpen = true end
    scanStable()
    scanSoon(0.5) -- the lists can still be filling in when the stable opens
  elseif event == "PET_STABLE_CLOSED" then
    stableOpen = false
  elseif event == "CONFIRM_PET_UNLEARN" then
    pendingCost = tonumber(arg1)
    local rec = P.Record()
    if rec and pendingCost then rec.offeredUntrainCost = pendingCost end
  elseif event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED" then
    ns.Window.Refresh() -- the "tame here" marks
  end
end)

-- The player accepted the untrain (Blizzard's dialog calls this)
if ConfirmPetUnlearn then
  hooksecurefunc("ConfirmPetUnlearn", function()
    local rec = P.Record()
    if not rec then return end
    rec.untrains = (rec.untrains or 0) + 1
    rec.lastUntrainCost = pendingCost or rec.offeredUntrainCost
    rec.offeredUntrainCost = nil -- the next one costs more; UntrainCost works it out
    rec.untrainedAt = time()
    rec.notified = {}
    pendingCost = nil
    C_Timer.After(1, function() P.Record(); ns.Window.Refresh() end)
  end)
end

-- The player released the pet: from the pet frame's "Abandon Pet" dialog, or any call of PetAbandon
if PetAbandon then
  hooksecurefunc("PetAbandon", function() if ns.charDB then onAbandon() end end)
end
if StaticPopupDialogs and StaticPopupDialogs.ABANDON_PET and StaticPopupDialogs.ABANDON_PET.OnAccept then
  hooksecurefunc(StaticPopupDialogs.ABANDON_PET, "OnAccept", function() if ns.charDB then onAbandon() end end)
end

-- the pet's abilities change: keep its record current
local book = CreateFrame("Frame")
pcall(book.RegisterEvent, book, "SPELLS_CHANGED")
pcall(book.RegisterEvent, book, "PET_BAR_UPDATE")
book:SetScript("OnEvent", function()
  if ns.charDB and ns.charDB.pets and UnitExists("pet") then P.Record() end
end)
