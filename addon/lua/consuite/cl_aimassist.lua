-- Aim assist for the pad. cl_move.lua passes every look step through ConSuite.AimAssist.
--
-- Modern: slowdown near a target, rotation that follows part of its movement, and a short turn to it when aiming starts (not to players).
-- Classic: one press locks on to a target, the next lets go. Yaw stays on it, pitch is free between its top and bottom.

local MODERN, CLASSIC = 1, 2
local limits = ConSuite.AimLimits
local vars = ConSuite.cvars

-- Areas around the crosshair as tangents of half their size, without zoom.
local AREA_X, AREA_Y = 0.0896, 0.0672
local SNAP_X, SNAP_Y = 160 / 90, 120 / 90     -- the snap area, as multiples of that

local SLOW_HIP, SLOW_AIM = 0.4, 0.5           -- share of the look speed that is left
local ROTATION = 0.6                          -- share of the target's movement
local MOST_ROTATION = 120                     -- degrees per second
local STICK_MOVING = 0.05
local TRACK_TIME = 0.08                      -- seconds the target's velocity is smoothed over
local MOST_AHEAD = 0.1                        -- seconds
local TELEPORT = 2000                         -- units per second. Faster is not movement
local SNAP_SPEED, SNAP_TIME, SNAP_DONE = 52, 0.5, 0.25 -- degrees per second, seconds, degrees
local AIM_STARTED = 0.05

local LOCK_RANGE = 2048
local LOCK_SPEED = 97.5                       -- degrees per second, the turn to a new target
local LOCK_CONE = 0.342                       -- sine of 20 degrees
local EASY, NORMAL, HARD = 1, 2, 3
local LOCK_CONE_SCALE = { [EASY] = 2, [NORMAL] = 1, [HARD] = 0.5 }
local LOCK_LOST = 1                           -- seconds a player can be out of sight. NPCs stay locked

local LIST_INTERVAL = 0.25
local SPINE = "ValveBiped.Bip01_Spine2"
local TOOLS = { weapon_physgun = true, gmod_tool = true, gmod_camera = true }
local MARKER = Color( 235, 70, 50 )

-- Weapons ---------------------------------------------------------------------------------------------------------

local function isOn( name )
    local convar = GetConVar( name )
    return convar and convar:GetBool()
end

-- These bases have an aim assist of their own.
local function hasOwnAssist( weapon )
    local base = weapon.ARC9 and "arc9" or weapon.ArcCW and "arccw" or weapon.ArcticTacRP and "tacrp"
    return base and isOn( base .. "_aimassist" ) and isOn( base .. "_aimassist_cl" ) or false
end

local function toNumber( value ) return isnumber( value ) and value or value and 1 or 0 end

-- How far the weapon is aimed, 0 to 1.
local function aimFraction( ply, weapon )
    if weapon.GetAimDelta then return weapon:GetAimDelta() end                                  -- MW Base
    if weapon.IsSandSwep then return weapon:GetAimProgress() end
    if weapon.ARC9 or weapon.ArcticTacRP then return weapon:GetSightAmount() end
    if weapon.ArcCW then return 1 - weapon:GetSightDelta() end
    if weapon.CW20Weapon then return toNumber( weapon.dt and weapon.dt.State == CW_AIMING ) end
    if weapon.GetIronsights then return toNumber( weapon:GetIronsights() ) end                  -- M9K
    return toNumber( ply:GetFOV() < GetConVar( "fov_desired" ):GetFloat() * 0.8 )
end

-- Targets ---------------------------------------------------------------------------------------------------------

local npcs, nextList = {}, 0

local function updateList()
    if RealTime() < nextList then return end
    nextList = RealTime() + LIST_INTERVAL
    npcs = {}
    for _, entity in ents.Iterator() do
        if entity:IsNPC() or entity:IsNextBot() then table.insert( npcs, entity ) end
    end
end

local function isTarget( ply, entity )
    if not IsValid( entity ) or entity == ply or entity:Health() <= 0 or entity:GetNoDraw() then return false end
    if not entity:IsPlayer() then
        return limits.npcs:GetBool() and ( entity:IsNextBot() or ConSuite.IsHostile( entity ) )
    end
    if not limits.players:GetBool() or not entity:Alive() or entity:GetColor().a < 50 then return false end
    if entity:GetMoveType() == MOVETYPE_NOCLIP and not entity:InVehicle() then return false end
    return entity:Team() ~= ply:Team() or ply:Team() == TEAM_UNASSIGNED
end

local function isClear( ply, eye, pos )
    return not util.TraceLine( { start = eye, endpos = pos, filter = ply, mask = MASK_BLOCKLOS } ).Hit
end

local function isVisible( ply, eye, entity )
    if entity:IsDormant() then return false end
    local center = entity:WorldSpaceCenter()
    if isClear( ply, eye, center ) then return true end
    local _, maxs = entity:WorldSpaceAABB()
    return isClear( ply, eye, Vector( center.x, center.y, center.z + ( maxs.z - center.z ) * 0.8 ) )
end

local function eachTarget( ply, func )
    updateList()
    for _, entity in ipairs( npcs ) do
        if isTarget( ply, entity ) and not entity:IsDormant() then func( entity ) end
    end
    for _, entity in player.Iterator() do
        if isTarget( ply, entity ) and not entity:IsDormant() then func( entity ) end
    end
end

local function firstVisible( ply, eye, found )
    table.sort( found, function( a, b ) return a.score < b.score end )
    for _, item in ipairs( found ) do
        if isVisible( ply, eye, item.entity ) then return item end
    end
end

local function dot( x, y, z, v ) return x * v.x + y * v.y + z * v.z end

-- The target's box as seen from the eye. Returns how far its edge and its middle are from the crosshair, where 1 is the
-- edge of the area, or nil when it is behind.
local function measure( view, entity )
    local mins, maxs = entity:WorldSpaceAABB()
    local left, right, bottom, top = math.huge, -math.huge, math.huge, -math.huge
    for corner = 0, 7 do
        local x = ( bit.band( corner, 1 ) == 0 and mins or maxs ).x - view.eye.x
        local y = ( bit.band( corner, 2 ) == 0 and mins or maxs ).y - view.eye.y
        local z = ( bit.band( corner, 4 ) == 0 and mins or maxs ).z - view.eye.z
        local depth = dot( x, y, z, view.forward )
        if depth > 1 then
            local across, height = dot( x, y, z, view.right ) / depth, dot( x, y, z, view.up ) / depth
            left, right = math.min( left, across ), math.max( right, across )
            bottom, top = math.min( bottom, height ), math.max( top, height )
        end
    end
    if left > right then return end
    local edge = math.max( math.max( left, -right, 0 ) / view.x, math.max( bottom, -top, 0 ) / view.y )
    return edge, ( ( left + right ) / 2 ) ^ 2 + ( ( bottom + top ) / 2 ) ^ 2
end

-- 1 up to half of the limit, then down to 0 at the limit.
local function fade( value, limit )
    if value >= limit then return 0 end
    return math.min( ( limit - value ) / ( limit / 2 ), 1 )
end

local function makeView( ply, ang, scaleX, scaleY )
    local base = math.tan( math.rad( GetConVar( "fov_desired" ):GetFloat() / 2 ) )
    local zoom = math.Clamp( math.tan( math.rad( ply:GetFOV() / 2 ) ) / base, 0.02, 1 ) * limits.cone:GetFloat()
    return {
        eye = ply:EyePos(), forward = ang:Forward(), right = ang:Right(), up = ang:Up(),
        x = math.max( AREA_X * scaleX * zoom, 0.0001 ), y = math.max( AREA_Y * scaleY * zoom, 0.0001 ),
    }
end

local function strengthOf( view, entity )
    local range = limits.range:GetFloat()
    local distance = view.eye:Distance( entity:WorldSpaceCenter() )
    if distance >= range then return 0 end
    local edge, middle = measure( view, entity )
    if not edge then return 0 end
    return fade( edge, 1 ) * fade( distance, range ), middle
end

-- `keep` stays the target for as long as it is in the area.
local function findTarget( ply, view, keep, skipPlayers )
    if keep and isTarget( ply, keep ) then
        local strength = strengthOf( view, keep )
        if strength > 0 and isVisible( ply, view.eye, keep ) then return keep, strength end
    end
    local found = {}
    eachTarget( ply, function( entity )
        if skipPlayers and entity:IsPlayer() then return end
        local strength, middle = strengthOf( view, entity )
        if strength > 0 then table.insert( found, { entity = entity, strength = strength, score = middle } ) end
    end )
    local best = firstVisible( ply, view.eye, found )
    if best then return best.entity, best.strength end
end

local function anglesTo( eye, pos )
    local ang = ( pos - eye ):Angle()
    return math.NormalizeAngle( ang.p ), ang.y
end

-- Movement --------------------------------------------------------------------------------------------------------

local target                    -- modern
local locked, lastSeen          -- classic
local turning, yawLeft          -- while the view turns to a new locked target
local tracked, trackedPos, trackedEye, trackedTime, velocity

-- In CreateMove, positions are from the last frame or the newest tick, depending on whether the frame had a tick.
-- Here they are the ones that are drawn, every frame.
hook.Add( "RenderScene", "ConSuite.AimTrack", function()
    local entity = locked or target
    if not IsValid( entity ) then
        tracked = nil
        return
    end
    local pos, now = entity:WorldSpaceCenter(), RealTime()
    if tracked ~= entity then
        tracked, velocity = entity, Vector( 0, 0, 0 )
    elseif now > trackedTime then
        local dt = now - trackedTime
        local current = ( pos - trackedPos ) * ( 1 / dt )
        if current:Length() > TELEPORT then current = Vector( 0, 0, 0 ) end
        velocity = velocity + ( current - velocity ) * ( 1 - math.exp( -dt / TRACK_TIME ) )
    end
    trackedPos, trackedEye, trackedTime = pos, LocalPlayer():EyePos(), now
end )

-- Where the eye and the target will be drawn this frame.
local function drawnPositions( ply )
    local dt = math.Clamp( RealTime() - trackedTime, 0, MOST_AHEAD )
    return trackedEye + ply:GetVelocity() * dt, trackedPos + velocity * dt
end

-- Modern ----------------------------------------------------------------------------------------------------------

local strength, targetFrame = 0, -1
local snap, snapEnd
local wasAiming = false

local function resetModern()
    target, strength, snap = nil, 0, nil
end

-- How fast the direction to the target changes, in degrees per second.
local function turnRate( ply )
    if tracked ~= target then return 0, 0 end
    local offset = target:WorldSpaceCenter() - ply:EyePos()
    local speed = velocity - ply:GetVelocity()
    local flat = math.max( offset.x * offset.x + offset.y * offset.y, 1 )
    local level = math.sqrt( flat )
    local along = ( offset.x * speed.x + offset.y * speed.y ) / level
    local pitch = ( offset.z * along - level * speed.z ) / ( flat + offset.z * offset.z )
    local yaw = ( offset.x * speed.y - offset.y * speed.x ) / flat
    return math.deg( pitch ), math.deg( yaw )
end

local function chest( entity )
    local center = entity:WorldSpaceCenter()
    local bone = entity:LookupBone( SPINE )
    local matrix = bone and entity:GetBoneMatrix( bone )
    local pos = matrix and matrix:GetTranslation()
    return pos and pos:Distance( center ) < 40 and pos or center
end

local function isStickMoving( state )
    local _, _, left = ConSuite.ShapeStick( state.lx, state.ly, vars.deadzone_left:GetFloat(), 1 )
    local _, _, right = ConSuite.ShapeStick( state.rx, state.ry, vars.deadzone_right:GetFloat(), 1 )
    return math.max( left, right ) > STICK_MOVING
end

local function updateSnap( ply, ang, aim, most, dt )
    local aiming = aim > AIM_STARTED
    if aiming and not wasAiming and vars.aimassist_snap:GetBool() then
        snap = findTarget( ply, makeView( ply, ang, SNAP_X, SNAP_Y ), nil, true )
        snapEnd = RealTime() + SNAP_TIME
    end
    wasAiming = aiming
    if not snap then return 0, 0 end
    if not aiming or RealTime() > snapEnd or not isTarget( ply, snap ) then
        snap = nil
        return 0, 0
    end
    local pitch, yaw = anglesTo( ply:EyePos(), chest( snap ) )
    pitch, yaw = math.AngleDifference( pitch, ang.p ), math.AngleDifference( yaw, ang.y )
    local length = math.sqrt( pitch * pitch + yaw * yaw )
    if length < SNAP_DONE then
        snap = nil
        return 0, 0
    end
    local share = math.min( SNAP_SPEED * most * dt / length, 1 )
    return pitch * share, yaw * share
end

local function modern( ply, weapon, ang, pitch, yaw, state, dt )
    local most = limits.strength:GetFloat()
    local aim = math.Clamp( aimFraction( ply, weapon ), 0, 1 )

    -- Commands are made more than once a frame, the search runs once.
    if targetFrame ~= FrameNumber() then
        targetFrame = FrameNumber()
        local found, foundStrength = findTarget( ply, makeView( ply, ang, 1, 1 ), target )
        target, strength = found, foundStrength or 0
    end

    local snapPitch, snapYaw = updateSnap( ply, ang, aim, most, dt )
    if not IsValid( target ) then return pitch + snapPitch, yaw + snapYaw end

    local slow = 1 - ( 1 - Lerp( aim, SLOW_HIP, SLOW_AIM ) ) * strength * most * vars.aimassist_slowdown:GetFloat()
    pitch, yaw = pitch * slow, yaw * slow

    if not snap and isStickMoving( state ) then
        local share = ROTATION * strength * most * vars.aimassist_rotation:GetFloat()
        local pitchRate, yawRate = turnRate( ply )
        pitch = pitch + math.Clamp( pitchRate * share, -MOST_ROTATION, MOST_ROTATION ) * dt
        yaw = yaw + math.Clamp( yawRate * share, -MOST_ROTATION, MOST_ROTATION ) * dt
    end
    return pitch + snapPitch, yaw + snapYaw
end

-- Classic ---------------------------------------------------------------------------------------------------------

local function skill() return math.Clamp( GetGlobalInt( "ConSuiteSkill", NORMAL ), EASY, HARD ) end

-- Prefers what is level with the crosshair, and near over far.
local function findLock( ply, ang )
    local eye, forward, right, up = ply:EyePos(), ang:Forward(), ang:Right(), ang:Up()
    local range = math.min( LOCK_RANGE, limits.range:GetFloat() )
    local cone = LOCK_CONE * LOCK_CONE_SCALE[skill()] * limits.cone:GetFloat()
    local found = {}
    eachTarget( ply, function( entity )
        local direction = entity:WorldSpaceCenter() - eye
        local distance = direction:Length()
        if distance > range then return end
        direction:Normalize()
        if direction:Dot( forward ) <= 0 then return end
        local score = math.abs( direction:Dot( right ) ) + math.abs( direction:Dot( up ) ) * 0.5
        score = score * ( 1 + 0.2 * distance / LOCK_RANGE )
        if score <= cone then table.insert( found, { entity = entity, score = score } ) end
    end )
    -- A target under the crosshair counts at any size.
    local hit = util.TraceLine( { start = eye, endpos = eye + forward * range, filter = ply, mask = MASK_SHOT } ).Entity
    if isTarget( ply, hit ) then return hit end
    local best = firstVisible( ply, eye, found )
    return best and best.entity
end

-- The rest of the turn is kept relative to the target, so it takes the same time when either of them moves.
local function turnToLock( ang, toPitch, toYaw, dt )
    local step = LOCK_SPEED * dt
    yawLeft = math.Approach( yawLeft or math.AngleDifference( ang.y, toYaw ), 0, step )
    local pitch = toPitch - ang.p
    if yawLeft == 0 and math.abs( pitch ) <= step then turning = false end
    return math.Clamp( pitch, -step, step ), math.AngleDifference( toYaw + yawLeft, ang.y )
end

local function classic( ply, ang, pitch, yaw, dt )
    if not locked then return pitch, yaw end
    if not isTarget( ply, locked ) then
        locked = nil
        return pitch, yaw
    end
    local eye = ply:EyePos()
    if locked:IsPlayer() then
        if isVisible( ply, eye, locked ) then
            lastSeen = RealTime()
        elseif RealTime() - lastSeen > LOCK_LOST then
            locked = nil
            return pitch, yaw
        end
    end

    if tracked ~= locked then return pitch, yaw end -- until the next frame is drawn
    local center
    eye, center = drawnPositions( ply )
    local toPitch, toYaw = anglesTo( eye, center )
    if skill() ~= EASY then
        local mins, maxs = locked:WorldSpaceAABB()
        local half = ( maxs.z - mins.z ) / 2
        local top = anglesTo( eye, Vector( center.x, center.y, center.z + half ) )
        local bottom = anglesTo( eye, Vector( center.x, center.y, center.z - half ) )
        toPitch = math.Clamp( ang.p + pitch, top, bottom )
    end
    if turning then return turnToLock( ang, toPitch, toYaw, dt ) end
    return toPitch - ang.p, math.AngleDifference( toYaw, ang.y )
end

-- -----------------------------------------------------------------------------------------------------------------

-- The mode in use, or 0. The second value is the weapon.
local function activeMode( ply )
    local mode = vars.aimassist:GetInt()
    if mode == 0 or not game.SinglePlayer() and mode > limits.mode:GetInt() then return 0 end
    if not ConSuite.UsingPad or not vars.enabled:GetBool() or not ply:Alive() or ply:InVehicle() then return 0 end
    local weapon = ply:GetActiveWeapon()
    if not IsValid( weapon ) or TOOLS[weapon:GetClass()] or hasOwnAssist( weapon ) then return 0 end
    return mode, weapon
end

-- Takes and returns the step of this command in degrees.
function ConSuite.AimAssist( ply, ang, pitch, yaw, state, dt )
    local mode, weapon = activeMode( ply )
    if mode ~= CLASSIC then locked = nil end
    if mode ~= MODERN then
        resetModern()
        wasAiming = false
    end
    if mode == MODERN then return modern( ply, weapon, ang, pitch, yaw, state, dt ) end
    if mode == CLASSIC then return classic( ply, ang, pitch, yaw, dt ) end
    return pitch, yaw
end

function ConSuite.CanLockOn() return activeMode( LocalPlayer() ) == CLASSIC end

function ConSuite.ToggleLock()
    if locked then
        locked = nil
        return
    end
    local ply = LocalPlayer()
    locked, lastSeen = findLock( ply, ply:EyeAngles() ) or nil, RealTime()
    turning, yawLeft = true, nil
end

-- Corners around the locked target.
hook.Add( "HUDPaint", "ConSuite.LockOn", function()
    if not IsValid( locked ) or activeMode( LocalPlayer() ) ~= CLASSIC then return end
    local mins, maxs = locked:WorldSpaceAABB()
    local left, right, top, bottom = math.huge, -math.huge, math.huge, -math.huge
    for corner = 0, 7 do
        local pos = Vector( ( bit.band( corner, 1 ) == 0 and mins or maxs ).x, ( bit.band( corner, 2 ) == 0 and mins or maxs ).y,
            ( bit.band( corner, 4 ) == 0 and mins or maxs ).z ):ToScreen()
        if not pos.visible then return end
        left, right = math.min( left, pos.x ), math.max( right, pos.x )
        top, bottom = math.min( top, pos.y ), math.max( bottom, pos.y )
    end
    local thick = math.max( ConSuite.Style.px( 2 ), 1 )
    local length = math.Clamp( math.min( right - left, bottom - top ) / 4, ConSuite.Style.px( 6 ), ConSuite.Style.px( 24 ) )
    surface.SetDrawColor( MARKER )
    for _, x in ipairs( { left, right } ) do
        for _, y in ipairs( { top, bottom } ) do
            surface.DrawRect( x == left and x or x - length, y == top and y or y - thick, length, thick )
            surface.DrawRect( x == left and x or x - thick, y == top and y or y - length, thick, length )
        end
    end
end )
