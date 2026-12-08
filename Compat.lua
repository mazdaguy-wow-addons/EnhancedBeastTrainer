local _, ns = ...

ns.AddonTitle = "Enhanced Beast Trainer" -- the folder, saved variables and /beasttrainer keep the old name

-- Game functions that differ between Classic Era and WoW Forever's modern client. The rest of
-- the addon asks these instead of the game.

function ns.SpellName(id)
  if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
  return GetSpellInfo and (GetSpellInfo(id))
end

function ns.SpellIcon(id)
  if C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(id) end
  return GetSpellTexture and GetSpellTexture(id)
end

-- The hunter knows this spell (Forever lists pet ranks by spell ID)
function ns.IsPlayerSpell(id)
  if IsPlayerSpell then
    local ok, known = pcall(IsPlayerSpell, id)
    if ok and known then return true end
  end
  if C_SpellBook and C_SpellBook.IsSpellKnown then
    local ok, known = pcall(C_SpellBook.IsSpellKnown, id)
    if ok and known then return true end
  end
  return false
end

-- Calls fn(name, rankText) for every spell the pet has learned
function ns.ForEachPetSpell(fn)
  local book = C_SpellBook
  local bank = Enum and Enum.SpellBookSpellBank
  if book and book.HasPetSpells and bank and book.GetSpellBookItemInfo then
    -- the modern spellbook also lists spells not learned yet (FutureSpell)
    local types = Enum.SpellBookItemType
    for i = 1, book.HasPetSpells() or 0 do
      local ok, info = pcall(book.GetSpellBookItemInfo, i, bank.Pet)
      if ok and info and not (types and (info.itemType == types.FutureSpell or info.itemType == types.None)) then
        -- by spell ID where we know it: the rank is exact even without a "Rank N" subtext
        local r = info.spellID and ns.BySpell and ns.BySpell[info.spellID]
        if r then fn(r.ability, "Rank " .. r.rank) else fn(info.name, info.subName) end
      end
    end
    return
  end
  -- Classic Era has C_SpellBook.HasPetSpells but reads slots with the old global functions
  local count = HasPetSpells or (book and book.HasPetSpells)
  local name = GetSpellBookItemName or GetSpellName
  for i = 1, (count and name and count()) or 0 do
    local ok, n, sub = pcall(name, i, BOOKTYPE_PET or "pet")
    if ok and n then fn(n, sub) end
  end
end

-- Pet training points, loyalty and happiness: Classic Era has global functions, Forever has
-- them in C_PetInfo (what its trainer window reads). Values the game hides (secret) count as
-- unknown.
local function petInfo(name) return _G[name] or (C_PetInfo and C_PetInfo[name]) end
local function plain(...)
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if issecretvalue and issecretvalue(v) then return false end
  end
  return true
end

ns.HasTrainingPoints = petInfo("GetPetTrainingPoints") ~= nil

-- total, spent; nil when the game doesn't tell
function ns.TrainingPoints()
  local pointsFn = petInfo("GetPetTrainingPoints")
  if not pointsFn then return nil end
  local ok, total, spent = pcall(pointsFn)
  if not ok or not plain(total, spent) or type(total) ~= "number" then return nil end
  return total, type(spent) == "number" and spent or 0
end

-- The pet's spent training points, only when the game really says (nil otherwise, never a guess)
---@return integer|nil spent
---@return integer|nil total
function ns.SpentPoints()
  local pointsFn = petInfo("GetPetTrainingPoints")
  if not pointsFn then return nil end
  local ok, total, spent = pcall(pointsFn)
  if not ok or not plain(total, spent) or type(spent) ~= "number" or type(total) ~= "number" then return nil end
  return spent, total
end

function ns.PetLoyalty()
  local loyaltyFn = petInfo("GetPetLoyalty")
  if not loyaltyFn then return nil end
  local ok, text = pcall(loyaltyFn)
  if ok and plain(text) and type(text) == "string" and text ~= "" then return text end
end

function ns.PetHappiness()
  local happinessFn = petInfo("GetPetHappiness")
  if not happinessFn then return nil end
  local ok, happiness, damage = pcall(happinessFn)
  if ok and plain(happiness, damage) and type(happiness) == "number" then return happiness, damage end
end

-- The foods the pet that is out eats, in the game's language; empty when the game doesn't tell.
-- Forever gives a table, Classic Era the names one after another.
function ns.PetFoods()
  local out = {}
  local foodFn = petInfo("GetPetFoodTypes")
  if not foodFn or not UnitExists("pet") then return out end
  local got = { pcall(foodFn) }
  if not table.remove(got, 1) then return out end
  if not plain(got[1]) then return out end
  if type(got[1]) == "table" then got = got[1] end
  for _, food in ipairs(got) do
    if plain(food) and type(food) == "string" and food ~= "" then out[#out + 1] = food end
  end
  return out
end
