-- Module loading, pad selection, per-frame state.

local TRIGGER_PRESS, TRIGGER_RELEASE = 0.35, 0.25
local BIT_LT, BIT_RT = bit.lshift( 1, 29 ), bit.lshift( 1, 30 )
local BIT_TOUCHPAD = bit.lshift( 1, 20 ) -- SDL_GAMEPAD_BUTTON_TOUCHPAD
local BIT_TOUCH_LEFT, BIT_TOUCH_RIGHT = bit.lshift( 1, 27 ), bit.lshift( 1, 28 )
local SDL_BUTTONS = bit.lshift( 1, 15 ) - 1
local SCAN_INTERVAL = 1

local pads = {}
local current
local connected = 0
local nextScan = 0
local lastFrame = -1
local idle = { lx = 0, ly = 0, rx = 0, ry = 0, lt = 0, rt = 0, buttons = 0 }

ConSuite.UsingPad = false -- true while the pad was the last input device used

local function moduleReady()
    return consuite ~= nil and consuite.ready
end

function ConSuite.StatusText()
    if not consuite then return "Module not installed. Copy gmcl_consuite_win64.dll to garrysmod/lua/bin and restart the game." end
    if not consuite.ready then return "Module error: " .. consuite.error end
    if not current then return "No controller connected." end
    local text = current.name .. " (" .. current.transport .. ")"
    if current.steam_virtual then text = text .. "\nSteam Input is on. DualSense features need it off." end
    return text
end

if not consuite and util.IsBinaryModuleInstalled( "consuite" ) then require( "consuite" ) end

-- The engine's own joystick code would read the pad a second time. `joystick 0` stops the sticks, the module the buttons.
local function engineButtons( enable )
    if consuite and consuite.EnableEngineJoystick then consuite.EnableEngineJoystick( enable ) end
end

local function takeOverJoystick()
    engineButtons( false )
    local engine = GetConVar( "joystick" )
    if not engine or not engine:GetBool() then return end
    cookie.Set( "consuite_restore_joystick", "1" )
    RunConsoleCommand( "joystick", "0" )
end

local function restoreJoystick()
    engineButtons( true )
    if cookie.GetNumber( "consuite_restore_joystick", 0 ) ~= 1 then return end
    cookie.Delete( "consuite_restore_joystick" )
    RunConsoleCommand( "joystick", "1" )
end

-- Steam Input adds a virtual copy of each pad, without DualSense features. It is used only when there is no real pad.
local function withoutCopies( found )
    local real = {}
    for _, pad in ipairs( found ) do
        if not pad.steam_virtual then table.insert( real, pad ) end
    end
    return #real > 0 and real or found
end

local function scan()
    local old = {}
    for _, pad in ipairs( pads ) do old[pad.slot] = pad end

    pads = withoutCopies( consuite.GetPads() )
    local currentSlot = current and current.slot
    current = nil
    for _, pad in ipairs( pads ) do
        local previous = old[pad.slot]
        pad.state = previous and previous.state or table.Copy( idle )
        pad.fingers = previous and previous.fingers or { {}, {} }
        if pad.slot == currentSlot then current = pad end
    end
    current = current or pads[1]

    if current then takeOverJoystick() else restoreJoystick() end
end

local function readTriggers( pad, heldBefore )
    local state = pad.state
    local function held( id, mask )
        local press, release = ConSuite.TriggerPoints( pad, id )
        return state[id] > ( bit.band( heldBefore, mask ) ~= 0 and ( release or TRIGGER_RELEASE ) or press or TRIGGER_PRESS )
    end
    if held( "lt", BIT_LT ) then state.buttons = bit.bor( state.buttons, BIT_LT ) end
    if held( "rt", BIT_RT ) then state.buttons = bit.bor( state.buttons, BIT_RT ) end
end

-- Finger positions are 0..1. `started` tells which finger landed last.
local function readTouchpad( pad, clicked )
    if pad.touchpads == 0 then return end
    local touching = false
    for i, finger in ipairs( pad.fingers ) do
        local down, x, y = consuite.GetTouch( pad.slot, i - 1 )
        if down then
            finger.dx = finger.down and x - finger.x or 0
            finger.dy = finger.down and y - finger.y or 0
            if not finger.down then finger.started = RealTime() end
            finger.x, finger.y = x, y
            touching = true
        end
        finger.down = down
    end
    pad.touching = touching

    -- One physical button. The side under the finger that landed last is kept until release.
    if not clicked then
        pad.clickBit = nil
        return
    end
    if not pad.clickBit then
        local a, b = pad.fingers[1], pad.fingers[2]
        local finger = a.down and a or b
        if a.down and b.down and b.started > a.started then finger = b end
        pad.clickBit = finger.down and finger.x >= 0.5 and BIT_TOUCH_RIGHT or BIT_TOUCH_LEFT
    end
    pad.state.buttons = bit.bor( pad.state.buttons, pad.clickBit )
end

local function hasInput( pad )
    local state = pad.state
    return state.buttons ~= 0 or pad.touching
        or state.lx ^ 2 + state.ly ^ 2 > ConSuite.cvars.deadzone_left:GetFloat() ^ 2
        or state.rx ^ 2 + state.ry ^ 2 > ConSuite.cvars.deadzone_right:GetFloat() ^ 2
end

-- Polls once per frame, whichever hook asks first. Returns the state of the pad in use.
function ConSuite.Update()
    if not moduleReady() or not ConSuite.cvars.enabled:GetBool() then return idle end

    local frame = FrameNumber()
    if frame == lastFrame then return current and current.state or idle end
    lastFrame = frame

    local count = consuite.Poll()
    if count ~= connected or RealTime() >= nextScan then
        connected = count
        nextScan = RealTime() + SCAN_INTERVAL
        scan()
    end

    -- SDL also reads pads while the game is in the background.
    local focused = system.HasFocus()
    for _, pad in ipairs( pads ) do
        local state = pad.state
        local before = state.buttons
        if focused and consuite.GetState( pad.slot, state ) then
            local clicked = bit.band( state.buttons, BIT_TOUCHPAD ) ~= 0
            state.buttons = bit.band( state.buttons, SDL_BUTTONS )
            readTriggers( pad, before )
            readTouchpad( pad, clicked )
            if hasInput( pad ) then
                current = pad
                ConSuite.UsingPad = true
            end
        else
            for key, value in pairs( idle ) do state[key] = value end
            for _, finger in ipairs( pad.fingers ) do finger.down = false end
            pad.touching, pad.clickBit = false, nil
        end
    end

    return current and current.state or idle
end

function ConSuite.GetPad() return current end

-- Input goes to menus, not to the player, while one of these is up.
function ConSuite.InMenu()
    return gui.IsGameUIVisible() or vgui.CursorVisible() or ConSuite.SpawnMenuOpen() or ConSuite.SettingsOpen() or LocalPlayer():IsTyping()
end

hook.Add( "InputMouseApply", "ConSuite.DeviceSwitch", function( _, x, y )
    if x ~= 0 or y ~= 0 then ConSuite.UsingPad = false end
end )

hook.Add( "PlayerBindPress", "ConSuite.DeviceSwitch", function( _, _, pressed, code )
    if pressed and not ConSuite.SendingBind and code and code > 0 and code <= MOUSE_LAST then ConSuite.UsingPad = false end
end )

hook.Add( "ShutDown", "ConSuite.RestoreJoystick", restoreJoystick )
cvars.AddChangeCallback( "consuite_enabled", function( _, _, new )
    if tonumber( new ) == 0 then restoreJoystick() else nextScan = 0 end
end, "ConSuite.Enabled" )
