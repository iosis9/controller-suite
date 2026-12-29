-- Explosions and energy ball hits, taken from their sounds. Most explosion sounds are played by client effects. Energy
-- ball sounds are played by the server, and clients get no hook call for those, so the server forwards them.
-- What the gravity gun does is known to the server only, too.

local MERGE_TIME = 0.1       -- one event can arrive from both sides
local PICKED_UP, FAILED, HOLDS = 1, 2, 3 -- gravity gun
local HOLD_INTERVAL = 0.05
local HOLD_RAMP = 1          -- seconds until the holding loop is at full strength, as in the game

-- The first match counts. Ball sounds have to come before the general one. range: units.
local KINDS = {
    { effect = "ball_explosion", range = 2000, names = { "combineball.explosion", "energy_sing_explosion", "combineball_episodic.explosion" } },
    { effect = "ball_bounce", range = 1000, names = { "combineball.impact", "energy_bounce", "combineball_episodic.impact" } },
    { effect = "ball_kill", range = 1000, names = { "combineball.killimpact" } },
    { effect = "explosion", range = 2000, names = { "expl" } },
}

local function classify( data )
    local name = ( ( data.OriginalSoundName or "" ) .. " " .. ( data.SoundName or "" ) ):lower()
    if name:find( "flechette", 1, true ) then return end -- small, in sh_npcsounds.lua
    for index, kind in ipairs( KINDS ) do
        for _, part in ipairs( kind.names ) do
            if name:find( part, 1, true ) then return index end
        end
    end
end

local function soundPos( data )
    if data.Pos then return data.Pos end
    if IsValid( data.Entity ) then return data.Entity:WorldSpaceCenter() end
end

if SERVER then
    util.AddNetworkString( "consuite_gravity" )
    local function sendGravity( ply, event )
        net.Start( "consuite_gravity", true )
        net.WriteUInt( event, 2 )
        net.Send( ply )
    end

    util.AddNetworkString( "consuite_explosion" )
    hook.Add( "EntityEmitSound", "ConSuite.Explosions", function( data )
        if IsValid( data.Entity ) and data.Entity:IsPlayer() and data.SoundName:find( "physcannon_tooheavy", 1, true ) then sendGravity( data.Entity, FAILED ) end
        local index = classify( data )
        local pos = index and soundPos( data )
        if not pos then return end
        local range = KINDS[index].range
        local near = RecipientFilter()
        for _, ply in player.Iterator() do
            if ply:GetPos():DistToSqr( pos ) < range * range then near:AddPlayer( ply ) end
        end
        if near:GetCount() == 0 then return end
        net.Start( "consuite_explosion", true )
        net.WriteUInt( index, 4 )
        net.WriteVector( pos )
        net.Send( near )
    end )

    local holding = {}           -- [player] = time of the last message
    hook.Add( "Tick", "ConSuite.Pickup", function()
        for _, ply in player.Iterator() do
            local weapon = ply:GetActiveWeapon()
            if IsValid( weapon ) and weapon:GetClass() == "weapon_physcannon" and weapon:GetInternalVariable( "m_bActive" ) then
                if not holding[ply] then
                    sendGravity( ply, PICKED_UP )
                    holding[ply] = CurTime()
                elseif CurTime() - holding[ply] >= HOLD_INTERVAL then
                    sendGravity( ply, HOLDS )
                    holding[ply] = CurTime()
                end
            else
                holding[ply] = nil
            end
        end
    end )
    return
end

local lastTime = {}
local function play( index, pos )
    local kind = KINDS[index]
    if not kind or not IsValid( LocalPlayer() ) then return end
    local share = 1 - EyePos():Distance( pos ) / kind.range
    if share <= 0 or RealTime() - ( lastTime[index] or 0 ) < MERGE_TIME then return end
    lastTime[index] = RealTime()
    ConSuite.PlayEffect( kind.effect, share, pos )
end

hook.Add( "EntityEmitSound", "ConSuite.Explosions", function( data )
    local index = classify( data )
    local pos = index and soundPos( data )
    if pos then play( index, pos ) end
end )
net.Receive( "consuite_explosion", function()
    local index = net.ReadUInt( 4 )
    play( index, net.ReadVector() )
end )

local heldSince = 0
net.Receive( "consuite_gravity", function()
    local event = net.ReadUInt( 2 )
    if event == PICKED_UP then
        heldSince = RealTime()
        ConSuite.PlayEffect( "gravity_pickup", nil, nil, ConSuite.TriggerForAction( "attack2" ) )
    elseif event == FAILED then
        ConSuite.PlayEffect( "gravity_fail" )
    else
        local level = math.min( ( RealTime() - heldSince ) / HOLD_RAMP, 1 )
        ConSuite.HoldPhysics( "gravity", "weapons/physcannon/hold_loop.wav", level, EyePos(), "gravity_hold", true )
    end
end )
