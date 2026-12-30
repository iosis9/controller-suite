-- Shots, reloads and handling of weapon bases, from the sounds they play. The ammo type picks the HL2 effect
-- whose length, low-pass and rumble are used; the sound itself is the weapon's own.

local SUPPRESSED = 0.6       -- share of the volume
local INSPECT = 0.35         -- least level of inspect sounds, which are mostly very quiet
local CLICK = 0.5            -- share of the volume of trigger clicks
local MOST_ROUNDS = 5        -- a bigger drop is a changed magazine, not a burst
local SHOT_GAP = 0.12        -- seconds after a shot without handling sounds, so that it does not feel like two

local AMMO = {
    pistol = "pistol", ["357"] = "magnum", smg1 = "smg", ar2 = "rifle", buckshot = "shotgun", xbowbolt = "crossbow",
    rpg_round = "rocket", smg1_grenade = "launcher", sniperround = "magnum", sniperpenetratedround = "magnum",
}

local RAMP_SHARE = 0.75     -- share of a full magazine after which automatic fire is at its strongest
local RAMP_LONGEST = 4      -- seconds, for big magazines

local AKIMBO_PAN = 0.8       -- how far the haptics of one akimbo gun move to its grip, 1 is fully

-- A side is LEFT or RIGHT for one gun of an akimbo pair and BOTH otherwise.
local LEFT, BOTH, RIGHT = -1, 0, 1

-- shot( weapon ): name of its fire sound. rounds( weapon ): loaded rounds, or the reserve without a magazine, by side.
-- triggers( weapon ): whether the trigger is held, by side. clicks( weapon ): names of the pressed and released sounds.
-- handling( weapon, entity ): side of the gun whose reload sounds the entity plays, or nil.
-- inspecting( weapon ): whether it is being inspected.
local BASES = {
    mg_base = {
        shot = function( weapon )
            local primary = weapon.Primary or {}
            return weapon:GetAimDelta() > 0.5 and primary.AdsSound or primary.Sound
        end,
        rounds = function( weapon )
            if weapon:IsAkimbo() then
                return { [LEFT] = weapon:GetHandClip( weapon.AKIMBO_HAND_LEFT ), [RIGHT] = weapon:GetHandClip( weapon.AKIMBO_HAND_RIGHT ) }
            end
            return { [BOTH] = weapon:GetMaxClip1() < 0 and weapon:Ammo1() or weapon:Clip1() }
        end,
        triggers = function( weapon )
            if weapon:IsAkimbo() then
                return { [LEFT] = weapon:HasFlag( "AkimboLeftHeld" ) or false, [RIGHT] = weapon:HasFlag( "AkimboRightHeld" ) or false }
            end
            return { [BOTH] = weapon:HasFlag( "HoldingTrigger" ) or false }
        end,
        clicks = function( weapon )
            local trigger = weapon.Trigger or {}
            return trigger.PressedSound, trigger.ReleasedSound
        end,
        handling = function( weapon, entity )
            if entity:GetClass() ~= "mg_viewmodel" or entity:GetOwner() ~= weapon then return end
            if not weapon:IsAkimbo() then return BOTH end
            return entity:GetHand() == weapon.AKIMBO_HAND_LEFT and LEFT or RIGHT
        end,
        inspecting = function( weapon ) return weapon:HasFlag( "Inspecting" ) end,
    },
}

local current, base          -- active weapon and its entry in BASES
local lastShot = {}          -- time by side
local rounds, held = {}, {}  -- by side, at the last look
local clicked = {}           -- by side, whether the trigger was held far enough for its sound at the last look
local preloaded              -- fire sound already loading for the current weapon, and whether for audio haptics

local function findBase( weapon )
    if not IsValid( weapon ) or not weapon:IsScripted() then return end
    for name, entry in pairs( BASES ) do
        if weapons.IsBasedOn( weapon:GetClass(), name ) then return entry end
    end
end

local function effectOf( weapon )
    local ammo = game.GetAmmoName( weapon:GetPrimaryAmmoType() )
    return ammo and AMMO[ammo:lower()] or "rifle"
end

-- The HL2 effect that fits an MW Base weapon, or nil for other weapons.
function ConSuite.MwbEffect( weapon )
    return findBase( weapon ) == BASES.mg_base and effectOf( weapon ) or nil
end

-- Seconds of automatic fire until an MW Base weapon is at its strongest, or nil without a magazine.
function ConSuite.MwbRamp( weapon )
    local size, rate = weapon.Primary.ClipSize or 0, ( weapon.Primary.RPM or 0 ) / 60
    if size <= 0 or rate <= 0 then return end
    return math.min( size * RAMP_SHARE / rate, RAMP_LONGEST )
end

local function filesOf( name )
    local script = sound.GetProperties( name )
    local files = script and script.sound or name
    return istable( files ) and files or { files }
end

local function isSuppressed( name )
    name = name:lower()
    return name:find( "_supp?[_%d]" ) or name:find( "suppress" ) or name:find( "silence" )
end

-- The trigger that fires the gun on this side.
local function triggerOf( side )
    if side == BOTH then return ConSuite.TriggerForAction( "attack" ) end
    return ConSuite.TriggerForAction( ConSuite.IsRightGun( "attack" ) == ( side == RIGHT ) and "attack" or "attack2" )
end

local function playShot( weapon, side )
    lastShot[side] = RealTime()
    ConSuite.KickTrigger( triggerOf( side ) )
    local files = filesOf( base.shot( weapon ) or "" )
    local path, effect = files[math.random( #files )], effectOf( weapon )
    local scale = isSuppressed( path ) and SUPPRESSED or 1
    if not ConSuite.HapticsActive() then ConSuite.PlayEffect( effect, scale ) return end
    if weapon.Primary.Automatic then scale = scale * ConSuite.FireRampScale( effect, ConSuite.MwbRamp( weapon ) ) end
    ConSuite.PlaySoundHaptic( path, effect, scale, 0, side * AKIMBO_PAN )
end

local function playClick( name, side )
    if not name then return end
    local files = filesOf( name )
    ConSuite.PlaySoundHaptic( files[math.random( #files )], nil, CLICK, 0, side * AKIMBO_PAN )
end

-- Shots and clicks are not taken from here: in singleplayer weapons run on the server, and clients get no hook call for its sounds.
hook.Add( "EntityEmitSound", "ConSuite.WeaponSounds", function( data )
    local entity = data.Entity
    if not base or not IsValid( current ) or not IsValid( entity ) then return end
    -- Moving the hammer back and forth would repeat the handling sounds of its animation.
    if ConSuite.IsHammerPosed( entity ) then return false end
    local side = base.handling( current, entity )
    if side and RealTime() - ( lastShot[side] or 0 ) >= SHOT_GAP then
        ConSuite.PlaySoundHaptic( data.SoundName, nil, 1, base.inspecting( current ) and INSPECT or 0, side * AKIMBO_PAN )
    end
end )

hook.Add( "Think", "ConSuite.WeaponSounds", function()
    if not IsValid( LocalPlayer() ) or not consuite or not consuite.ready then return end
    local weapon = LocalPlayer():GetActiveWeapon()
    if weapon ~= current then
        current, base, preloaded = weapon, findBase( weapon ), nil
        lastShot, rounds, held, clicked = {}, {}, {}, {}
    end
    if not base or not IsValid( weapon ) then return end

    local counts, triggers = base.rounds( weapon ), base.triggers( weapon )
    local pressed, released = base.clicks( weapon )
    for side, count in pairs( counts ) do
        local click = triggers[side] and not ConSuite.IsLightPull( side == RIGHT )
        local used = ( rounds[side] or count ) - count
        local fired = used > 0 and used <= MOST_ROUNDS
        if fired then playShot( weapon, side ) end
        -- A click together with its shot would only blur it.
        if clicked[side] == false and click and not fired then playClick( pressed, side ) end
        if held[side] and not triggers[side] then playClick( released, side ) end
        clicked[side] = click
    end
    rounds, held = counts, triggers

    -- Attachments change the fire sound.
    local name = base.shot( weapon )
    local active = ConSuite.HapticsActive()
    local key = name and name .. tostring( active )
    if not name or key == preloaded then return end
    preloaded = key
    if active then
        for _, path in ipairs( filesOf( name ) ) do ConSuite.PreloadHaptic( path, effectOf( weapon ) ) end
    end
    for _, click in pairs( { pressed, released } ) do
        for _, path in ipairs( filesOf( click ) ) do ConSuite.PreloadHaptic( path ) end
    end
end )
