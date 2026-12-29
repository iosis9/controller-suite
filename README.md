# Controller Suite

> This project uses AI generated code.

Controller support for Garry's Mod through Lua and a C++ module

## Features

- SDL
- Remappable buttons with separate press/hold actions and presets
- Preliminary weapon wheel, controller friendly spawn menu, cursor control (right stick or touchpad) and D-pad navigation
- Physgun and toolgun controls
- Aim assist, modern or classic lock-on (off on servers unless `consuite_sv_aimassist` is 1 or 2)
- Standard rumble for all gamepads, haptic feedback for DualSense
- Health and suit sounds on the DualSense speaker
- Adaptive triggers for DualSense and Impulse Triggers for Xbox One/Series

See the [roadmap](docs/roadmap.md) for planned features.

## Requirements

- Windows, 64-bit Garry's Mod
- [Advanced Toolgun](https://steamcommunity.com/sharedfiles/filedetails/?id=2806571951) for the tool list
- Audio haptics: DualSense connected by USB, or emulated via DSX+
- Impulse triggers: Xbox One/Series controller

## Install

1. Close the game
2. Download the zip from [Releases](https://github.com/iosis9/controller-suite/releases)
3. Extract it into the `GarrysMod` folder

## Uninstall 

Delete `garrysmod/addons/consuite` and `garrysmod/lua/bin/gmcl_consuite_win64.dll`.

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
| L3 / R3 | Sprint / crouch (toggles). With classic aim assist, R3 is lock on | R3: crouch, with classic aim assist |
| D-pad up / down | Undo / noclip | Down: underbarrel |
| D-pad left / right | Spawn menu / context menu | Inspect / customize weapon |
| View / Create | Scoreboard | |
| Menu / Options | Pause menu | |
| Touchpad left / right | Suit zoom / controller settings | |

HL2 shotgun: pull both triggers for the alt shot.

## Settings

Context menu > Controller, or `consuite_settings` in the console, usable with controllers or mouse and keyboard.

There you can configure general settings, mapping, vibration and DualSense/Xbox features.

Standard vibration is a bit WIP, the addon's been made with DualSense haptics in mind.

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
