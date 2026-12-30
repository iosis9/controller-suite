-- Inspect, customize and underbarrel for the weapon bases.
--
-- MW Base and the Sandstorm base run these from PlayerButtonDown, in both realms. Here an unused impulse number in the
-- usercmd takes the place of the key, so the server and client prediction still run them on the same command.
-- The other bases have a client entry point.

local INSPECT, CUSTOMIZE, UNDERBARREL, TAC_SPRINT = 231, 232, 242, 243

-- 233 to 241: how far MW Base triggers are pulled before their break. 233 + a single or left gun + 3 * a right gun,
-- each 0 (not held, or past the break), 1 (LIGHT) or 2 (deep).
local STAGE, LIGHT = 233, 1

local function mwbKey( name )
    return function( weapon ) if weapon:CanPressBind( name ) then weapon:HandleBind( name ) end end
end

-- MW Base's own double tap needs the key to come up in between, which a run button that toggles does not do.
-- It also drops tactical sprint for good when forward is let go for one tick, which clicking the stick can do.
-- So the request stays for a while.
local SPRINT_WAIT = 0.8      -- seconds

local function startTacSprint( weapon )
    if not weapon:GetAnimation( "Super_Sprint_In" ) then return end
    local now = CurTime()
    weapon:GetOwner().ConSuiteTacSprint = { weapon = weapon, from = now, to = now + SPRINT_WAIT }
    if not weapon:HasFlag( "Sprinting" ) then weapon:SetSprintTap( now + SPRINT_WAIT ) end
end

local function updateTacSprint( ply, weapon, cmd )
    local request = ply.ConSuiteTacSprint
    if not request then return end
    if request.weapon ~= weapon or CurTime() > request.to then
        ply.ConSuiteTacSprint = nil
        return
    end
    -- Prediction runs older commands again.
    if CurTime() < request.from or not cmd:KeyDown( IN_FORWARD ) or not cmd:KeyDown( IN_SPEED ) then return end
    if not weapon:HasFlag( "Sprinting" ) or weapon:HasFlag( "SuperSprint" ) then return end
    local task = weapon:GetTaskByName( "SprintIn" )
    if task then task:SetSuperSprint( weapon, true ) end
end

local function hasSlots( weapon )
    if not weapon.GetAttachmentSlots then return false end
    for _, slot in pairs( weapon:GetAttachmentSlots() ) do
        if not slot.Hidden then return true end
    end
    return false
end

-- `match`      whether a weapon belongs to the base
-- `impulse`    [impulse number] = function( weapon ), run in SetupMove
-- `inspect`, `customize`, `underbarrel`   an impulse number or a client function( weapon ); `<name>Stop` is called on release
-- `customizing`   client, whether the customization menu is open
-- `can`        [action] = client function( weapon ), whether this weapon has it; without one it always does
-- `stopsRun`   client function( weapon, action ), whether "attack" or "attack2" ends the run
-- `close`      client, closes that menu when `customize` does not
-- ArcCW and TacRP have one state for both, so inspect opens it too. CW 2.0 and M9K have no inspect, M9K no customization.
local BASES = {
    {
        match = function( weapon ) return weapon.HandleBind and weapon.CanPressBind end, -- MW Base
        impulse = { [INSPECT] = mwbKey( "inspect" ), [CUSTOMIZE] = mwbKey( "customize" ), [UNDERBARREL] = mwbKey( "underbarrel" ), [TAC_SPRINT] = startTacSprint },
        inspect = INSPECT,
        customize = CUSTOMIZE,
        underbarrel = UNDERBARREL,
        can = { underbarrel = function( weapon ) return weapon.Secondary and ( weapon.Secondary.ClipSize or 0 ) > 0 end },
        customizing = function( weapon ) return weapon:HasFlag( "Customizing" ) end,
        stopsRun = function() return true end,
    },
    {
        match = function( weapon ) return weapon.IsSandSwep end,
        impulse = { [INSPECT] = function( weapon )
            if SERVER or IsFirstTimePredicted() then weapon:StartInspect() end
        end, [UNDERBARREL] = function( weapon )
            if SERVER or IsFirstTimePredicted() then weapon:ToggleGLMode() end
        end },
        inspect = INSPECT,
        customize = function() RunConsoleCommand( "sandswep_attachments" ) end,
        underbarrel = UNDERBARREL,
        can = { customize = hasSlots, underbarrel = function( weapon ) return weapon.GetGLDef and weapon:GetGLDef() end },
        customizing = function() return LocalPlayer().SandSwepMenuOpen end,
    },
    {
        match = function( weapon ) return weapon.ARC9 end,
        stopsRun = function( weapon, action )
            return action == "attack2" or not weapon.GetProcessedValue or not weapon:GetProcessedValue( "ShootWhileSprint", true )
        end,
        inspect = function() ARC9.KeyPressed_Inspect = true end, -- lasts while the button is held
        inspectStop = function() ARC9.KeyPressed_Inspect = false end,
        customize = function( weapon )
            if not weapon:GetInSights() then weapon:ToggleCustomize( not weapon:GetCustomize() ) end
        end,
        underbarrel = function() ARC9.KeyPressed_UBGL = true end, -- counts on the press only
        underbarrelStop = function() ARC9.KeyPressed_UBGL = false end,
        can = { underbarrel = function( weapon ) return weapon:GetValue( "UBGL" ) and not weapon:GetProcessedValue( "UBGLInsteadOfSights", true ) end },
        customizing = function( weapon ) return weapon:GetCustomize() end,
    },
    {
        match = function( weapon ) return weapon.ArcCW end,
        inspect = "customize",
        customize = function() ConSuite.SendBind( "arccw_toggle_inv" ) end,
        underbarrel = function() ConSuite.SendBind( "arccw_toggle_ubgl" ) end,
        can = { underbarrel = function( weapon ) return weapon:GetBuff_Override( "UBGL" ) end },
        customizing = function( weapon ) return weapon:GetState() == ArcCW.STATE_CUSTOMIZE end,
    },
    {
        match = function( weapon ) return weapon.ArcticTacRP end,
        inspect = "customize",
        customize = function() TacRP.KeyPressed_Customize = true end, -- peeks while held when aiming
        customizeStop = function() TacRP.KeyPressed_Customize = false end,
        customizing = function( weapon ) return weapon:GetCustomize() end,
        close = function()
            TacRP.KeyPressed_Customize = true
            timer.Create( "ConSuite.TacRPClose", 0.1, 1, function() TacRP.KeyPressed_Customize = false end )
        end,
    },
    {
        match = function( weapon ) return weapon.CW20Weapon end,
        customize = function( weapon )
            if CustomizableWeaponry.canOpenInteractionMenu then weapon:attemptToggleInteractionMenu() end
        end,
        underbarrel = function() ConSuite.TapKeys( bit.bor( IN_USE, IN_ATTACK2 ) ) end,
        can = { underbarrel = function( weapon ) return weapon.ActiveAttachments and weapon.ActiveAttachments.md_m203 end },
        customizing = function( weapon ) return weapon.dt and weapon.dt.State == CW_CUSTOMIZE end,
    },
}

local function findBase( weapon )
    if not IsValid( weapon ) or not weapon:IsScripted() then return end
    for _, base in ipairs( BASES ) do
        if base.match( weapon ) then return base end
    end
end

-- Whether an EntityEmitSound call is for this soundscript entry or file.
local function isSound( data, name )
    if ( data.OriginalSoundName or "" ):lower() == name:lower() then return true end
    local script = sound.GetProperties( name )
    local files = script and script.sound or name
    -- Paths can start with characters that set how the sound is played.
    local played = data.SoundName:lower():gsub( "^%W+", "" )
    for _, file in ipairs( istable( files ) and files or { files } ) do
        if file:lower():gsub( "^%W+", "" ) == played then return true end
    end
    return false
end

local playing = false

-- Keeps the trigger sound of a light pull. SetupMove plays it when the pull gets deep, or never.
hook.Add( "EntityEmitSound", "ConSuite.TriggerSounds", function( data )
    -- The engine gives the player as the source of a held weapon's sounds.
    local ply = data.Entity
    if playing or not IsValid( ply ) or not ply:IsPlayer() then return end
    local stage = ply.ConSuiteStage
    if not stage or stage[1].depth ~= LIGHT and stage[2].depth ~= LIGHT then return end
    local weapon = ply:GetActiveWeapon()
    local name = IsValid( weapon ) and weapon.Trigger and weapon.Trigger.PressedSound
    if not name or not isSound( data, name ) then return end
    for _, side in ipairs( stage ) do
        if side.depth == LIGHT and not side.sound then
            side.sound = name
            return false
        end
    end
end )

local function playHeldSounds( weapon, stage, cmd )
    if CLIENT and not IsFirstTimePredicted() then return end
    for _, side in ipairs( stage ) do
        if side.sound and side.depth ~= LIGHT then
            if side.weapon == weapon and cmd:KeyDown( side.key ) then
                playing = true
                weapon:EmitSound( side.sound )
                playing = false
            end
            side.sound = nil
        end
    end
end

-- A double action gun fires when its trigger delta reaches 1. While the pad's trigger has not reached its break, the
-- delta stays one tick short of that. SetupMove runs before the weapon's Think, which adds the tick.
local function holdTriggers( weapon, stage )
    if not weapon.Trigger or ( weapon.Trigger.Time or 0 ) <= 0 then return end
    local most = math.max( 1 - 1.1 * FrameTime() / weapon.Trigger.Time, 0 )
    if not weapon:IsAkimbo() then
        if stage[1].depth ~= 0 and weapon:GetTriggerDelta() > most then weapon:SetTriggerDelta( most ) end
        return
    end
    for index, hand in ipairs( { weapon.AKIMBO_HAND_LEFT, weapon.AKIMBO_HAND_RIGHT } ) do
        if stage[index].depth ~= 0 and weapon:GetHandTriggerDelta( hand ) > most then weapon:SetHandTriggerDelta( hand, most ) end
    end
end

local function updateStage( ply, number, cmd )
    local stage = ply.ConSuiteStage
    if number >= STAGE and number <= STAGE + 8 then
        stage = stage or { { key = IN_ATTACK }, { key = IN_ATTACK2 } }
        ply.ConSuiteStage = stage
        stage[1].depth, stage[2].depth = ( number - STAGE ) % 3, math.floor( ( number - STAGE ) / 3 )
    end
    if not stage then return end
    local weapon = ply:GetActiveWeapon()
    if IsValid( weapon ) and weapon.ARC9 and weapon.GetPrimedAttack then
        ConSuite.HoldArc9( weapon, stage, cmd )
        for _, side in ipairs( stage ) do side.weapon = weapon end
        return
    end
    if not IsValid( weapon ) or not weapon.HandleBind then return end
    playHeldSounds( weapon, stage, cmd )
    for _, side in ipairs( stage ) do side.weapon = weapon end
    if stage[1].depth == 0 and stage[2].depth == 0 then return end
    holdTriggers( weapon, stage )
end

hook.Add( "SetupMove", "ConSuite.WeaponActions", function( ply, _, cmd )
    local number = cmd:GetImpulse()
    updateStage( ply, number, cmd )
    if not ply:Alive() then return end
    local weapon = ply:GetActiveWeapon()
    if number >= INSPECT and number <= TAC_SPRINT then
        local base = findBase( weapon )
        local run = base and base.impulse and base.impulse[number]
        if run then run( weapon ) end
    end
    updateTacSprint( ply, weapon, cmd )
end )

if SERVER then return end

local queued = 0
local stage, sentStage = 0, 0

function ConSuite.SetTriggerStage( value ) stage = value end

-- The impulse for the next command. Kept apart from the other impulses, which menus drop: closing a menu needs it.
function ConSuite.TakeWeaponImpulse()
    if stage ~= sentStage then
        sentStage = stage
        return STAGE + stage
    end
    local value = queued
    queued = 0
    return value
end

local function run( weapon, what )
    if isnumber( what ) then queued = what else what( weapon ) end
end

local function activeBase()
    local ply = LocalPlayer()
    if not IsValid( ply ) or not ply:Alive() or ply:InVehicle() then return end
    local weapon = ply:GetActiveWeapon()
    return findBase( weapon ), weapon
end

local TAC_CONVAR, OFF, AUTOMATIC, DOUBLE_TAP = "mgbase_tacsprint", 0, 1, 2
local TAC_COOKIE = "consuite_restore_tacsprint"

-- MW Base starts tactical sprint by itself unless told otherwise. With the pad it waits for the double tap.
-- The player's own setting is put back when the mouse is used. The cookie covers a crash.
function ConSuite.UpdateTacSprint()
    local convar = GetConVar( TAC_CONVAR )
    if not convar then return end
    local changed = cookie.GetNumber( TAC_COOKIE, 0 ) == 1
    if ConSuite.UsingPad and ConSuite.cvars.enabled:GetBool() then
        if convar:GetInt() == AUTOMATIC then
            if not changed then cookie.Set( TAC_COOKIE, "1" ) end
            RunConsoleCommand( TAC_CONVAR, tostring( DOUBLE_TAP ) )
        end
    elseif changed then
        cookie.Delete( TAC_COOKIE )
        if convar:GetInt() == DOUBLE_TAP then RunConsoleCommand( TAC_CONVAR, tostring( AUTOMATIC ) ) end
    end
end

-- These guns do not aim or shoot while running. The run would come back afterwards, and ARC9 waits for it to end.
function ConSuite.AttackStopsSprint( action )
    local base, weapon = activeBase()
    return base and base.stopsRun and base.stopsRun( weapon, action ) or false
end

function ConSuite.HasTacSprint()
    local base, weapon = activeBase()
    local convar = GetConVar( TAC_CONVAR )
    return base == BASES[1] and convar ~= nil and convar:GetInt() ~= OFF and weapon:GetAnimation( "Super_Sprint_In" ) ~= nil
end

-- Returns false when the weapon has no tactical sprint or the player does not run forward.
function ConSuite.StartTacSprint()
    if not ConSuite.HasTacSprint() or not ConSuite.MovedForward() then return false end
    queued = TAC_SPRINT
    return true
end

-- The action that `name` runs on this base, or nil when it has none.
local function resolve( base, name )
    if base and base[name] == "customize" then return "customize" end
    return base and base[name] and name
end

function ConSuite.WeaponAction( id, label )
    local stop
    return {
        id = id, name = label,
        available = function()
            local base, weapon = activeBase()
            local name = resolve( base, id )
            if not name then return false end
            local can = base.can and base.can[name]
            return not can or can( weapon ) and true or false
        end,
        run = function()
            local base, weapon = activeBase()
            local name = resolve( base, id )
            if not name then return end
            stop = base[name .. "Stop"]
            run( weapon, base[name] )
        end,
        -- The weapon may have changed since the press.
        stop = function()
            if stop then stop() end
            stop = nil
        end,
    }
end

-- Closes the weapon's customization menu. Returns false when none is open.
function ConSuite.CloseCustomization()
    local base, weapon = activeBase()
    if not base or not base.customizing or not base.customizing( weapon ) then return false end
    run( weapon, base.close or base.customize )
    return true
end
