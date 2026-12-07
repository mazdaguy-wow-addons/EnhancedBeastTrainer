local _, ns = ...

-- WoW Forever pet abilities: pet level, training point cost and spell ID of each rank.
-- From TrueshotLodge's Forever data (MIT, (c) 2026 chazlander, https://trueshotlodge.com) and
-- icons from Hunter's Field Guide; the two agree on every family and pet level. Forever is new,
-- so this is what was known after the beta (up to level 30 for most teachers); ranks found in
-- game are added to the saved data as they are seen.
-- Shadow Resistance rank 4 is at pet level 50 here (the source said 40; every other
-- resistance's rank 4 is 50).
ns.Flavor = "forever"

-- How many active abilities a pet can know. false = no limit: Forever now lets a pet train more
-- than the classic 4 (seen in game, 2026-11-08). Put a number back (4) if the limit returns;
-- passive ones (passive = true) and higher ranks of an ability it already has never count.
ns.MaxActiveAbilities = false

ns.Abilities = {
  ["Arcane Resistance"] = { passive = true, spell = 24493, trainer = true, levels = { 20, 30, 40, 50 },
    spells = { 24493, 24497, 24500, 24501 }, costs = { 5, 15, 45, 90 } },
  ["Bite"] = { icon = 132278, levels = { 1, 8, 16, 24, 32, 40, 48, 56 },
    spells = { 17253, 17255, 17256, 17257, 17258, 17259, 17260, 17261 }, costs = { 1, 4, 7, 10, 13, 17, 21, 25 } },
  ["Charge"] = { icon = 132184, levels = { 1, 12, 24, 36, 48, 60 },
    spells = { 7371, 26177, 26178, 26179, 26201, 27685 }, costs = { 5, 9, 13, 17, 21, 25 } },
  ["Claw"] = { icon = 132140, levels = { 1, 8, 16, 24, 32, 40, 48, 56 },
    spells = { 16827, 16828, 16829, 16830, 16831, 16832, 3010, 3009 }, costs = { 1, 4, 7, 10, 13, 17, 21, 25 } },
  ["Cower"] = { icon = 132118, levels = { 5, 15, 25, 35, 45, 55 },
    spells = { 1742, 1753, 1754, 1755, 1756, 16697 }, costs = { 8, 10, 12, 14, 16, 18 } },
  ["Dash"] = { icon = 132120, levels = { 30, 40, 50 },
    spells = { 23099, 23109, 23110 }, costs = { 15, 20, 25 } },
  ["Demoralizing Screech"] = { icon = 132200, levels = { 8, 24, 48, 56 },
    spells = { 24423, 24577, 24578, 24579 }, costs = { 10, 15, 20, 25 } },
  ["Dismember"] = { icon = 132187, levels = { 12, 24, 36, 48, 60 },
    spells = { 1264758, 1264927, 1264929, 1264930, 1264933 }, costs = { 1, 1, 1, 1, 1 } },
  ["Dive"] = { icon = 136126, levels = { 30, 40, 50 },
    spells = { 23145, 23147, 23148 }, costs = { 15, 20, 25 } },
  ["Dust Cloud"] = { icon = 136090, levels = { 12, 24, 36, 48, 60 },
    spells = { 1265899, 1265901, 1265902, 1265903, 1265904 }, costs = { 0, 0, 0, 0, 0 } },
  ["Fire Resistance"] = { passive = true, spell = 23992, trainer = true, levels = { 20, 30, 40, 50 },
    spells = { 23992, 24439, 24444, 24445 }, costs = { 5, 15, 45, 90 } },
  ["Frost Resistance"] = { passive = true, spell = 24446, trainer = true, levels = { 20, 30, 40, 50 },
    spells = { 24446, 24447, 24448, 24449 }, costs = { 5, 15, 45, 90 } },
  ["Furious Howl"] = { icon = 132203, levels = { 10, 24, 40, 56 },
    spells = { 24604, 24605, 24603, 24597 }, costs = { 10, 15, 20, 25 } },
  ["Great Stamina"] = { passive = true, spell = 4187, trainer = true, levels = { 1, 12, 18, 24, 30, 36, 42, 48, 54, 60 },
    spells = { 4187, 4188, 4189, 4190, 4191, 4192, 4193, 4194, 5041, 5042 }, costs = { 5, 10, 15, 25, 50, 75, 100, 125, 150, 185 } },
  ["Growl"] = { spell = 2649, trainer = true, levels = { 1, 10, 20, 30, 40, 50, 60 },
    spells = { 2649, 14916, 14917, 14918, 14919, 14920, 14921 }, costs = { 0, 0, 0, 0, 0, 0, 0 } },
  ["Lightning Breath"] = { icon = 136048, levels = { 1, 12, 24, 36, 48, 60 },
    spells = { 24844, 25008, 25009, 25010, 25011, 25012 }, costs = { 1, 5, 10, 15, 20, 25 } },
  ["Mine!"] = { icon = 136063, levels = { 10, 20, 30, 40, 50 },
    spells = { 1265054, 1265055, 1265056, 1265057, 1265058 }, costs = { 0, 0, 0, 0, 0 } },
  ["Natural Armor"] = { passive = true, spell = 24545, trainer = true, levels = { 1, 12, 18, 24, 30, 36, 42, 48, 54, 60 },
    spells = { 24545, 24549, 24550, 24551, 24552, 24553, 24554, 24555, 24629, 24630 }, costs = { 1, 5, 10, 15, 25, 50, 75, 100, 125, 150 } },
  ["Nature Resistance"] = { passive = true, spell = 24492, trainer = true, levels = { 20, 30, 40, 50 },
    spells = { 24492, 24502, 24503, 24504 }, costs = { 5, 15, 45, 90 } },
  ["Pinch"] = { icon = 132186, levels = { 12, 24, 36, 48, 60 },
    spells = { 1264735, 1264736, 1264739, 1264741, 1264742 }, costs = { 0, 0, 0, 0, 0 } },
  ["Prowl"] = { icon = 132142, levels = { 30, 40, 50 },
    spells = { 24450, 24452, 24453 }, costs = { 15, 20, 25 } },
  ["Savage Rend"] = { icon = 132193, levels = { 12, 24, 36, 48, 60 },
    spells = { 1265065, 1265066, 1265067, 1265068, 1265069 }, costs = { 0, 0, 0, 0, 0 } },
  ["Scorpid Poison"] = { icon = 132274, levels = { 8, 24, 40, 56 },
    spells = { 24640, 24583, 24586, 24587 }, costs = { 10, 15, 20, 25 } },
  ["Shadow Resistance"] = { passive = true, spell = 24488, trainer = true, levels = { 20, 30, 40, 50 },
    spells = { 24488, 24505, 24506, 24507 }, costs = { 5, 15, 45, 90 } },
  ["Shell Shield"] = { icon = 132199, levels = { 20 },
    spells = { 26064 }, costs = { 15 } },
  ["Sonic Blast"] = { icon = 252188, levels = { 12, 24, 36, 48, 60 },
    spells = { 1264478, 1264479, 1264480, 1264481, 1264482 }, costs = { 1, 1, 1, 1, 1 } },
  ["Swipe"] = { icon = 134296, levels = { 12, 24, 36, 48, 60 },
    spells = { 1264494, 1264497, 1264498, 1264501, 1264502 }, costs = { 0, 0, 0, 0, 0 } },
  ["Tendon Rip"] = { icon = 132190, levels = { 12, 24, 36, 48, 60 },
    spells = { 1265038, 1265039, 1265040, 1265041, 1265042 }, costs = { 0, 0, 0, 0, 0 } },
  ["Thunderstomp"] = { icon = 132189, levels = { 30, 40, 50, 60 },
    spells = { 26090, 26187, 26188, 1264455 }, costs = { 15, 20, 25, 0 } },
  ["Trickster's Dance"] = { icon = 458223, levels = { 20 },
    spells = { 1310612 }, costs = { 10 } },
  ["Web"] = { icon = 136113, levels = { 12, 24, 36, 48, 60 },
    spells = { 1265843, 1265878, 1265880, 1265881, 1265883 }, costs = { 0, 0, 0, 0, 0 } },
}

-- Taught to the hunter by Pet Trainers; every family can learn them
ns.TrainerAbilities = { "Arcane Resistance", "Fire Resistance", "Frost Resistance", "Great Stamina", "Growl", "Natural Armor", "Nature Resistance", "Shadow Resistance" }

-- Beast abilities per family (UnitCreatureFamily names). Every family has its own ability now.
ns.Families = {
  ["Bat"] = { "Bite", "Dive", "Sonic Blast", "Cower" },
  ["Bear"] = { "Bite", "Claw", "Dash", "Swipe", "Cower" },
  ["Bird of Prey"] = { "Claw", "Dive", "Mine!", "Cower" },
  ["Boar"] = { "Bite", "Charge", "Dash", "Cower" },
  ["Carrion Bird"] = { "Bite", "Claw", "Demoralizing Screech", "Dive", "Cower" },
  ["Cat"] = { "Bite", "Claw", "Dash", "Prowl", "Cower" },
  ["Crab"] = { "Claw", "Dash", "Pinch", "Cower" },
  ["Crocolisk"] = { "Bite", "Dash", "Dismember", "Cower" },
  ["Fox"] = { "Bite", "Dash", "Trickster's Dance", "Cower" },
  ["Gorilla"] = { "Bite", "Dash", "Thunderstomp", "Cower" },
  ["Hyena"] = { "Bite", "Dash", "Tendon Rip", "Cower" },
  ["Raptor"] = { "Bite", "Claw", "Dash", "Savage Rend", "Cower" },
  ["Scorpid"] = { "Claw", "Dash", "Scorpid Poison", "Cower" },
  ["Spider"] = { "Bite", "Dash", "Web", "Cower" },
  ["Tallstrider"] = { "Bite", "Dash", "Dust Cloud", "Cower" },
  ["Turtle"] = { "Bite", "Dash", "Shell Shield", "Cower" },
  ["Wind Serpent"] = { "Bite", "Dive", "Lightning Breath", "Cower" },
  ["Wolf"] = { "Bite", "Dash", "Furious Howl", "Cower" },
}
ns.FamilyAlias = { ["Owl"] = "Bird of Prey", ["Wind Serpents"] = "Wind Serpent" }
