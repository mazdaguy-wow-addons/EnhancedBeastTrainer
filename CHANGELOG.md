# Enhanced Beast Trainer

## 3.8.3

- Fix: Trueshot Lodge data updated to Trueshot Lodge 1.60.1.55 (nothing in it changed), so the options no longer say it's out of date.

## 3.8.2

- Fix: Beast teachers updated from Trueshot Lodge 1.60.1.53.

## 3.8.1

- Fix: Planner wording for free ranks, and an empty band above the right pane's text.

## 3.8.0

- **Planner** (new button at the bottom of the window): plan the abilities and ranks a pet should end up with, like a talent calculator.
  - The points are what a pet has at max loyalty: its level x 5 (300 at level 60). Set the level to plan the final build or a stop on the way.
  - Plan for any of your pets (each keeps its own plan) or for any family, before you tame one.
  - Shows the points used and left over, so none go to waste; - and + per ability, Shift-click for none or the highest rank.
  - The ability you're planning shows its description once, then a table of its ranks: level, cost, what each rank gives (damage, armor, stamina, resistance...) and whether you or your pet already have it.
  - For a pet: what it still has to train, and what it knows beyond the plan (which only untraining takes back), with the untrain cost.
- Fix: untraining at a Pet Trainer wasn't noticed on Forever (it doesn't go through Blizzard's untrain confirmation), so a pet kept showing the abilities it had before. A pet with an empty spellbook and no training point spent now counts as untrained, and the untrain is counted for the next one's price.
- After an untrain, the "Ready to Train" reminder no longer pops up a toast for every rank the pet can relearn. It stays quiet while you retrain, and announces only ranks the pet newly qualifies for later.
- The list's star and the Train confirmation follow the plan's ranks: training above the planned rank warns that the extra points are wasted.

## 3.7.1

- WoW Forever only: Classic Era support is paused. 3.7.0 (on the `classic-era` branch) is the last version for Classic Era.

## 3.7.0

First public release, for WoW Forever (also runs on Classic Era).

- A larger two-pane Beast Training window: what your pet can train, what it is waiting on, and which ranks you still have to learn.
- Which beasts teach each rank, and where: Trueshot Lodge's data is built in; Hunter's Field Guide is used if installed.
- "My pets": each pet's abilities, your plan for it and its next untraining cost.
- Training point forecast, "ready to train" reminder and a toast when you learn a new rank.
- Settings under Options > AddOns, a minimap button and `/beasttrainer`.
