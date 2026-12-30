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

-- Automatic fire counts as over after this many shots' time without one. A pair takes turns, so one is not enough.
local FIRING_SHOTS = 2.5
local FIRING_LEAST = 0.12    -- seconds

local AKIMBO_PAN = 0.8       -- how far the haptics of one akimbo gun move to its grip, 1 is fully

-- A side is LEFT or RIGHT for one gun of an akimbo pair and BOTH otherwise.
local LEFT, BOTH, RIGHT = -1, 0, 1

local function hasSound( sound ) return istable( sound ) and #sound > 0 or isstring( sound ) and sound ~= "" end

-- shot( weapon ): name of its fire sound. rounds( weapon ): loaded rounds, or the reserve without a magazine, by side.
-- A second value names what they are loaded in; counts of different ones are not compared.
-- triggers( weapon ): whether the trigger is held, by side. clicks( weapon ): names of the pressed and released sounds.
-- handling( weapon, entity ): side of the gun whose reload sounds the entity plays, or nil.
-- inspecting( weapon ): whether it is being inspected. automatic( weapon ), magazine( weapon ), rate( weapon ): rounds per second.
-- unloading( weapon ): optional, whether rounds that go missing now are taken out, not fired.
-- suppressed( weapon ): optional, else the name of the sound tells. pan( weapon ): optional, side of a shot when both guns share a trigger.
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
        automatic = function( weapon ) return weapon.Primary.Automatic end,
        magazine = function( weapon ) return weapon.Primary.ClipSize or 0 end,
        rate = function( weapon ) return ( weapon.Primary.RPM or 0 ) / 60 end,
    },
    -- Its clicks and handling sounds come from sh_arc9.lua.
    arc9_base = {
        shot = function( weapon )
            local name = "ShootSound"
            local silenced = weapon:GetProcessedValue( "Silencer", true ) and not weapon:GetUBGL()
            if silenced and hasSound( weapon:GetProcessedValue( "ShootSoundSilenced", true ) ) then name = "ShootSoundSilenced" end
            return weapon:GetProcessedValue( name, true )
        end,
        rounds = function( weapon )
            if weapon.NotAWeapon or weapon:GetCustomize() or weapon:GetProcessedValue( "Throwable", true ) or weapon:GetProcessedValue( "PrimaryBash", true ) then return {} end
            local launcher = weapon:GetUBGL()
            local clip = launcher and weapon:Clip2() or weapon:Clip1()
            if weapon:GetProcessedValue( "BottomlessClip", true ) then clip = clip + ( launcher and weapon:Ammo2() or weapon:Ammo1() ) end
            return { [BOTH] = clip }, launcher
        end,
        triggers = function() return {} end,
        clicks = function() end,
        handling = function() end,
        inspecting = function( weapon ) return weapon:GetInspecting() end,
        automatic = function( weapon ) return weapon:GetCurrentFiremode() < 0 end,
        magazine = function( weapon ) return weapon:GetMaxClip1() end,
        rate = function( weapon ) return ( weapon:GetProcessedValue( "RPM" ) or 0 ) / 60 end,
        unloading = function( weapon ) return weapon:GetReloading() end,
        suppressed = function( weapon ) return weapon:GetProcessedValue( "Silencer", true ) and not weapon:GetUBGL() end,
        -- Even shots come from the right gun. The count has already moved on.
        pan = function( weapon )
            if not weapon:GetProcessedValue( "Akimbo", true ) or weapon:GetProcessedValue( "AkimboBoth", true ) then return BOTH end
            -- The last shot of a clip resets the count.
            if weapon:GetNthShot() == 0 and ConSuite.IsArc9Split( weapon ) then return ConSuite.IsArc9Turn( weapon, true ) and RIGHT or LEFT end
            return weapon:GetNthShot() % 2 == 1 and RIGHT or LEFT
        end,
    },
}

local current, base          -- active weapon and its entry in BASES
local lastShot = {}          -- time by side
local rounds, held = {}, {}  -- by side, at the last look
local clicked = {}           -- by side, whether the trigger was held far enough for its sound at the last look
local loadedIn               -- second value of rounds() at the last look
local preloaded              -- fire sound already loading for the current weapon, and whether for audio haptics

local function findBase( weapon )
    if not IsValid( weapon ) or not weapon:IsScripted() then return end
    for name, entry in pairs( BASES ) do
        if weapons.IsBasedOn( weapon:GetClass(), name ) then return entry end
    end
end

local function effectOf( weapon )
    if weapon.ARC9 and weapon:GetUBGL() then return "launcher" end
    local ammo = game.GetAmmoName( weapon:GetPrimaryAmmoType() )
    return ammo and AMMO[ammo:lower()] or "rifle"
end

-- The HL2 effect that fits a weapon of these bases and whether it is an ARC9 one, or nil for other weapons.
function ConSuite.GunEffect( weapon )
    local entry = findBase( weapon )
    if entry then return effectOf( weapon ), entry == BASES.arc9_base end
end

-- Seconds of automatic fire until such a weapon is at its strongest, or nil without a magazine.
function ConSuite.GunRamp( weapon )
    local entry = findBase( weapon )
    local size, rate = entry.magazine( weapon ), entry.rate( weapon )
    if size <= 0 or rate <= 0 then return end
    return math.min( size * RAMP_SHARE / rate, RAMP_LONGEST )
end

-- name: a sound script, a file or a list of files.
local function filesOf( name )
    if istable( name ) then return name end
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

-- Whether an ARC9 gun, the right or left one of a pair, is in automatic fire.
function ConSuite.IsGunFiring( weapon, right )
    if weapon ~= current or not base then return false end
    local side = ConSuite.IsArc9Split( weapon ) and ( right and RIGHT or LEFT ) or BOTH
    local rate = math.max( base.rate( weapon ), 1 )
    return RealTime() - ( lastShot[side] or -math.huge ) < math.max( FIRING_SHOTS / rate, FIRING_LEAST )
end

local function playShot( weapon, side )
    lastShot[side] = RealTime()
    if base.pan then
        local gun = base.pan( weapon )
        lastShot[gun] = RealTime()
        if ConSuite.IsArc9Split( weapon ) then side = gun end
    end
    ConSuite.KickTrigger( triggerOf( side ) )
    local files = filesOf( base.shot( weapon ) or "" )
    local path, effect = files[math.random( math.max( #files, 1 ) )] or "", effectOf( weapon )
    local suppressed = isSuppressed( path )
    if base.suppressed then suppressed = base.suppressed( weapon ) end
    local scale = suppressed and SUPPRESSED or 1
    -- Some guns only have a looped fire sound.
    if path == "" or not ConSuite.HapticsActive() then ConSuite.PlayEffect( effect, scale ) return end
    if base.automatic( weapon ) then scale = scale * ConSuite.FireRampScale( effect, ConSuite.GunRamp( weapon ) ) end
    ConSuite.PlaySoundHaptic( path, effect, scale, 0, ( base.pan and base.pan( weapon ) or side ) * AKIMBO_PAN )
end

local function playClick( name, side )
    if not name then return end
    local files = filesOf( name )
    ConSuite.PlaySoundHaptic( files[math.random( #files )], nil, CLICK, 0, side * AKIMBO_PAN )
end

-- A click or handling sound that the gun's own base reports, see sh_arc9.lua.
function ConSuite.PlayWeaponSound( weapon, name, volume, isClick )
    if not base or weapon ~= current or not consuite or not consuite.ready then return end
    local files = filesOf( name )
    local least = not isClick and base.inspecting( weapon ) and INSPECT or 0
    ConSuite.PlaySoundHaptic( files[math.random( #files )], nil, isClick and CLICK * volume or volume, least )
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

    local counts, container = base.rounds( weapon )
    local triggers = base.triggers( weapon )
    if container ~= loadedIn then rounds, loadedIn = {}, container end
    local pressed, released = base.clicks( weapon )
    for side, count in pairs( counts ) do
        local click = triggers[side] and not ConSuite.IsLightPull( side == RIGHT )
        local used = ( rounds[side] or count ) - count
        local fired = used > 0 and used <= MOST_ROUNDS and not ( base.unloading and base.unloading( weapon ) )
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
    local key = hasSound( name ) and ( istable( name ) and name[1] or name ) .. tostring( active )
    if not key or key == preloaded then return end
    preloaded = key
    if active then
        for _, path in ipairs( filesOf( name ) ) do ConSuite.PreloadHaptic( path, effectOf( weapon ) ) end
    end
    for _, click in pairs( { pressed, released } ) do
        for _, path in ipairs( filesOf( click ) ) do ConSuite.PreloadHaptic( path ) end
    end
end )
