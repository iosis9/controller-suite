# Findings

Status tags: **[src]** read in source or official docs, **[local]** read in the game's own files, **[infer]** expected but needs an in-game test. Sections 8 and later were measured in the game or on a DualSense unless they say otherwise.

## 1. GMod's built-in joystick support

- `inputsystem.dll` (win32 and win64) loads `XInput1_4.dll` and the legacy `joyGetPosEx` API. No SDL. [local]
- `MAX_JOYSTICKS = 1`; joystick button codes are 114-161 (`JOYSTICK_FIRST`..`JOYSTICK_LAST`). [src]
- Lua can read raw axes with `input.GetAnalogValue( ANALOG_JOY_* )`, range -32768..32767. [src]
- Both triggers share the Z axis: `360controller.cfg` binds `Z AXIS POS` to LT and `Z AXIS NEG` to RT. [local]
- `joystick 0` is needed while our module runs, or the pad is read twice.
- `joystick 0` and `-nojoy` do not stop the button events. `joyGetPosEx` button 8 becomes code 121, which the engine treats as Start: R2 of a DualSense opens the pause menu, without `OnPauseMenuShow`. `IInputSystem::EnableJoystickInput( 0, false )` (slot 20) stops them. The XInput path does not check that flag. [local]

It has no DualSense features, separate triggers, touchpad or gyro. It is usable as a no-module fallback for movement and look.

## 2. Backend: SDL3

SDL3 on Windows already reads XInput pads and reads DualSense/DualShock 4 over HID (USB and Bluetooth). A separate XInput backend would duplicate it and could report one pad twice.

| Need | SDL3 |
|---|---|
| Sticks, separate triggers, buttons, hotplug | `SDL_Gamepad` |
| Touchpad (2 fingers, x/y/pressure) | `SDL_GetGamepadTouchpadFinger` |
| Gyro, accelerometer | `SDL_SetGamepadSensorEnabled`, `SDL_GetGamepadSensorData` |
| Rumble | `SDL_RumbleGamepad` |
| Xbox impulse triggers | `SDL_RumbleGamepadTriggers` |
| Lightbar | `SDL_SetGamepadLED` |
| DualSense adaptive triggers | `SDL_SendGamepadEffect` with a raw 47-byte effects struct |
| DualSense audio haptics | not covered, see section 4 |

Notes:

- `SDL_HINT_JOYSTICK_ENHANCED_REPORTS` controls whether SDL switches a Bluetooth DualSense to full reports. The switch lasts until the pad disconnects. [src]
- With Steam Input enabled, SDL sees Steam's virtual Xbox pad, so DualSense features are lost. The module must detect this (`SDL_GetGamepadSteamHandle`) and the addon must tell the user to disable Steam Input for GMod.
- Trigger rumble is reported by the `SDL_PROP_GAMEPAD_CAP_TRIGGER_RUMBLE_BOOLEAN` property, true for Xbox One and Series pads. `SDL_RumbleGamepadTriggers` takes a duration; a continuous buzz is kept alive by refreshing it before it expires.
- On Windows, SDL 3.4 defaults to its XInput driver, which does not implement trigger rumble; the capability comes back false. Setting `SDL_HINT_JOYSTICK_RAWINPUT=1` before `SDL_Init` selects the RawInput driver instead, correlated with Windows.Gaming.Input, and reports trigger rumble. Tested with the harness and in game on an Xbox Series X pad over USB (reported by SDL as `xboxone`): normal input, body rumble and impulse triggers work. RawInput needs a few updates or controller input to correlate with WGI; until then `SDL_RumbleGamepadTriggers` fails with "Controller isn't correlated yet, try hitting a button first". Xbox 360-type pads were not tested. [local]
- Link SDL statically. Other modules bring their own SDL; static linking avoids symbol and version clashes.

## 3. DualSense output report

Effects struct, offsets from SDL's `DS5EffectsState_t` [src]. USB: report `0x02`, 48 bytes, struct at offset 1. Bluetooth: report `0x31`, 78 bytes, struct at offset 3, CRC32 in the last 4 bytes, CRC seeded with `0xA2`. SDL does the framing.

| Offset | Field |
|---|---|
| 0, 1, 38 | enable bits 1, 2, 3 |
| 2, 3 | rumble right, left |
| 8 | mic LED |
| 10-20 | right trigger effect (11 bytes) |
| 21-31 | left trigger effect (11 bytes) |
| 43 | player LEDs |
| 44-46 | lightbar RGB |

Trigger enable bits are `0x04` (right) and `0x08` (left) in byte 0. [confirmed on hardware]

Trigger modes, from Nielk1's `TriggerEffectGenerator` (MIT) [src]:

| Mode | Byte 0 | Bytes 1-2 | Bytes 3-6 | Byte 9 |
|---|---|---|---|---|
| Off | `0x05` | 0 | 0 | 0 |
| Feedback (pos 0-9, strength 1-8) | `0x21` | active zone mask | 3 bits per zone, strength-1 | 0 |
| Weapon (start 2-7, end start+1..8, strength 1-8) | `0x25` | `1<<start \| 1<<end` | strength-1 in byte 3 | 0 |
| Vibration (pos 0-9, amplitude 1-8, Hz) | `0x26` | active zone mask | 3 bits per zone, amplitude-1 | frequency |

## 4. DualSense audio haptics

The actuators are voice coils driven by PCM. The two transports are unrelated.

**USB.** The pad is a 48 kHz 4-channel audio device; channels 3/4 are the left/right actuators. Output through WASAPI. [src: ds5-bt-haptics README]

**Bluetooth.** Windows exposes no audio device. PCM goes in HID output report `0x32`, reverse engineered by SAxense and also used by DS5Dongle and ds5-bt-haptics [src]:

- Stereo int8 at 3 kHz, 64 bytes per frame (32 samples, one report every 10.67 ms).
- On Windows the report must be 142 bytes, not SAxense's 141, or the CRC lands in the wrong place.

| Bytes | Content |
|---|---|
| 0 | `0x32` |
| 1 | sequence << 4 |
| 2-7 | control block: `0x91`, 4, flags `0x66`, buffer length x2 (48), packet counter |
| 8-9 | `0x92`, 64 |
| 10-73 | PCM |
| 138-141 | CRC32, seed `0xA2` |

Consequences:

- **Emulated rumble and audio haptics are mutually exclusive.** Any rumble in SDL's effects packet sets the "disable audio haptics" bit; SDL restores haptics by leaving the bits off. When haptics are active, rumble must be synthesized into the PCM stream and `SDL_RumbleGamepad` must not be called.
- The Bluetooth stream needs its own HID handle beside SDL's. SDL sends sequence 0 on `0x31`; writes on both handles succeed together (section 9, Bluetooth haptics).
- Timing cannot depend on Lua or frame rate. A module thread mixes and streams; Lua only submits "play this" commands. Windows 11 throttles normal timers in some cases, so use a high-resolution waitable timer.
- Licensing: SAxense and the DS5Dongle-derived code are MPL-2.0. Write our own implementation from the format, and credit SAxense as its author asks.

## 5. Getting input into the game

There are three separate paths, and addons differ in which they read.

| Path | Set by | Read by |
|---|---|---|
| CUserCmd `IN_*` bits, move, angles | `CreateMove` / `StartCommand` | stock weapons, M9K, ARC9, ArcCW, TacRP, CW 2.0, stock vehicles |
| Binds and concommands | engine key events, `RunConsoleCommand` | `PlayerBindPress` users: ARC9, ArcCW, TacRP, CW 2.0, LVS |
| `PlayerButtonDown` button codes | engine key state | MWB, Sandstorm, Glide, LVS, simfphys |

**Usercmd injection alone does not reach the third group.** Options, in order of preference:

1. Window messages (`WM_KEYDOWN` / `WM_KEYUP` posted to the game window) for keyboard codes.
2. `SendInput` for mouse buttons.
3. Per-addon adapters that call the addon's own functions on the server.

`IInputSystem::PostUserEvent` fires binds but not `PlayerButtonDown`. Measurements are in section 8.

**Inject the key the user already has bound to an action, not a joystick code.** MWB, Sandstorm, Glide and LVS store one key code per action. Rebinding them to joystick codes would break the user's keyboard binds. Resolving action -> stored key code -> press keeps both working.

Other API facts [src]:

- `bind`, `exec`, `+voicerecord`, `sensitivity`, `toggleconsole` and others are blocked from Lua. `joystick` and `+attack` are not in the blocked list.
- `OnPauseMenuShow` (client, since 2024.07.11): return false to block the pause menu. Shift+Esc bypasses it. Repeated blocks show the user a warning.
- `gui.InternalMousePressed`, `InternalMouseWheeled`, `InternalKeyCodePressed`, `InternalCursorMoved` and `input.SetCursorPos` are available clientside, enough to drive VGUI.
- Binary modules cannot ship in a Workshop addon. Users copy the DLL to `garrysmod/lua/bin/`.
- Client Lua only runs on servers that have the addon (or allow `sv_allowcslua`). The addon works in singleplayer, on listen servers, and on servers that install it.

## 6. Weapon and vehicle addons

Read from the source of each addon. No adapter is built yet.

### Weapons

| Base | Aim state | Extra actions | Notes |
|---|---|---|---|
| Stock SWEPs | `IN_ATTACK2` | none | usercmd only |
| M9K | `GetIronsights()` | fire mode USE+RELOAD, silencer USE+ATTACK2 | needs action chords |
| ARC9 | `GetSightAmount()` | `IN_WEAPON1` customize, `IN_BULLRUSH` melee, `IN_WEAPON2` UBGL | `ARC9.ControllerMode()`, own cursor in customize UI, own aim assist, rumble through the `sinput` global |
| ArcCW | `GetSightDelta()` | binds | mostly like ARC9 |
| TacRP | `GetSightDelta()` | `IN_WEAPON1` melee, `IN_WEAPON2` customize, `IN_BULLRUSH` tactical | own aim assist code; reads raw G/H keys if `+grenade1/2` are unbound |
| CW 2.0 | needs a closer look | binds | `StartCommand`, `CreateMove` hooks |
| MWB | `GetAimDelta()` | `mgbase_binds_*`: two key codes packed as `b1*65536 + b2*256` | button-code path; `weapon:HandleBind( name )` runs an action directly |
| Sandstorm | `GetAimProgress()` | `cl_sandswep_keycode_*`, optional second key, double tap | button-code path; fires `SandSwep_FireSounds` and `SandSwep_ReloadFinished` |

Inspect, customize and underbarrel, as used by `sh_weaponactions.lua`:

| Base | Inspect | Customize | Underbarrel |
|---|---|---|---|
| MWB | `HandleBind( "inspect" )`, both realms | `HandleBind( "customize" )`, both realms | `HandleBind( "underbarrel" )`, both realms |
| Sandstorm | `StartInspect()`, both realms. Also checks and clears a jam | `sandswep_attachments` console command | `ToggleGLMode()`, both realms |
| ARC9 | `ARC9.KeyPressed_Inspect` while held | `ToggleCustomize( bool )`, client | `ARC9.KeyPressed_UBGL`, on the press |
| ArcCW | same state as customize | `arccw_toggle_inv` through `PlayerBindPress` | `arccw_toggle_ubgl`, the same way |
| TacRP | same state as customize | `TacRP.KeyPressed_Customize`. Peeks while aiming | none |
| CW 2.0 | none | `attemptToggleInteractionMenu()`, client. No cursor, number keys pick attachments | USE + ATTACK2, M203 only |
| M9K | none | none | none |

MW Base's customization menu is a `DFrame` with its close button hidden, in the global `MW_CUSTOMIZEMENU`. Attachment and preset lists are full screen `DButton`s inside it whose `DoClick` closes them. Its highlight and stat cards follow the cursor. `cl_mwbmenu.lua` selects its buttons from the pad and calls `DoClick` and `DoRightClick` directly.

MW Base triggers: `SWEP.Trigger.Time` is the pull in seconds. The shot comes when `GetTriggerDelta()` reaches 1, and letting go before that cancels it. Guns with `Trigger.PressedAnimation` (.357, Basilisk, P890 with its double action hammer) move the hammer during the pull. The animation runs on the client only. Trigger attachments change these values, so they are read live. The pad sends impulses 233 to 241 (233 plus 0 to 2 per gun, none, light or deep) while a pull has not reached its break, and `SetupMove` keeps the delta below 1. `Trigger.PressedSound` plays as soon as the trigger registers, so an `EntityEmitSound` hook holds it until the end of the pull (`SOUND_FROM`). The hook gets the player as the entity for a held weapon's sounds, not the weapon. Replacing `EmitSound` on a weapon does nothing: the metatables are searched before its table. Meanwhile the client sets the cycle of that animation from the trigger travel (`HAMMER_CURVE` in `cl_triggers.lua`).

"Both realms" runs from `SetupMove` on impulse 231, 232 or 242, so it is predicted like the key press it replaces. ARC9 uses impulses 40 and 41.

`AdjustMouseSensitivity()` exists on all of these except stock SWEPs, unscoped M9K and some melee weapons. Stick look can call it to get the correct scope scaling with no per-base code.

ARC9's rumble calls `sinput.GetControllerForGamepadIndex`, `sinput.TriggerVibration` and `sinput.SetLEDColor`. A small `sinput` shim gives ARC9 rumble without an adapter.

### Vehicles

| Base | Buttons | Analog entry point (server) |
|---|---|---|
| Stock | usercmd | none; `IN_*` bits only |
| Glide | `PlayerButtonDown` against per-user binds | `vehicle:SetInputFloat( seat, action, value )` for `steer`, `accelerate`, `brake`, `pitch`, `yaw`, `roll`, `throttle`. Mouse modes overwrite some axes every Think |
| simfphys | `PlayerButtonDown`, numpad | `vehicle.PressedKeys["joystick_throttle"]`, `_brake`, `_clutch`, `_handbrake`, `_steer_left`, `_steer_right`, `_air_*` as 0..1. Built for the old `gmcl_joystick` module |
| LVS | `PlayerButtonDown` -> `ply:lvsSetInput( name, bool )` | no analog input API. Needs per-type overrides of `CalcSteer` / `CalcThrottle` (wheeldrive, powerboat) and `PlayerDirectInput` / `CalcThrottle` (aircraft) |

LVS needs the most work.

## 7. Existing work

| Project | Relevance |
|---|---|
| [glide-gamepad-module](https://github.com/TheWitness44/glide-gamepad-module) (`gmcl_sdlpad`, zlib) | SDL 3.4.18, static, win64. Sticks, buttons, rumble only. Useful reference, especially its test harness that loads the module outside the game |
| [garrysmod-xinput](https://github.com/mitterdoo/garrysmod-xinput) | XInput 1.3 wrapper |
| [ds5-bt-haptics](https://github.com/yyusvf/ds5-bt-haptics) | Windows Bluetooth haptics, format reference |
| [SAxense](https://github.com/egormanga/SAxense) | Original Bluetooth haptics research |
| [Nielk1 trigger generator](https://gist.github.com/Nielk1/6d54cc2c00d2201ccb8c2720ad7538db) | Trigger effect encoding |
| [SDL_hidapi_ps5.c](https://github.com/libsdl-org/SDL/blob/main/src/joystick/hidapi/SDL_hidapi_ps5.c) | Effects struct, report framing |

## 8. Engine behaviour

GMod x64 with Workshop addons off, in singleplayer and on a two-slot listen server.

### Injection

| Method | Bind + `KeyPress` | `PlayerButtonDown` / `Up` | `input.IsButtonDown` | VGUI click |
|---|---|---|---|---|
| `PostUserEvent` | yes | no for keyboard, unreliable for mouse | no | yes |
| Window message, keyboard | yes | yes | yes | - |
| Window message, mouse | yes | not during gameplay | no | yes |
| `SendInput` | yes | yes | yes | yes |

- Codes with no bind still reach `PlayerButtonDown` with window messages and `SendInput`.
- In singleplayer, `PlayerButtonDown` and `KeyPress` run on the server only.
- Joystick code 114 through `PostUserEvent` reaches `PlayerBindPress` only.
- `SendInput` is system-wide. Presses are blocked when the game is not focused; releases are always sent, so no key stays down.

### Look

`CreateMove` and `InputMouseApply` run without mouse movement: once per rendered frame plus once per tick (374/s at 307 fps and 66.7 tick). Only the tick calls have a command number. Scaling by `RealFrameTime()` therefore turns too fast (121 deg/s for 90 requested). Scaling by the `SysTime()` difference between calls gave 89.9.

### Build

MinGW-w64 g++ 16.2 with SDL 3.4.22 linked statically loads and runs in GMod x64. No MSVC needed for win64. `IInputSystem` is called by vtable slot, because MinGW and MSVC class layouts are not guaranteed to match. The slots were checked against the installed `inputsystem.dll`.

### Noclip

- The engine uses only the sign of forward and side speed: values from 200 to 10000 at 10 or 30 degrees all move at 45 degrees and 500 u/s.
- `mv:SetMoveAngles` in `SetupMove` steers the movement without turning the view. `mv:SetAngles` alone does not. `mv:SetMaxSpeed` has no effect.
- `sh_noclip.lua` uses this on client and server. Partial speed is applied to origin and velocity in `FinishMove`.

### Pause menu

- In paused singleplayer `Think` stops; `CreateMove` and `DrawOverlay` keep running.
- `input.SetCursorPos` does not move the cursor there, so the module sets the system cursor.

### Physgun

- Rotation: `IN_USE` plus `cmd:SetMouseX/Y`; degrees = counts x `physgun_rotation_sensitivity`. `IN_SPEED` snaps to `gm_snapangles`. Per `server.dll`, yaw = mouse X and pitch = -mouse Y, each times the sensitivity, with no clamping by direction; the left/right keys also turn the prop and forward/back change its distance.
- With `IN_SPEED`, turns smaller than half a snap step per command are lost, so `cl_physgun.lua` sends whole steps in one command.
- Distance: `cmd:SetMouseWheel`; one step = `physgun_wheelspeed` units (default 10). The step cannot be made smaller from the command, so `cl_physgun.lua` sets the convar to 25 while the pad holds a prop and restores the player's value afterwards.
- `DrawPhysgunBeam` gives the held entity on the client.

### HL2 weapon and explosion events

- Shots: `Clip1()` or, without a clip, the reserve ammo count drops on the client in singleplayer and on a listen server. Alt fire: the secondary ammo count drops.
- Melee, gravity gun, bugbait: view model activities `ACT_VM_HITCENTER`, `ACT_VM_MISSCENTER`, `ACT_VM_PRIMARYATTACK`, `ACT_VM_THROW`.
- The crossbow and RPG refill at once, so a frame can miss the count change. Their fire animation counts too, with a 0.3 s lockout.
- Physics sounds, logged in singleplayer: the server hook gets all of them, the client hook none. Impacts and breaking come from the world with `Pos`, on `CHAN_STATIC`; bullet impacts use the same files on channel 0. Volume follows the force, up to 0.6 for impacts, 0.8 for breaking and 0.25 for scraping.
- Scraping and rolling are sound patches on the prop, without `Pos`. A start is two calls, flags 1 and then 3, later changes are flags 3, and the end is not reported. Some materials (glass bottles) use their impact files for this. `GetFrictionSnapshot()` tells whether the prop still touches something, also while the physgun holds it.
- Removing a `hook.Add` from a file does not remove the hook from a running game. Lua refresh needs `hook.Remove`.
- `PostEntityFireBullets` reports the bullets of NPCs, with the shooter as `Attacker` and the hit in `Trace`. Logged for the gunship and the floor turret.
- Hunter, zombine, antlion worker and episodic grub sounds are in `sourceengine/content_hl2_dir.vpk`, the other HL2 NPC sounds in `hl2_sound_misc_dir.vpk`.
- Servos, alarms, beeps, manhack blades and mine sounds keep 1-20% of their peak below 160 Hz, so their loudness drives the 150 Hz tone. Engines, steps, cannons and claws keep 45-110%.
- `physcannon_pickup.wav` peaks 0.4 s after its start.
- `ambient/water/underwater.wav` keeps 79% of its peak below 160 Hz.
- The server's `EntityEmitSound` reports the engines and guns of NPCs, logged in singleplayer. Engine volumes come through as they change, down to 0. Manhack engines play on the client only, where the hook reports them the same way, at 0.15 to 0.19. Scanners run at 0.26 to 0.48.
- Some NPC steps (`player/footsteps`, `combine_soldier/gear`) reach the client hook only. `NPC:Disposition()` is server only, so the server sends the hostile NPCs.
- The gravity gun's `GetInternalVariable( "m_bActive" )` is true on the server while it holds something. A failed grab only plays `physcannon_tooheavy.wav`. The holding loop is reported with rising and falling volume over a second.
- Explosions: client `EntityEmitSound` gets `BaseExplosionEffect.Sound` for `env_explosion`, frag grenades and barrels.
- The RPG cannot be put away while its rocket flies.

### Events only the server sees

`prop_combine_ball` uses the sound scripts `NPC_CombineBall.Impact`, `.KillImpact` and `.Explosion`, played by the server without a client hook call. Gravity gun grabs are read on the server too. `sh_explosions.lua` forwards both, so these effects need the addon on the server.

### Spawn menu

- `spawnmenu.CreateContentIcon( type, nil, data )` returns an icon whose `DoClick()` spawns the item, with no parent or stock menu open. Addon content types work the same way.
- Props come from `spawnmenu.GetPropTable()` and `GetCustomPropTable()`, the rest from the `SpawnableEntities`, `Weapon`, `NPC` and `Vehicles` lists.

## 9. DualSense feedback

### Bluetooth haptics

Test: `module/harness/haptics.lua`, DualSense over Bluetooth, outside the game.

- `0x32` was streamed through a second HID handle while SDL polled input and sent trigger, LED and rumble reports: 904 reports, 0 failed writes, longest gap 11.3 ms (target 10.67 ms).
- SDL accepted the trigger effects.
- Confirmed by hand: tones on both sides, trigger effects during the stream, and haptics after an SDL rumble.

### Audio haptics over USB audio

- The pad's audio device has 4 channels at 48 kHz; 3 and 4 drive the left and right actuators. DSX's emulated pad has the same device.
- Channels 1 and 2 are the headphone jack or the speaker. An output report picks the speaker and sets its volume (`DualSenseSetSpeaker`). DSX passes on both the sound and the report. While the speaker is picked, headphones on the pad are silent.
- HL2 shots and explosions keep 88-100% of their peak below 160 Hz. Reload sounds keep 1-6%, so their loudness drives a 150 Hz tone instead. 190 Hz was tried and reverted.
- Low-pass per sound: 160 Hz by default, 200 for explosions, 250 for the SMG, 300 for the pistol.
- Only 8 and 16 bit PCM WAV is read. Sound scripts that point to other formats give no haptics.
- Reload sound times come from the events in the 357, AR2 and crossbow view models, and from the start of the animation for the rest.
- The crossbow's reload starts 0.1 s after the shot, and `Weapon_Crossbow.Reload` peaks 0.28 s in, which feels like a second shot. It is left out.

### Latency

Windows offers one shared-mode period for this device, 10 ms, and a 22 ms buffer. Measured with silent streams, through DSX's emulated pad:

| Queue | Audio ahead of the output |
|---|---|
| Whole buffer | 42 ms |
| One period | 30 ms |

- The module queues one period and runs its thread as "Pro Audio". After a late wake it fills the whole buffer for 10 s. There were no late wakes in 12 s idle and 10 s with 8 busy threads.
- Clips lose their quiet start: 55 ms on the crossbow, 13 ms on the AR2 energy ball, 8 ms on the 357.
- Exclusive mode allows 3 ms but blocks the device for every other program. Not used.
- What DSX and Bluetooth add after Windows is not measured.

### Adaptive triggers

- A weapon effect gives way at its end zone. The shot comes 1.5 zones later, because with half a zone it often fired before the resistance gave way. The button counts as released at the start zone.
- A weapon effect cannot start before zone 2.
- The pad keeps its last effect, so the addon clears both triggers in menus, in the background and on shutdown.

## 10. Sound formats of addons

Sound files by format in the Workshop version of each addon. For live haptics (see the [roadmap](roadmap.md)).

| Addon | PCM WAV, 16 or 8 bit | OGG | MP3 | Other WAV |
|---|---|---|---|---|
| ARC9 (base only) | 52 | 62 | | |
| ArcCW (base only) | 47 | | | |
| CW 2.0 | 237 | 4 | | |
| TacRP weapons | 550 | 1 | 28 | 1 |
| MWB (base only) | 585 | 476 | | |
| Sandstorm base | | 408 | | |
| M9K | 126 | | 462 | |
| Glide | 495 | 2 | 7 | 8 |
| LVS | 334 | 97 | 25 | |
| simfphys | 176 | 19 | | |

## 11. Live haptics

- The game's `bass.dll` decodes OGG, MP3 and every WAV format from memory, so the module needs no decoder of its own. All 504 sounds of the MW 2019 pistols pack load in 6 ms on average, 23 ms at most.
- The sound alone does not predict a good length and low-pass: the HL2 pistol and .357 measure alike but need 300 and 160 Hz. The ammo type does separate them.
- MW Base shots are `weapon.Primary.Sound`, which attachments replace. The channel is no use: the .357 fires on the reload channel.
- In singleplayer MW Base shots run on the server only, and the client `EntityEmitSound` is not called for sounds the server plays, and forwarding them from a server hook did not work in game either. Shots are read from the round count. Reload sounds are played by the client.
- MW Base akimbo: `IN_ATTACK` fires the left gun, `IN_ATTACK2` the right one. The pad swaps them, so that each trigger fires the gun on its side.
- A press of a bound key ends `UsingPad`, and with it feedback. MW Base inspect has no pad button yet, so its sounds are not felt when it is started from the keyboard.
- MW Base plays reload sounds from the `mg_viewmodel` entity, from events in the model. Its loader removes the `Events` in the animation tables.
- ARC9 runs the global hook `ARC9_HookP_TranslateSound( weapon, sound )` for each sound, with a `name` (`soundtable` for reload, inspect and handling). In singleplayer that is on the server only, so `sh_arc9.lua` sends the sounds to the owner.
- ARC9 reloads with `DumpAmmo` empty the clip while `GetReloading()` is true. The gun cannot fire then, so such a drop is not a shot.
- ARC9 double action is `TriggerDelay` with a "trigger" animation or `TriggerStartFireAnim`. The shot comes when `GetTriggerDelay()` has passed, so moving it ahead in `SetupMove` holds the shot. Most guns with a delay have 0.01-0.05 s and no hammer to move.
- ARC9 has no tactical sprint.
- In singleplayer the client cannot use ARC9's `GetBurstCount()` and `GetNeedTriggerPress()`: automatic kicks and empty double action pulls that read them did not work in game. ARC9's client Think clears both while it sees no attack key. Automatic fire is read from the round count. The hammer of an empty gun does not follow the trigger.
- ARC9 akimbo has one trigger. Even `GetNthShot()` is the right gun, odd the left. `IN_ALT1` and `IN_ALT2` tell the server which side the pad fires. Guns with `ManualAction` count shots to know when to cycle, so they keep taking turns.
