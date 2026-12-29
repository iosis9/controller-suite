# Roadmap

Background and measurements: [findings.md](findings.md).

## Status

| Part | State |
|---|---|
| Input, movement, look, button presets | Done |
| Weapon wheel, menu cursor, D-pad navigation | Done |
| Physgun and toolgun controls | Done |
| Controller spawn menu | Props, entities, weapons, NPCs, vehicles |
| Settings menu | General, buttons and presets, DualSense and Xbox. 3D model of the pad with the selected button highlighted |
| Rumble | HL2 and MW Base weapons with reloads, explosions, energy balls, gravity gun, pickups, flashlight, hits on the player, chargers, vortigaunt healing, thumpers, heavy NPCs |
| Xbox impulse triggers | Done, tested on an Xbox Series X over USB: same profiles as adaptive triggers: pull buzz, per-shot kicks, auto rise, hold; low-ammo boost |
| DualSense audio haptics over USB | Same events as rumble, plus physics, footsteps, other NPCs and machines, underwater |
| DualSense adaptive triggers | HL2 and MW Base weapons |
| DualSense haptics over Bluetooth | Streaming works in a test, not used by the addon |
| Aim assist | Not started |
| Weapon bases | MW Base: haptics, triggers, customize menu. Others not started |
| Vehicles | Not started |

Not tested yet: dedicated servers, Xbox 360 pads, a DualSense on a cable without DSX.

## Decisions

| Topic | Choice | Reason |
|---|---|---|
| Input backend | SDL3, static | Covers XInput pads and DualSense/DS4 in one API |
| Target | win64 first, win32 before release | |
| Module role | Device I/O, haptic mixer, key and mouse injection | Mapping, menus and gameplay stay in Lua, where they reload without a restart |
| Without the module | The addon stays idle | The engine's own joystick support still works |

## Next

### Menus

- Spawn menu: recent, favorites, tools, per-item options (NPC weapon, prop skin, give or drop), browsing by game and addon. Search needs the on-screen keyboard.
- Pause menu through `OnPauseMenuShow`, shown only when opened from the pad. The main menu runs in the menu state, where addon Lua does not run.
- On-screen keyboard.
- Button glyphs for Xbox and PlayStation.

### Feedback

- Live haptics for weapon bases (`cl_weaponsounds.lua`). MW Base is done. For another base, add an entry to `BASES`: its fire sound, its round count, its trigger state and clicks, and which entity plays its reload sounds.
- Inspect, customize and underbarrel actions (`sh_weaponactions.lua`) are written for every base. Customize and inspect are tested with MW Base, underbarrel and the other bases are not. CW 2.0 picks attachments with the number keys, which the pad does not have yet.
- Adaptive trigger profiles for the other weapon bases and the physgun. MW Base is done (`mwbEffect` in `cl_triggers.lua`).
- Nearby physics (`sh_physics.lua`): impacts, breaking, scraping, rolling, splashes, bullet impacts of others.
- NPCs and map entities (`sh_npcsounds.lua`): engines, steps, guns, hits on the player, mines, chargers, thumpers, grenade ticks, footsteps of hostile NPCs. Most tested in game.
- Own footsteps, pickups and the underwater loop, with a 40% lower low-pass under water (`sh_playersounds.lua`). Underwater loop tested in game.
- More events: gravity gun drop, landing, damage.
- Lightbar, touchpad gestures, optional gyro aim.

### Aim assist

Runs clientside, limited by replicated server convars. Off by default on servers.

| Part | Behaviour |
|---|---|
| Slowdown | Lowers look speed while the reticle is near a target |
| Rotation | Adds part of the target's angular movement, only with stick input |
| ADS snap | Short pull when aiming starts, separate toggle |

- Server controls: master toggle, maximum strength per part, range, cone, target classes, team filter.
- Targets need line of sight and must not be noclipping, invisible or friendly.
- Active only while the pad is the current input device, and off while ARC9's or TacRP's own assist is on.
- The client enforces the limits, so a modified client can ignore them.

### Weapon bases

An adapter defines: match function, aim fraction, action map, trigger profile, shot and reload events.

Order: M9K, ARC9 (including a `sinput` shim), TacRP, ArcCW, MWB, Sandstorm, CW 2.0.

MW Base:

- Preset applied automatically while one of its guns is held, including `+attack3`.
- Tactical sprint only on a double tap of the run button, for guns that have it. First check whether MW Base allows that.

### Vehicles

Analog axes go to the server as unreliable net messages: 8 bit values, on change, at most about 30 per second. The server checks the driver and clamps values. Axes return to zero when messages stop.

1. Stock: usercmd only.
2. simfphys: `PressedKeys["joystick_*"]`.
3. Glide: `SetInputFloat`, with its mouse modes off while the pad is in use.
4. LVS: wheeldrive, then helicopter, fighterplane, starfighter, repulsorlift, powerboat, fakehover.

Feedback: brake resistance, engine vibration, gear shifts, wheel slip.

### Release

- win32 build, prebuilt modules, module version check.
- Workshop upload of the Lua part, with Advanced Toolgun [Hotbar] as a required item. Workshop addons cannot contain the module.

## Risks

| Risk | Mitigation |
|---|---|
| Mouse button injection needs window focus | Usercmd bits for weapons; `SendInput` only for addons that read button codes |
| Steam Input hides the DualSense | Detected, with a message in the settings. Steam's copy is ignored while the real pad is there |
| Addon updates break adapters | Each adapter checks that its functions exist and turns itself off if not |
| Servers without the addon | Not supported; client Lua does not run there |
