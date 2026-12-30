-- ARC9: haptics of the sounds its guns play, and double action pulls that follow the pad's trigger.
--
-- ARC9 runs the hook ARC9_HookP_TranslateSound with the name of each sound it plays. In singleplayer that is on the
-- server only, so the server passes the sounds on.
--
-- Its akimbo guns share one trigger and take turns by the count of shots. With the pad each trigger fires its own gun:
-- the client presses attack for one side at a time and names it with LEFT_KEY or RIGHT_KEY.

local MESSAGE = "consuite_arc9_sound"
local SHOT_GAP = 0.12        -- seconds after a shot without handling sounds, so that it does not feel like two
local MIN_DELAY = 0.05       -- trigger delays below this are not a pull that can be felt
local HOLD_TICKS = 1.5       -- how far ahead of now a held shot is kept

local LEFT_KEY, RIGHT_KEY = IN_ALT1, IN_ALT2 -- free in ARC9 and the engine

local HANDLING, CLICK = 0, 1
local SOUNDS = {
    soundtable = HANDLING, firemode = HANDLING, safety = HANDLING, jam = HANDLING,
    entersights = HANDLING, exitsights = HANDLING, enterubgl = HANDLING, exitubgl = HANDLING,
    enterbipod = HANDLING, exitbipod = HANDLING,
    meleeswing = HANDLING, meleehit = HANDLING, meleehitwall = HANDLING, backstab = HANDLING,
    triggerdown = CLICK, triggerup = CLICK, dryfire = CLICK,
}

local function delayOf( weapon )
    return weapon:GetProcessedValue( "TriggerDelay" ) and weapon:GetProcessedValue( "TriggerDelayTime" ) or 0
end

local function clipOf( weapon ) return weapon:GetUBGL() and weapon:Clip2() or weapon:Clip1() end

-- Whether the gun is in double action: a delay before the shot during which the hammer moves.
function ConSuite.IsArc9Staged( weapon )
    return weapon:GetCurrentFiremode() == 1 and delayOf( weapon ) >= MIN_DELAY
        and not weapon:GetProcessedValue( "TriggerDelayReleaseToFire", true )
        and ( weapon:GetProcessedValue( "TriggerStartFireAnim", true ) or weapon:HasAnimation( "trigger", true ) or weapon:HasAnimation( "trigger_left", true ) ) or false
end

-- Whether the trigger of an empty gun was pulled and not let go yet.
function ConSuite.IsArc9Dry( weapon )
    return weapon:GetNeedTriggerPress() and not weapon:HasAmmoInClip() and not weapon:GetReloading()
end

-- Whether each trigger can fire its own gun. Pump and lever action pairs cycle after every second shot of the count.
function ConSuite.IsArc9Split( weapon )
    return weapon.ARC9 and weapon.GetUBGL and weapon:GetProcessedValue( "Akimbo", true ) and not weapon:GetUBGL()
        and not weapon:GetProcessedValue( "AkimboBoth", true ) and not weapon:GetProcessedValue( "ManualAction", true ) or false
end

-- The stage of the trigger that ARC9 answers to now: 1 is the left one of a pair, and the only one of other guns.
local function activeStage( weapon, stage )
    return stage[weapon.ConSuiteRight and ConSuite.IsArc9Split( weapon ) and 2 or 1]
end

-- Whether the gun fired a moment ago. The clip is noted before each command, so it is lower from the shot on.
local function justShot( weapon )
    -- Some reloads empty the clip.
    if weapon.ConSuiteClip and clipOf( weapon ) < weapon.ConSuiteClip and not weapon:GetReloading() then weapon.ConSuiteShot = CurTime() end
    return CurTime() - ( weapon.ConSuiteShot or -1 ) < SHOT_GAP
end

local playing = false

-- Keeps the sounds of a light double action pull. HoldArc9 plays them when the pull gets deep, or never.
local function keepSound( weapon, sound )
    if playing or sound.name ~= "triggerdown" and sound.name ~= "dryfire" and sound.name ~= "soundtable" then return false end
    -- Only sounds at the very start of an animation belong to the pull.
    if sound.name == "soundtable" and weapon:GetSequenceCycle() ~= 0 or weapon:GetReloading() then return false end
    local stage = weapon:GetOwner().ConSuiteStage
    local side = stage and activeStage( weapon, stage )
    if not side or side.depth ~= 1 or not ConSuite.IsArc9Staged( weapon ) then return false end
    side.sounds = side.sounds or {}
    table.insert( side.sounds, table.Copy( sound ) )
    return true
end

local function pass( weapon, sound )
    -- Called for every sound, so that it notices each shot.
    local shot = justShot( weapon )
    local kind = SOUNDS[sound.name]
    if not kind or not isstring( sound.sound ) or sound.sound == "" then return end
    if shot and sound.name ~= "triggerup" then return end
    -- The shot comes at once and covers this click.
    if sound.name == "triggerdown" and weapon:HasAmmoInClip() and delayOf( weapon ) < MIN_DELAY then return end
    local volume = math.Clamp( tonumber( sound.volume ) or 1, 0, 1 )
    if CLIENT then
        ConSuite.PlayWeaponSound( weapon, sound.sound, volume, kind == CLICK )
        return
    end
    net.Start( MESSAGE )
    net.WriteEntity( weapon )
    net.WriteString( sound.sound )
    net.WriteFloat( volume )
    net.WriteBool( kind == CLICK )
    net.Send( weapon:GetOwner() )
end

if SERVER then util.AddNetworkString( MESSAGE ) end

hook.Add( "ARC9_HookP_TranslateSound", "ConSuite.Arc9", function( weapon, sound )
    if not istable( sound ) or not IsValid( weapon ) then return end
    local ply = weapon:GetOwner()
    if not IsValid( ply ) or not ply:IsPlayer() or ply:GetActiveWeapon() ~= weapon then return end
    if keepSound( weapon, sound ) then return {} end -- without a sound nothing is played
    if game.SinglePlayer() then
        if SERVER then pass( weapon, sound ) end
    elseif CLIENT and ply == LocalPlayer() and IsFirstTimePredicted() then
        pass( weapon, sound )
    end
end )

if CLIENT then
    net.Receive( MESSAGE, function()
        local weapon, path, volume, click = net.ReadEntity(), net.ReadString(), net.ReadFloat(), net.ReadBool()
        if IsValid( weapon ) and ConSuite.PlayWeaponSound then ConSuite.PlayWeaponSound( weapon, path, volume, click ) end
    end )
end

local function playKept( weapon, side )
    local sounds = side.sounds
    side.sounds = nil
    if not sounds or CLIENT and not IsFirstTimePredicted() then return end
    playing = true
    for _, sound in ipairs( sounds ) do weapon:PlayTranslatedSound( sound ) end
    playing = false
end

-- Runs in SetupMove, before the weapon's Think and attack. ARC9 fires a primed gun once its trigger delay is over, so
-- the delay is kept from ending until the pad's trigger reaches its break. side.due is when it would have ended.
function ConSuite.HoldArc9( weapon, stage, cmd )
    if cmd:KeyDown( LEFT_KEY ) then weapon.ConSuiteRight = nil elseif cmd:KeyDown( RIGHT_KEY ) then weapon.ConSuiteRight = true end
    local side = activeStage( weapon, stage )
    if side.weapon ~= weapon then side.due, side.sounds = nil, nil end
    local down, primed, dry = cmd:KeyDown( IN_ATTACK ), weapon:GetPrimedAttack(), ConSuite.IsArc9Dry( weapon )

    if side.depth ~= 0 then
        if side.depth ~= 1 and down then playKept( weapon, side ) end
        if not primed and not dry or not ConSuite.IsArc9Staged( weapon ) then
            side.due = nil
        else
            side.due = side.due or primed and weapon:GetTriggerDelay() or CurTime() + delayOf( weapon )
            if primed then weapon:SetTriggerDelay( math.max( side.due, CurTime() + HOLD_TICKS * FrameTime() ) ) end
            -- The animation waits too, see cl_triggers.lua.
            if CurTime() > side.due and weapon:GetNextIdle() ~= 0 then weapon:SetNextIdle( weapon:GetNextIdle() + FrameTime() ) end
        end
    else
        if down then playKept( weapon, side ) else side.sounds = nil end
        if side.due and down then
            if primed then weapon:SetTriggerDelay( side.due ) end
        elseif side.due and ( primed or dry ) then
            -- Let go before the break. ARC9 plays the animation back by itself unless the shot's own had started.
            weapon:SetPrimedAttack( false )
            if dry or weapon:GetProcessedValue( "TriggerStartFireAnim", true ) then weapon:PlayAnimation( "idle" ) end
        end
        side.due = nil
    end
end

-- Makes the next shot come from the gun whose trigger is pulled: even counts are the right one.
local function pickGun( weapon, cmd )
    local mode, burst = weapon:GetCurrentFiremode(), weapon:GetBurstCount()
    -- A burst can go on after the trigger is let go.
    if mode <= 1 or burst == 0 or burst >= mode then
        weapon.ConSuiteGun = cmd:KeyDown( IN_ATTACK ) and ( cmd:KeyDown( LEFT_KEY ) and 1 or cmd:KeyDown( RIGHT_KEY ) and 0 ) or nil
    end
    local gun = weapon.ConSuiteGun
    if not gun or not ConSuite.IsArc9Split( weapon ) then return end
    -- Not between the pull and its shot. After a shot the count stays, as the haptics read the side from it.
    if weapon:GetPrimedAttack() or weapon:GetNeedTriggerPress() and ( mode <= 1 or burst == 0 ) or weapon:GetNextPrimaryFire() > CurTime() then return end
    if weapon:GetNthShot() % 2 ~= gun then weapon:SetNthShot( weapon:GetNthShot() + 1 ) end
end

hook.Add( "SetupMove", "ConSuite.Arc9", function( ply, _, cmd )
    local weapon = ply:GetActiveWeapon()
    if not IsValid( weapon ) or not weapon.ARC9 or not weapon.GetUBGL then return end
    weapon.ConSuiteClip = clipOf( weapon )
    pickGun( weapon, cmd )
end )

if SERVER then return end

local MOST_WAIT = 0.3        -- seconds one gun may take to fire before the other gets its turn
local turn = {}              -- weapon, side (true for right) and what happened since it got its turn

-- Whether this side of a pair is the one ARC9 answers to now, or fired last.
function ConSuite.IsArc9Turn( weapon, right )
    return not ConSuite.IsArc9Split( weapon ) or turn.weapon == weapon and turn.shown == right
end

-- Whether the turn is over: the gun fired, or could not. A double action pull may take as long as it likes.
local function isDone( weapon )
    if ConSuite.IsStagedPull( turn.side ) then turn.since = CurTime() end
    return clipOf( weapon ) < turn.clip or CurTime() - turn.since > MOST_WAIT
end

local function nextTurn( weapon, wants )
    local automatic = weapon:GetCurrentFiremode() < 0
    local other = not turn.shown
    for _, right in ipairs( { other, not other } ) do
        if wants[right] and ( automatic or turn.queue[right] ) then return right end
    end
end

-- Returns the keys to press for the triggers held. Between two turns attack is up for one command, which ARC9 needs to
-- take the next one as a new press.
function ConSuite.SplitArc9( weapon, left, right, isRealCommand )
    if not isRealCommand then return turn.weapon == weapon and turn.keys or 0 end
    if turn.weapon ~= weapon then turn = { weapon = weapon, queue = {}, down = {}, shown = false, keys = 0 } end
    local wants = { [true] = right, [false] = left }
    for side, want in pairs( wants ) do
        if not want then turn.queue[side] = nil elseif not turn.down[side] then turn.queue[side] = true end
    end
    turn.down = wants

    if turn.side == nil then
        turn.side = nextTurn( weapon, wants )
        if turn.side ~= nil then
            turn.shown, turn.queue[turn.side] = turn.side, nil
            turn.clip, turn.since = clipOf( weapon ), CurTime()
        end
    elseif not wants[turn.side] then
        turn.side = nil
    else
        local other = not turn.side
        if wants[other] and ( turn.queue[other] or weapon:GetCurrentFiremode() < 0 ) and isDone( weapon ) then turn.side = nil end
    end
    turn.keys = turn.side == nil and 0 or bit.bor( IN_ATTACK, turn.side and RIGHT_KEY or LEFT_KEY )
    return turn.keys
end
