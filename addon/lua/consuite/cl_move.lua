-- Writes movement, look and keys into the usercmd.

local OUTER_DEADZONE = 0.95
local FULL_SPEED = 10000          -- the game clamps this to the player's max speed
local DIRECTION_THRESHOLD = 0.35  -- share of full stick that sets IN_FORWARD and the other direction keys
local FORWARD_SLIP = 0.3          -- seconds, clicking the stick can let go of forward
local SPRINT_STOP = 0.3
local MAX_LOOK_STEP = 0.1         -- seconds; limits the turn after a hitch

-- Radial deadzone, rescaled to 0..1, then the response curve. Returns x, y, magnitude.
function ConSuite.ShapeStick( x, y, deadzone, curve )
    local length = math.sqrt( x * x + y * y )
    if length <= deadzone then return 0, 0, 0 end
    local magnitude = math.min( ( length - deadzone ) / math.max( OUTER_DEADZONE - deadzone, 0.01 ), 1 ) ^ curve
    return x / length * magnitude, y / length * magnitude, magnitude
end

-- Same rule the engine applies to the mouse: the weapon's value, or the ratio of current to normal FOV.
local sensitivityFrame, sensitivity = -1, 1
local function lookScale( ply )
    if sensitivityFrame == FrameNumber() then return sensitivity end
    sensitivityFrame = FrameNumber()

    local base = GetConVar( "fov_desired" ):GetFloat()
    local fov = ply:GetFOV()
    local scale = hook.Run( "AdjustMouseSensitivity", -1, fov, base )
    if not scale or scale <= 0 then scale = fov / base end
    sensitivity = scale
    return scale
end

local lastLook = 0
local function look( ply, cmd, state )
    -- CreateMove runs per frame and again per tick, so time is measured between calls.
    local now = SysTime()
    local dt = math.min( now - lastLook, MAX_LOOK_STEP )
    lastLook = now

    if ply:IsFrozen() or ConSuite.IsRotatingProp() then return end
    local x, y = ConSuite.ShapeStick( state.rx, state.ry, ConSuite.cvars.deadzone_right:GetFloat(), ConSuite.cvars.look_curve:GetFloat() )
    if ConSuite.WheelOpen() then x, y = 0, 0 end

    if ConSuite.cvars.invert_y:GetBool() then y = -y end
    local scale = lookScale( ply ) * dt
    local ang = cmd:GetViewAngles()
    local pitch, yaw = ConSuite.AimAssist( ply, ang, y * ConSuite.cvars.sens_y:GetFloat() * scale, -x * ConSuite.cvars.sens_x:GetFloat() * scale, state, dt )
    if pitch == 0 and yaw == 0 then return end
    ang.p = math.Clamp( ang.p + pitch, -89, 89 )
    ang.y = math.NormalizeAngle( ang.y + yaw )
    cmd:SetViewAngles( ang )
end

local lastForward = -1
function ConSuite.MovedForward() return RealTime() - lastForward < FORWARD_SLIP end

local function move( ply, cmd, state )
    local x, y, magnitude = ConSuite.ShapeStick( state.lx, state.ly, ConSuite.cvars.deadzone_left:GetFloat(), ConSuite.cvars.move_curve:GetFloat() )
    if magnitude < SPRINT_STOP then ConSuite.StopSprint() end
    if magnitude == 0 then return 0 end

    local speed = FULL_SPEED
    if magnitude < 1 then speed = ply:GetMaxSpeed() end
    cmd:SetForwardMove( -y * speed )
    cmd:SetSideMove( x * speed )

    local keys = 0
    if y < -DIRECTION_THRESHOLD then
        keys = bit.bor( keys, IN_FORWARD )
        lastForward = RealTime()
    end
    if y > DIRECTION_THRESHOLD then keys = bit.bor( keys, IN_BACK ) end
    if x < -DIRECTION_THRESHOLD then keys = bit.bor( keys, IN_MOVELEFT ) end
    if x > DIRECTION_THRESHOLD then keys = bit.bor( keys, IN_MOVERIGHT ) end
    return keys
end

local actionFrame = -1
local function updateFrame()
    local state = ConSuite.Update()
    local inMenu = ConSuite.InMenu()
    if actionFrame ~= FrameNumber() then
        actionFrame = FrameNumber()
        ConSuite.UpdateActions( state.buttons, inMenu )
        ConSuite.UpdateWheel( state )
        ConSuite.UpdatePhysgun( state.buttons )
        ConSuite.UpdateTools( state.buttons )
        ConSuite.UpdateCursor( state, inMenu )
        ConSuite.UpdateSpawnMenu( state )
        ConSuite.UpdateSettings( state )
        ConSuite.UpdateTriggers( state, inMenu )
    end
    return state, inMenu
end

hook.Add( "CreateMove", "ConSuite.Move", function( cmd )
    local ply = LocalPlayer()
    if not IsValid( ply ) then return end

    local state, inMenu = updateFrame()
    local isRealCommand = cmd:CommandNumber() ~= 0
    local weaponImpulse = isRealCommand and ConSuite.TakeWeaponImpulse() or 0
    if weaponImpulse ~= 0 then cmd:SetImpulse( weaponImpulse ) end
    if inMenu then
        lastLook = SysTime()
        if ConSuite.CanMoveInMenu() then cmd:SetButtons( bit.bor( cmd:GetButtons(), move( ply, cmd, state ) ) ) end
        return
    end

    look( ply, cmd, state )
    local direction = move( ply, cmd, state )

    local keys = bit.bor( direction, ConSuite.GetKeys( isRealCommand ) )
    keys = ConSuite.ApplyShotgun( ply, state, keys, isRealCommand )
    keys = ConSuite.ApplyAkimbo( ply, keys, isRealCommand )
    keys = ConSuite.ApplyPhysgun( cmd, state, keys, isRealCommand )
    if keys ~= 0 then cmd:SetButtons( bit.bor( cmd:GetButtons(), keys ) ) end

    if isRealCommand and weaponImpulse == 0 then
        local impulse = ConSuite.TakeImpulse()
        if impulse ~= 0 then cmd:SetImpulse( impulse ) end
    end
end )

-- Keeps hotplug and menu state current when no commands are being created.
hook.Add( "Think", "ConSuite.Update", function()
    if IsValid( LocalPlayer() ) then updateFrame() end
end )
