-- Simulated pad and helpers. run.sh puts this in front of tests that end with start( run ).
if SERVER then
    -- ply:KeyDown is not updated on a singleplayer client, so the server reports its view.
    hook.Add( "StartCommand", "consuite_test", function( ply, cmd ) ply:SetNW2Int( "consuite_test_keys", cmd:GetButtons() ) end )
    -- consuite_test_boom <kind> <distance>: an explosion in front of the player.
    concommand.Add( "consuite_test_boom", function( ply, _, args )
        ply:GodEnable()
        local flat = Angle( 0, ply:EyeAngles().y, 0 ):Forward()
        local ent = ents.Create( args[1] )
        if args[1] == "prop_physics" then ent:SetModel( "models/props_c17/oildrum001_explosive.mdl" ) end
        if args[1] == "env_explosion" then ent:SetKeyValue( "iMagnitude", "10" ) end
        ent:SetPos( ply:GetPos() + flat * tonumber( args[2] ) + Vector( 0, 0, 30 ) )
        ent:Spawn()
        if args[1] == "env_explosion" then ent:Fire( "Explode" )
        elseif args[1] == "npc_grenade_frag" then ent:Fire( "SetTimer", "0.1" )
        else timer.Simple( 0.2, function() if IsValid( ent ) then ent:TakeDamage( 1000, ply, ply ) end end ) end
    end )
    concommand.Add( "consuite_test_arm", function( ply )
        ply:GodEnable()
        for _, class in ipairs( { "pistol", "357", "smg1", "ar2", "shotgun", "crossbow", "rpg", "frag", "crowbar", "stunstick", "physcannon", "slam", "bugbait" } ) do ply:Give( "weapon_" .. class ) end
        for _, ammo in ipairs( { "Pistol", "357", "SMG1", "SMG1_Grenade", "AR2", "AR2AltFire", "Buckshot", "XBowBolt", "RPG_Round", "Grenade", "slam" } ) do ply:SetAmmo( 20, ammo ) end
    end )
    -- Puts a crate in front of the player and reports whether it is frozen.
    concommand.Add( "consuite_test_prop", function( ply )
        local prop = ents.Create( "prop_physics" )
        prop:SetModel( "models/props_junk/wood_crate001a.mdl" )
        prop:SetPos( ply:GetShootPos() + ply:GetAimVector() * 150 )
        prop:Spawn()
        prop:GetPhysicsObject():EnableMotion( false ) -- the physgun releases it on pickup
        ply:SetNW2Entity( "consuite_test_prop", prop )
        hook.Add( "Tick", "consuite_test_prop", function()
            if IsValid( prop ) then prop:SetNW2Bool( "consuite_test_moves", prop:GetPhysicsObject():IsMotionEnabled() ) end
        end )
    end )
    return
end

local OUT = "consuite_test.txt"
file.Write( OUT, "" )
local function log( ... )
    local t = { ... }
    for i = 1, select( "#", ... ) do t[i] = tostring( t[i] ) end
    file.Append( OUT, table.concat( t, " " ) .. "\n" )
end
hook.Add( "OnLuaError", "consuite_test", function( err ) log( "LUA ERROR", err ) end )

local wait = coroutine.yield
local failures = 0
local function check( name, ok, detail )
    if not ok then failures = failures + 1 end
    log( ok and "PASS" or "FAIL", name, detail or "", system.HasFocus() and "" or "(window not focused, pad input is off)" )
end
local function near( name, value, want, tolerance )
    check( name, math.abs( value - want ) <= tolerance, ( "%.1f, expected %.1f +-%.1f" ):format( value, want, tolerance ) )
end

local fingers = { {}, {} } -- { down, x, y }, positions 0..1
local pad = { lx = 0, ly = 0, rx = 0, ry = 0, lt = 0, rt = 0, buttons = 0 }
local function simulate()
    consuite.Poll = function() return 1 end
    consuite.GetPads = function() return { { slot = 1, name = "Simulated", type = "xbox360", transport = "wired", steam_virtual = false, touchpads = 1, trigger_rumble = false } } end
    consuite.GetTouch = function( _, i ) local f = fingers[i + 1] return f.down or false, f.x or 0, f.y or 0 end
    consuite.GetState = function( _, out ) for k, v in pairs( pad ) do out[k] = v end return true end
end
local bits = {}
local function set( id, down )
    if id == "touch" then pad.buttons = down and bit.bor( pad.buttons, bit.lshift( 1, 20 ) ) or bit.band( pad.buttons, bit.bnot( bit.lshift( 1, 20 ) ) ) return end
    if id == "lt" or id == "rt" then pad[id] = down and 1 or 0 return end
    pad.buttons = down and bit.bor( pad.buttons, bits[id] ) or bit.band( pad.buttons, bit.bnot( bits[id] ) )
end
local function tap( id, time ) set( id, true ) wait( time or 0.1 ) set( id, false ) wait( 0.1 ) end

local function serverKey( key ) return bit.band( LocalPlayer():GetNW2Int( "consuite_test_keys", 0 ), key ) ~= 0 end

-- faces the direction with the most free space
local function faceOpen()
    local ply, best, yaw = LocalPlayer(), 0, 0
    for a = 0, 345, 15 do
        local start = ply:GetPos() + Vector( 0, 0, 40 )
        local tr = util.TraceHull( { start = start, endpos = start + Angle( 0, a, 0 ):Forward() * 4000, mins = Vector( -16, -16, -16 ), maxs = Vector( 16, 16, 16 ), filter = ply } )
        if tr.Fraction > best then best, yaw = tr.Fraction, a end
    end
    ply:SetEyeAngles( Angle( 0, yaw, 0 ) )
    wait( 0.05 )
end
local function begin()
    log( "singleplayer", game.SinglePlayer(), "module", consuite ~= nil and consuite.ready, "status", ConSuite.StatusText() )
    if not consuite then return false end
    for _, b in ipairs( ConSuite.Buttons ) do bits[b.id] = bit.lshift( 1, b.bit ) end
    ConSuite.ApplyPreset( "default" )
    simulate()
    wait( 1.2 )
    log( "focus", system.HasFocus(), "menu", ConSuite.InMenu(), "cursor", vgui.CursorVisible() )
    return true
end

local function start( run )
    hook.Add( "InitPostEntity", "consuite_test", function()
        local co, wake = coroutine.create( function() wait( 3 ) run() end ), 0
        hook.Add( "DrawOverlay", "consuite_test_run", function()
            if SysTime() < wake then return end
            local ok, delay = coroutine.resume( co )
            if not ok then log( "TEST ERROR", delay ) end
            if coroutine.status( co ) == "dead" then
                log( "DONE" )
                hook.Remove( "DrawOverlay", "consuite_test_run" )
                return
            end
            wake = SysTime() + ( delay or 0 )
        end )
    end )
end

