-- Turns button state into actions. cl_move.lua writes the results into the usercmd.
--
-- An action has one of:
--   key       IN_* bit held in the usercmd; `toggle` names the convar that makes it a toggle
--   impulse   sent once per press
--   command   console command run on press; a leading + gets the matching - on release
--   run       function called on press; `stop( cancelled )` is called on release
-- `available` says whether the action can be used now; a hold action that cannot leaves the button without its hold delay.
-- `lasting` keeps the action going while a menu is open, until its own button is released.

local held = {}      -- [action id] = true while its button is down
local toggled = {}   -- [action id] = true while a toggle is on
local latched = 0    -- key bits pressed since the last command that was sent
local impulse = 0
local previous = 0   -- buttons last frame
local ignored = 0    -- buttons held when a menu closed; they count again after release

local WEAPON_SWITCH_WINDOW = 0.5
local switchTarget, switchTime = nil, 0

function ConSuite.SortedWeapons()
    local weapons = LocalPlayer():GetWeapons()
    table.sort( weapons, function( a, b )
        if a:GetSlot() ~= b:GetSlot() then return a:GetSlot() < b:GetSlot() end
        if a:GetSlotPos() ~= b:GetSlotPos() then return a:GetSlotPos() < b:GetSlotPos() end
        return a:GetClass() < b:GetClass()
    end )
    return weapons
end

local function cycleWeapon( direction )
    local weapons = ConSuite.SortedWeapons()
    if #weapons == 0 then return end

    -- Quick presses continue from the weapon already asked for.
    local from = LocalPlayer():GetActiveWeapon()
    if IsValid( switchTarget ) and RealTime() - switchTime < WEAPON_SWITCH_WINDOW then from = switchTarget end

    local index = table.KeyFromValue( weapons, from ) or 1
    switchTarget = weapons[( index - 1 + direction ) % #weapons + 1]
    switchTime = RealTime()
    input.SelectWeapon( switchTarget )
end

-- Weapon bases take over binds in PlayerBindPress, so commands that stand in for a bind go through it first.
function ConSuite.SendBind( bind )
    ConSuite.SendingBind = true
    local taken = hook.Run( "PlayerBindPress", LocalPlayer(), bind, true, KEY_NONE )
    ConSuite.SendingBind = false
    return taken
end

local function runBind( bind )
    if not ConSuite.SendBind( bind ) then RunConsoleCommand( bind ) end
end

-- One press opens, the next closes. Gamemodes without the sandbox panel get a normal held bind.
local function menuAction( id, name, bind, getPanel )
    return {
        id = id, name = name, lasting = true, menu = true,
        run = function()
            local panel = getPanel()
            if IsValid( panel ) and panel:IsVisible() then
                panel:SetHangOpen( false )
                RunConsoleCommand( "-" .. bind )
            else
                runBind( "+" .. bind )
            end
        end,
        stop = function()
            if not IsValid( getPanel() ) then RunConsoleCommand( "-" .. bind ) end
        end,
    }
end

ConSuite.ActionList = {
    { id = "none", name = "None" },
    { id = "attack", name = "Primary attack", key = IN_ATTACK },
    { id = "attack2", name = "Secondary attack", key = IN_ATTACK2, toggle = "toggle_aim" },
    { id = "reload", name = "Reload", key = IN_RELOAD },
    { id = "use", name = "Use", key = IN_USE },
    { id = "jump", name = "Jump", key = IN_JUMP },
    { id = "duck", name = "Crouch", key = IN_DUCK, toggle = "toggle_duck" },
    { id = "sprint", name = "Sprint", key = IN_SPEED, toggle = "toggle_sprint" },
    { id = "walk", name = "Walk", key = IN_WALK },
    { id = "zoom", name = "Suit zoom", key = IN_ZOOM },
    { id = "flashlight", name = "Flashlight", impulse = 100 },
    { id = "weapon_wheel", name = "Weapon wheel", run = function() ConSuite.OpenWheel() end, stop = function( cancelled ) ConSuite.CloseWheel( cancelled ) end },
    { id = "tools", name = "Tool list (toolgun)", available = function() return ConSuite.CanOpenTools() end, run = function() ConSuite.OpenTools() end, stop = function() ConSuite.CloseTools() end },
    { id = "next_weapon", name = "Next weapon", run = function() cycleWeapon( 1 ) end },
    { id = "prev_weapon", name = "Previous weapon", run = function() cycleWeapon( -1 ) end },
    ConSuite.WeaponAction( "inspect", "Inspect weapon" ),
    ConSuite.WeaponAction( "customize", "Customize weapon" ),
    ConSuite.WeaponAction( "underbarrel", "Underbarrel" ),
    { id = "lock_on", name = "Lock on (classic aim assist)", available = function() return ConSuite.CanLockOn() end, run = function() ConSuite.ToggleLock() end },
    { id = "spawnmenu", name = "Spawn menu (controller)", menu = true, run = function()
        if not ConSuite.OpenSpawnMenu() then ConSuite.Actions.spawnmenu_stock.run() end
    end },
    menuAction( "spawnmenu_stock", "Spawn menu (stock)", "menu", function() return g_SpawnMenu end ),
    menuAction( "contextmenu", "Context menu", "menu_context", function() return g_ContextMenu end ),
    { id = "settings", name = "Controller settings", menu = true, run = function() ConSuite.OpenSettings() end },
    { id = "pause", name = "Pause menu", menu = true, run = function() ConSuite.TogglePause() end },
    { id = "scoreboard", name = "Scoreboard", command = "+showscores", lasting = true },
    { id = "undo", name = "Undo", command = "gmod_undo" },
    { id = "noclip", name = "Noclip", command = "noclip" },
}

ConSuite.Actions = {}
for _, action in ipairs( ConSuite.ActionList ) do ConSuite.Actions[action.id] = action end

-- Presses IN_* bits for one command.
function ConSuite.TapKeys( keys ) latched = bit.bor( latched, keys ) end

function ConSuite.TogglePause()
    if gui.IsGameUIVisible() then gui.HideGameUI() else gui.ActivateGameUI() end
end

local DOUBLE_TAP = 0.5       -- seconds between two presses of sprint
local STICK_CLICK = 0.25     -- seconds the stick may slip after a press of sprint
local lastSprint, sprintPressed = -1, -1

-- A press while the sprint toggle is on, or the second of two quick presses, starts tactical sprint. With a weapon that
-- has it the press never turns the sprint off; letting go of the stick, aiming or shooting does.
local function isTacSprint( action )
    if action.id ~= "sprint" then return false end
    local now = RealTime()
    -- MW Base and ARC9 hold the breath with the run key while aiming.
    local running = toggled.sprint and not ( held.attack or held.attack2 or toggled.attack2 )
    local started = ( running or now - lastSprint < DOUBLE_TAP ) and ConSuite.StartTacSprint()
    lastSprint, sprintPressed = started and -1 or now, now
    return started or running and ConSuite.HasTacSprint()
end

local function press( action )
    held[action.id] = true
    if action.key then
        if isTacSprint( action ) then toggled.sprint = nil end
        if action.toggle and ConSuite.cvars[action.toggle]:GetBool() then
            toggled[action.id] = not toggled[action.id] or nil
            if not toggled[action.id] then return end
        end
        latched = bit.bor( latched, action.key )
        if action.id == "jump" then toggled.duck = nil end
        if ( action.id == "attack" or action.id == "attack2" ) and ConSuite.AttackStopsSprint( action.id ) then toggled.sprint = nil end
    elseif action.impulse then
        impulse = action.impulse
    elseif action.command then
        RunConsoleCommand( action.command )
    elseif action.run then
        action.run()
    end
end

local function release( action, cancelled )
    held[action.id] = nil
    if action.command and action.command[1] == "+" then RunConsoleCommand( "-" .. action.command:sub( 2 ) ) end
    if action.stop then action.stop( cancelled ) end
end

local function getAction( convar )
    local action = ConSuite.Actions[convar:GetString()]
    if not action or action.id == "none" or action.available and not action.available() then return end
    return action
end

local function buttonDown( button )
    if ConSuite.WheelButton( button.id ) or ConSuite.ToolButton( button.id ) or ConSuite.PhysgunButton( button.id ) then return end
    local tap, hold = getAction( button.tap ), getAction( button.hold )
    -- A press action that cannot run now, like lock on with the physgun, leaves nothing to wait for.
    if hold and ( tap or button.tap:GetString() == "none" ) then
        button.pending = RealTime()
        return
    end
    -- The action is stored so that a rebind while held still releases the right one.
    button.active = tap or hold
    if button.active then press( button.active ) end
end

local function buttonUp( button )
    if button.pending then
        button.pending = nil
        local action = getAction( button.tap )
        if action then
            press( action )
            release( action )
        end
    elseif button.active then
        release( button.active )
        button.active = nil
    end
end

local function enterMenu( buttons )
    local kept = 0
    for _, button in ipairs( ConSuite.Buttons ) do
        local mask = ConSuite.ButtonBits[button.id]
        local action = button.active
        button.pending = nil
        if action then
            if action.lasting and bit.band( buttons, mask ) ~= 0 then
                kept = bit.bor( kept, mask )
            else
                release( action, true )
                button.active = nil
            end
        end
    end
    toggled = {}
    latched, impulse = 0, 0
    ignored = bit.band( buttons, bit.bnot( kept ) )
    previous = kept
end

-- Called once per frame with the raw button mask.
function ConSuite.UpdateActions( buttons, inMenu )
    ConSuite.UpdateTacSprint()
    if inMenu then
        enterMenu( buttons )
        return
    end

    ignored = bit.band( ignored, buttons )
    buttons = bit.band( buttons, bit.bnot( ignored ) )

    for _, button in ipairs( ConSuite.Buttons ) do
        local mask = ConSuite.ButtonBits[button.id]
        local down = bit.band( buttons, mask ) ~= 0
        if down ~= ( bit.band( previous, mask ) ~= 0 ) then
            if down then buttonDown( button ) else buttonUp( button ) end
        elseif button.pending and RealTime() - button.pending >= ConSuite.cvars.hold_time:GetFloat() then
            button.pending = nil
            button.active = getAction( button.hold )
            if button.active then press( button.active ) end
        end
    end
    previous = buttons
end

function ConSuite.StopSprint()
    if RealTime() - sprintPressed > STICK_CLICK then toggled.sprint = nil end
end

-- Key bits for this command. A press shorter than a tick stays latched until a real command carries it.
function ConSuite.GetKeys( isRealCommand )
    local keys = latched
    for id in pairs( held ) do
        local action = ConSuite.Actions[id]
        if action.key and not ( action.toggle and ConSuite.cvars[action.toggle]:GetBool() ) then keys = bit.bor( keys, action.key ) end
    end
    for id in pairs( toggled ) do keys = bit.bor( keys, ConSuite.Actions[id].key ) end
    if isRealCommand then latched = 0 end
    return keys
end

-- HL2 shotgun: primary alone fires one barrel, primary and secondary together fire both, secondary alone does nothing.
local BOTH_WINDOW = 0.15     -- seconds a shot waits for the other trigger once that one has started to move
local TRIGGER_MOVING = 0.1
local shotgunMode            -- "wait", "single" or "double" while primary is held
local shotgunSince = 0
local shotgunTap = false     -- primary was let go while waiting

function ConSuite.ApplyShotgun( ply, state, keys, isRealCommand )
    local weapon = ply:GetActiveWeapon()
    if not IsValid( weapon ) or weapon:GetClass() ~= "weapon_shotgun" then
        shotgunMode, shotgunTap = nil, false
        return keys
    end
    local primary, secondary = bit.band( keys, IN_ATTACK ) ~= 0, held.attack2
    toggled.attack2 = nil
    keys = bit.band( keys, bit.bnot( bit.bor( IN_ATTACK, IN_ATTACK2 ) ) )

    if primary then
        if secondary then
            shotgunMode = "double"
        elseif not shotgunMode then
            shotgunMode, shotgunSince = "wait", RealTime()
        end
        if shotgunMode == "wait" then
            local moving = false
            for _, id in ipairs( { "lt", "rt" } ) do
                if GetConVar( "consuite_tap_" .. id ):GetString() == "attack2" and state[id] > TRIGGER_MOVING then moving = true end
            end
            if not moving or RealTime() - shotgunSince >= BOTH_WINDOW then shotgunMode = "single" end
        end
    else
        if shotgunMode == "wait" then shotgunTap = true end
        shotgunMode = nil
    end

    -- Letting go of secondary first does not turn a double shot into single ones.
    if shotgunMode == "single" or shotgunTap then keys = bit.bor( keys, IN_ATTACK ) end
    if shotgunMode == "double" and secondary then keys = bit.bor( keys, IN_ATTACK2 ) end
    if isRealCommand then shotgunTap = false end
    return keys
end

-- Whether an attack action fires the right gun of an akimbo pair.
function ConSuite.IsRightGun( action )
    for _, id in ipairs( { "lt", "lb" } ) do
        if GetConVar( "consuite_tap_" .. id ):GetString() == "attack" then return action ~= "attack" end
    end
    return action == "attack"
end

-- MW Base akimbo: IN_ATTACK fires the left gun and IN_ATTACK2 the right one, as on a mouse. With primary on the right
-- trigger that is the wrong way round, so the two trade places. For ARC9 see sh_arc9.lua.
function ConSuite.ApplyAkimbo( ply, keys, isRealCommand )
    local weapon = ply:GetActiveWeapon()
    if not IsValid( weapon ) then return keys end
    local arc9 = ConSuite.IsArc9Split( weapon ) and not weapon:GetCustomize()
    if not arc9 and ( not weapon.IsAkimbo or not weapon:IsAkimbo() ) then return keys end
    local primary = bit.band( keys, IN_ATTACK ) ~= 0
    local secondary = held.attack2 or bit.band( keys, IN_ATTACK2 ) ~= 0
    toggled.attack2 = nil -- it fires here, it does not aim
    if not ConSuite.IsRightGun( "attack" ) then primary, secondary = secondary, primary end
    keys = bit.band( keys, bit.bnot( bit.bor( IN_ATTACK, IN_ATTACK2 ) ) )
    if arc9 then return bit.bor( keys, ConSuite.SplitArc9( weapon, secondary, primary, isRealCommand ) ) end
    if secondary then keys = bit.bor( keys, IN_ATTACK ) end
    if primary then keys = bit.bor( keys, IN_ATTACK2 ) end
    return keys
end

function ConSuite.TakeImpulse()
    local value = impulse
    impulse = 0
    return value
end
