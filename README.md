# Controller Suite

Controller support for Garry's Mod: a Lua addon and a client binary module built on SDL3. Work in progress.

## Features

- Xbox, DualSense and other pads that SDL supports
- Movement, look, remappable buttons with separate press and hold actions, presets
- Weapon wheel, controller spawn menu, menu cursor (right stick or touchpad), D-pad navigation in menus
- Physgun and toolgun controls
- Rumble for weapons, explosions, pickups, hits on you, thumpers and heavy NPCs
- DualSense: adaptive triggers, and haptics made from the game's own sounds
- Xbox One / Series: impulse triggers using the same weapon profiles as the adaptive triggers: pull resistance buzz, per-shot kicks, auto fire ramp and stronger feedback as the clip empties (tested on an Xbox Series X over USB)

Aim assist, vehicles and weapon bases other than MW Base are not done yet. See [docs/roadmap.md](docs/roadmap.md).

## Requirements

- Windows, 64-bit Garry's Mod
- [Advanced Toolgun [Hotbar]](https://steamcommunity.com/sharedfiles/filedetails/?id=2806571951) for the tool list
- Audio haptics: a DualSense connected by USB, or software that emulates a wired one, such as DSX
- Impulse triggers: an Xbox One or Series controller, tested on an Xbox Series X over USB. Xbox 360 pads have no impulse triggers.

On multiplayer servers, the addon has to be installed on the server too.

## Install

1. Close the game.
2. Download the zip from [Releases](https://github.com/iosis9/controller-suite/releases).
3. Extract it into the `GarrysMod` folder, the one with `gmod_win64.exe`.

To uninstall, delete `garrysmod/addons/consuite` and `garrysmod/lua/bin/gmcl_consuite_win64.dll`.

## Build from source

Needs CMake, Ninja and MinGW-w64 g++ (x64).

```
git clone --recursive https://github.com/iosis9/controller-suite.git
cd controller-suite
cmake -S module -B module/build -G Ninja
cmake --build module/build
```

With the game closed:

```powershell
.\install.ps1
```

This links `addon/` into `garrysmod/addons` and copies the module to `garrysmod/lua/bin`. Pass `-GMod <folder>` if the game is not found, or `-Remove` to uninstall.

## Default controls

| Button (Xbox / PlayStation) | Press | Hold |
|---|---|---|
| Left stick / right stick | Move / look | |
| RT / R2 | Primary attack | |
| LT / L2 | Secondary attack | |
| LB / L1 | Previous weapon | Weapon wheel |
| RB / R1 | Next weapon | Tool list (toolgun) |
| A / Cross | Jump | |
| B / Circle | Reload | |
| X / Square | Use | |
| Y / Triangle | Flashlight | |
| L3 / R3 | Sprint / crouch (toggles) | |
| D-pad up / down | Undo / noclip | Down: underbarrel |
| D-pad left / right | Spawn menu / context menu | Inspect / customize weapon |
| View / Create | Scoreboard | |
| Menu / Options | Pause menu | |
| Touchpad left / right | Suit zoom / walk | |

HL2 shotgun: pull both triggers for the double shot.

## Settings

Context menu > Controller, or `consuite_settings` in the console. Works with the pad, or with mouse and keyboard. Console variables start with `consuite_`; `consuite_preset` lists the button presets.

`consuite_feedback`: 0 off, 1 rumble, 2 audio haptics. `consuite_physics`: strength of nearby impacts, breaking, scraping and bullets of others. `consuite_npcs`: strength of nearby NPCs, mines, chargers and thumpers. `consuite_footsteps`: strength of your own footsteps. `consuite_trigger_rumble`: Xbox impulse trigger strength, 0 turns it off. Xbox pads also have a test section in the settings menu.

Rumble is kept to your weapons, hits on you, explosions, pickups, the flashlight, chargers, vortigaunt healing, thumpers and heavy NPCs. Physics, footsteps and the other NPCs need audio haptics.

Made with DualSense audio haptics in mind, standard rumble is a bit WIP.

## Development

| Path | Content |
|---|---|
| `addon/` | Lua addon, global `ConSuite` |
| `module/src/` | Binary module, global `consuite` |
| `module/harness/` | Loads the module outside the game |
| `tests/` | In-game tests with a simulated pad |

`GMOD=<GarrysMod folder> tests/run.sh phase1.lua 1` starts the game, runs one test and restores the files it changed. The number is the player count: 1 for singleplayer, 2 or more for a listen server.

- [docs/findings.md](docs/findings.md): how the engine, the DualSense and the addon bases behave
- [docs/roadmap.md](docs/roadmap.md): status and plans

## Credits

- [SDL](https://github.com/libsdl-org/SDL) (zlib)
- [Nielk1](https://gist.github.com/Nielk1/6d54cc2c00d2201ccb8c2720ad7538db): DualSense trigger effect encoding
- [SAxense](https://github.com/egormanga/SAxense) and [ds5-bt-haptics](https://github.com/yyusvf/ds5-bt-haptics): Bluetooth haptics format

Controller models, both [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), changed: simplified, split by button and converted for Source.

- [Playstation 5 Dualsense](https://sketchfab.com/3d-models/playstation-5-dualsense-878c1f882808477ab81c2fe86d5a3936) by [AHarmlessPotato](https://sketchfab.com/AHarmlessPotato)
- [Xbox Inalambric Controller (Black)](https://sketchfab.com/3d-models/xbox-inalambric-controller-black-29cc9624894a4f2cae7d2a675044db45) by [DogexorRexUwU](https://sketchfab.com/oscar.lopez.riviello)

## License

[MIT](LICENSE), except the controller models.
