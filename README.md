# Enhanced Beast Trainer

A larger, clearer Beast Training window for Hunters on **WoW Forever**.

When you open Beast Training, Enhanced Beast Trainer shows it as one big two-pane window:

- **What your pet can train right now**, with the training point cost.
- **What it is waiting on**: ranks your pet is not high enough level for yet.
- **Ranks you still have to learn** yourself, and optionally ranks above your level.
- **Which beasts teach each rank** you haven't learned, and where to find them. The data comes from [Trueshot Lodge](https://trueshotlodge.com) and is built in, so you don't need to install anything else. Hunter's Field Guide is also supported if you have it.

You still train with Blizzard's own **Train** button, which is moved onto the new window, so training works exactly like the game's.

## More features

- **My pets**: remembers each pet's abilities (recorded while it's out, so you can still check them while it's in the stable), the abilities you plan for it, and what its next untraining will cost.
- **Training point forecast**: how many points your pet will have as it levels and gains loyalty.
- **Planner**: plan your pet's abilities and ranks like a talent calculator, within the points it has at max loyalty (300 at level 60), so none are wasted. Plan for any of your pets, or for a family you haven't tamed yet.
- **"Ready to train" reminder** when a new rank becomes trainable.
- **A toast** when you learn a new rank from a tamed beast, with a choice of sounds.
- **Ask before teaching a new ability**, showing its training point cost first (optional).
- **Filters**: known abilities, ranks above your level, ranks you can tame in this zone, other pet families.
- **Minimap button** and a settings panel under *Options → AddOns → Enhanced Beast Trainer*.

## Install

- **CurseForge app**: search for *Enhanced Beast Trainer* with WoW Forever selected.
- **By hand**: download the zip from [Releases](https://github.com/mazdaguy-wow-addons/EnhancedBeastTrainer/releases) and extract it into
  `World of Warcraft\_forever_\Interface\AddOns`, so that you get `AddOns\EnhancedBeastTrainer\EnhancedBeastTrainer.toc`.

Note: the green **Code → Download ZIP** button on GitHub gives the development files, not a ready-to-play add-on. Use a release.

## Commands

| Command | What it does |
|---|---|
| `/beasttrainer` | Open the settings |
| `/beasttrainer open` | Open the training window, even with no pet out |
| `/beasttrainer reset` | Reset the training window's size and position |
| `/beasttrainer toast` | Show a sample "learned" toast |
| `/beasttrainer forget <pet name>` | Forget a pet you released |
| `/beasttrainer debug` | Show what your game version provides (useful in bug reports) |

## Bugs and ideas

Open an [issue](https://github.com/mazdaguy-wow-addons/EnhancedBeastTrainer/issues). For bugs, include the output of `/beasttrainer debug` and any error text (from BugSack, for example).

## Classic Era

Classic Era support is paused. The last version that supports it (3.7.0) is kept on the
[`classic-era`](https://github.com/mazdaguy-wow-addons/EnhancedBeastTrainer/tree/classic-era) branch.

## Credits

- Beast teacher and Forever ability data: [Trueshot Lodge](https://trueshotlodge.com) by chazlander (MIT License, see [LICENSE-TrueshotLodge.txt](LICENSE-TrueshotLodge.txt)).
- Ability icons cross-checked with Hunter's Field Guide.
- Libraries: LibStub, CallbackHandler-1.0, LibDataBroker-1.1 and LibDBIcon-1.0, each under its own license.

## License

GNU General Public License v3.0 or later. See [LICENSE](LICENSE).
