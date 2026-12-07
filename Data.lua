local _, ns = ...

-- Pet level each rank needs, Classic Era. Beast abilities match Hunter's Field Guide's Era data
-- (Blizzard's client tables); trainer abilities are from the client's SpellLevels table.
-- icon: a file ID, or spell: a spell ID whose icon is used.
ns.Flavor = "era"

-- A pet can know at most this many active abilities (Blizzard: "maximum of 4 active
-- abilities"; Growl counts). Passive ones (passive = true) don't use a slot, and a higher rank of
-- an ability the pet already has doesn't either. Pet Trainers can untrain a pet to free them.
ns.MaxActiveAbilities = 4

ns.Abilities = {
  ["Bite"]             = { icon = 132278, levels = { 1, 8, 16, 24, 32, 40, 48, 56 } },
  ["Charge"]           = { icon = 132184, levels = { 1, 12, 24, 36, 48, 60 } },
  ["Claw"]             = { icon = 132140, levels = { 1, 8, 16, 24, 32, 40, 48, 56 } },
  ["Cower"]            = { icon = 132118, levels = { 5, 15, 25, 35, 45, 55 } },
  ["Dash"]             = { icon = 132120, levels = { 30, 40, 50 } },
  ["Dive"]             = { icon = 136126, levels = { 30, 40, 50 } },
  ["Furious Howl"]     = { icon = 132203, levels = { 10, 24, 40, 56 } },
  ["Lightning Breath"] = { icon = 136048, levels = { 1, 12, 24, 36, 48, 60 } },
  ["Prowl"]            = { icon = 132142, levels = { 30, 40, 50 } },
  ["Scorpid Poison"]   = { icon = 132274, levels = { 8, 24, 40, 56 } },
  ["Screech"]          = { icon = 132182, levels = { 8, 24, 48, 56 } },
  ["Shell Shield"]     = { icon = 132199, levels = { 20 } },
  ["Thunderstomp"]     = { icon = 132189, levels = { 30, 40, 50 } },

  -- Taught to the hunter by Pet Trainers; every family can learn them
  ["Growl"]             = { spell = 2649,  trainer = true, levels = { 1, 10, 20, 30, 40, 50, 60 } },
  ["Great Stamina"]     = { passive = true, spell = 4187,  trainer = true, levels = { 10, 12, 18, 24, 30, 36, 42, 48, 54, 60 } },
  ["Natural Armor"]     = { passive = true, spell = 24545, trainer = true, levels = { 10, 12, 18, 24, 30, 36, 42, 48, 54, 60 } },
  ["Arcane Resistance"] = { passive = true, spell = 24493, trainer = true, levels = { 20, 30, 40, 50, 60 } },
  ["Fire Resistance"]   = { passive = true, spell = 23992, trainer = true, levels = { 20, 30, 40, 50, 60 } },
  ["Frost Resistance"]  = { passive = true, spell = 24446, trainer = true, levels = { 20, 30, 40, 50, 60 } },
  ["Nature Resistance"] = { passive = true, spell = 24492, trainer = true, levels = { 20, 30, 40, 50, 60 } },
  ["Shadow Resistance"] = { passive = true, spell = 24488, trainer = true, levels = { 20, 30, 40, 50, 60 } },
}

ns.TrainerAbilities = {
  "Growl", "Great Stamina", "Natural Armor",
  "Arcane Resistance", "Fire Resistance", "Frost Resistance", "Nature Resistance", "Shadow Resistance",
}

-- Beast abilities per family (UnitCreatureFamily names)
ns.Families = {
  ["Bat"]          = { "Bite", "Dive", "Screech", "Cower" },
  ["Bear"]         = { "Bite", "Claw", "Cower" },
  ["Boar"]         = { "Bite", "Dash", "Charge", "Cower" },
  ["Carrion Bird"] = { "Bite", "Claw", "Dive", "Screech", "Cower" },
  ["Cat"]          = { "Bite", "Claw", "Dash", "Prowl", "Cower" },
  ["Crab"]         = { "Claw", "Cower" },
  ["Crocolisk"]    = { "Bite", "Cower" },
  ["Gorilla"]      = { "Bite", "Thunderstomp", "Cower" },
  ["Hyena"]        = { "Bite", "Dash", "Cower" },
  ["Owl"]          = { "Claw", "Dive", "Screech", "Cower" },
  ["Raptor"]       = { "Bite", "Claw", "Cower" },
  ["Scorpid"]      = { "Claw", "Scorpid Poison", "Cower" },
  ["Spider"]       = { "Bite", "Cower" },
  ["Tallstrider"]  = { "Bite", "Dash", "Cower" },
  ["Turtle"]       = { "Bite", "Shell Shield", "Cower" },
  ["Wind Serpent"] = { "Bite", "Dive", "Lightning Breath", "Cower" },
  ["Wolf"]         = { "Bite", "Dash", "Furious Howl", "Cower" },
}
ns.FamilyAlias = { ["Wind Serpents"] = "Wind Serpent" }
