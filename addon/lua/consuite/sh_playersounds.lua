-- Haptics for the player's own footsteps, pickups and flashlight, and for being under water.

if SERVER then
    util.AddNetworkString( "consuite_step" )

    local function send( ply, foot, path, volume )
        net.Start( "consuite_step", true )
        net.WriteUInt( foot, 2 )
        net.WriteString( path )
        net.WriteFloat( volume )
        net.Send( ply )
    end

    -- In singleplayer this runs on the server only. foot: 0 left, 1 right.
    hook.Add( "PlayerFootstep", "ConSuite.Steps", function( ply, _, foot, path, volume )
        if game.SinglePlayer() then send( ply, foot, path, volume ) end
    end )
    -- Another addon can keep the hook above from running. The foot is unknown here.
    hook.Add( "EntityEmitSound", "ConSuite.Steps", function( data )
        if not game.SinglePlayer() or not IsValid( data.Entity ) or not data.Entity:IsPlayer() then return end
        if data.SoundName:lower():find( "footsteps/", 1, true ) then send( data.Entity, 2, data.SoundName, data.Volume or 0.5 ) end
    end )
    return
end

local STEP_MERGE = 0.15      -- seconds: both server hooks can report one step
local STEP_PAN = 0.5
local LOUD_STEP = 0.5        -- volume of a running step
local SPAWN_QUIET = 0.5      -- seconds after a spawn without pickups, which are the loadout

local lastStep, nextFoot = 0, 0

local function step( foot, path, volume )
    if RealTime() - lastStep < STEP_MERGE then return end
    lastStep = RealTime()
    if foot > 1 then foot = nextFoot end
    nextFoot = 1 - foot
    local level = ConSuite.cvars.footsteps:GetFloat() * math.Clamp( volume / LOUD_STEP, 0.4, 1 )
    if level <= 0 then return end
    if ConSuite.HapticsActive() then
        ConSuite.PlaySoundHaptic( path, "own_step", level, 0, foot == 0 and -STEP_PAN or STEP_PAN )
    end
end

net.Receive( "consuite_step", function() step( net.ReadUInt( 2 ), net.ReadString(), net.ReadFloat() ) end )
hook.Add( "PlayerFootstep", "ConSuite.Steps", function( ply, _, foot, path, volume )
    if ply == LocalPlayer() then step( foot, path, volume ) end
end )

-- One event at a time: a weapon brings its ammo along.
local aliveSince
local pending                -- { rank, path, level }

local function pickup( rank, path, level )
    if not pending or rank > pending.rank then pending = { rank = rank, path = path, level = level } end
end

hook.Add( "HUDWeaponPickedUp", "ConSuite.Pickups", function() pickup( 3, "items/ammo_pickup.wav", 1 ) end )
hook.Add( "HUDAmmoPickedUp", "ConSuite.Pickups", function() pickup( 1, "items/ammo_pickup.wav", 0.7 ) end )
hook.Add( "HUDItemPickedUp", "ConSuite.Pickups", function( name )
    name = tostring( name )
    local path = name:find( "battery" ) and "items/battery_pickup.wav" or name:find( "health" ) and "items/smallmedkit1.wav" or "items/ammo_pickup.wav"
    pickup( 2, path, 0.9 )
    if aliveSince and RealTime() - aliveSince > SPAWN_QUIET then ConSuite.PlaySpeakerSound( path, 1 ) end
end )

local lit                    -- whether the flashlight was on at the last look, nil while dead

local function watchFlashlight( ply )
    local now
    if aliveSince then now = ply:FlashlightIsOn() end
    if lit ~= nil and now ~= nil and now ~= lit then
        ConSuite.PlayPhysics( "flashlight", "items/flashlight1.wav", 1, nil, true )
    end
    lit = now
end

hook.Add( "Think", "ConSuite.Pickups", function()
    local ply = LocalPlayer()
    if not IsValid( ply ) then return end
    aliveSince = ply:Alive() and ( aliveSince or RealTime() ) or nil
    watchFlashlight( ply )
    if aliveSince and ply:WaterLevel() == 3 then ConSuite.HoldPhysics( "underwater", "ambient/water/underwater.wav", 1, EyePos(), "underwater" ) end
    if not pending then return end
    if aliveSince and RealTime() - aliveSince > SPAWN_QUIET then
        if ConSuite.HapticsActive() then
            ConSuite.PlaySoundHaptic( pending.path, "pickup", pending.level )
        else
            ConSuite.PlayEffect( "pickup", pending.level )
        end
    end
    pending = nil
end )
