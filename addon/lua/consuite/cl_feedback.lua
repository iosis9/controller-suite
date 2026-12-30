-- ConSuite.PlayEffect( name, scale, pos, trigger ) starts an effect, as audio haptics or as rumble. Rumble also
-- stands in while the audio device is missing. With rumble, the strongest effect playing sets each motor.
-- `trigger` is "lt", "rt" or "both": also pulse that trigger's impulse motor on an Xbox pad.

local SEND_INTERVAL = 0.025
local SEND_LENGTH = 150      -- ms; the motors stop by themselves if updates stop, as in a paused game
local FULL_SHARE = 0.4       -- share of an effect spent at full strength before it fades

-- low: heavy motor, high: light motor, 0..1. time: seconds. sharp: ends without fading.
ConSuite.Effects = {
    throw = { low = 0.06, high = 0.15, time = 0.05 },
    swing = { low = 0.06, high = 0.15, time = 0.07 },
    light = { low = 0.12, high = 0.25, time = 0.09 },
    pistol = { low = 0.2, high = 0.5, time = 0.1 },
    magnum = { low = 0.85, high = 0.7, time = 0.22 },
    smg = { low = 0.25, high = 0.45, time = 0.08 },
    rifle = { low = 0.4, high = 0.55, time = 0.09 },
    shotgun = { low = 0.75, high = 0.6, time = 0.2 },
    shotgun_double = { low = 1, high = 0.9, time = 0.3 },
    crossbow = { low = 0.5, high = 0.5, time = 0.16 },
    launcher = { low = 0.7, high = 0.45, time = 0.25 },
    rocket = { low = 0.45, high = 0.35, time = 0.16 },
    energy_ball = { low = 0.95, high = 0.6, time = 0.35 },
    melee_hit = { low = 0.45, high = 0.5, time = 0.13 },
    stun_hit = { low = 0.35, high = 0.85, time = 0.18 },
    gravity_gun = { low = 0.7, high = 0.6, time = 0.2 },
    gravity_pickup = { low = 0.4, high = 0.35, time = 0.15 },
    gravity_fail = { low = 0.4, high = 0.3, time = 0.25 },
    gravity_hold = { low = 0.08, high = 0.05, time = 0.12 },
    handling = { low = 0, high = 0.45, time = 0.04, sharp = true },
    explosion = { low = 1, high = 0.7, time = 0.6 },
    ball_explosion = { low = 0.9, high = 0.65, time = 0.45 },
    ball_bounce = { low = 0.35, high = 0.5, time = 0.12 },
    ball_kill = { low = 0.6, high = 0.6, time = 0.3 },
    engine = { low = 0.2, high = 0.1, time = 0.12 },
    gun = { low = 0.3, high = 0.4, time = 0.08 },
    cannon = { low = 1, high = 0.7, time = 0.6 },
    charge = { low = 0.15, high = 0.3, time = 0.8 },
    burst = { low = 0.5, high = 0.5, time = 0.2 },
    step = { low = 0.3, high = 0.15, time = 0.1 },
    step_heavy = { low = 0.6, high = 0.3, time = 0.18 },
    hit = { low = 0.6, high = 0.5, time = 0.16 },
    hit_heavy = { low = 1, high = 0.8, time = 0.35 },
    wet = { low = 0.4, high = 0.3, time = 0.2 },
    servo_heavy = { low = 0.15, high = 0.2, time = 0.25 },
    tick = { low = 0, high = 0.2, time = 0.12 },
    signal = { low = 0, high = 0.3, time = 0.12 },
    pickup = { low = 0.1, high = 0.35, time = 0.09 },
    flashlight = { low = 0.05, high = 0.3, time = 0.05 },
}

local playing = {}
local nextSend, sending = 0, false

function ConSuite.PlayEffect( name, scale, pos, trigger )
    if not ConSuite.FeedbackWanted() or not name or ConSuite.cvars.feedback:GetInt() == 0 then return end
    -- Never both: rumble commands take the actuators away from the audio.
    if ConSuite.HapticsActive() then return ConSuite.PlayHaptic( name, scale, pos ) end
    local effect = ConSuite.Effects[name]
    if not effect then return end
    if trigger and ConSuite.PulseTrigger then
        ConSuite.PulseTrigger( trigger, math.max( effect.low, effect.high ) * math.Clamp( scale or 1, 0, 1 ), math.max( effect.time, 0.12 ), true )
    end
    table.insert( playing, { effect = effect, scale = math.Clamp( scale or 1, 0, 1 ), start = RealTime() } )
    nextSend = 0
end

-- For events that use the sound that was played. level: 0..1. rumble: whether it is felt without audio haptics, too.
function ConSuite.PlayPhysics( kind, path, level, pos, rumble )
    if ConSuite.HapticsActive() then
        ConSuite.PlaySoundHaptic( path, kind, level, 0, 0, pos )
    elseif rumble then
        ConSuite.PlayEffect( kind, level )
    end
end

-- Called again and again while something goes on. key: tells the sources apart. kind: scraping and rolling without it.
function ConSuite.HoldPhysics( key, path, level, pos, kind, rumble )
    kind = kind or "scrape"
    if ConSuite.HapticsActive() then
        ConSuite.HoldSoundHaptic( key, path, kind, level, pos )
    elseif rumble then
        ConSuite.PlayEffect( kind, level )
    end
end

local function mix()
    local low, high, now = 0, 0, RealTime()
    for i = #playing, 1, -1 do
        local item = playing[i]
        local progress = ( now - item.start ) / item.effect.time
        if progress >= 1 then
            table.remove( playing, i )
        elseif progress >= 0 then
            local level = item.scale * ( item.effect.sharp and 1 or math.min( ( 1 - progress ) / ( 1 - FULL_SHARE ), 1 ) )
            low = math.max( low, item.effect.low * level )
            high = math.max( high, item.effect.high * level )
        end
    end
    local strength = ConSuite.cvars.rumble:GetFloat()
    return low * strength, high * strength
end

local function updateRumble()
    if #playing == 0 and not sending or RealTime() < nextSend then return end
    nextSend = RealTime() + SEND_INTERVAL
    local pad = ConSuite.GetPad()
    if ConSuite.HapticsActive() or ConSuite.cvars.feedback:GetInt() == 0 then playing = {} end
    if not pad or not ConSuite.cvars.enabled:GetBool() then
        playing, sending = {}, false
        return
    end
    local low, high = mix()
    sending = #playing > 0
    consuite.Rumble( pad.slot, low, high, sending and SEND_LENGTH or 0 )
end

-- HL2 weapons are engine code without a usable fire hook, so shots are read from the ammo they use,
-- and melee from the view model's animation.
-- fire: clip or, without a clip, reserve ammo went down. double: the clip lost two at once. alt: secondary ammo went down.
local WEAPONS = {
    weapon_pistol = { fire = "pistol" },
    weapon_357 = { fire = "magnum" },
    weapon_smg1 = { fire = "smg", alt = "launcher" },
    weapon_ar2 = { fire = "rifle", alt = "energy_ball" },
    weapon_shotgun = { fire = "shotgun", double = "shotgun_double" },
    weapon_crossbow = { fire = "crossbow" },
    weapon_rpg = { fire = "rocket" },
    weapon_frag = { fire = "throw" },
    weapon_slam = { fire = "throw", alt = "throw" },
    weapon_crowbar = { hit = "melee_hit", miss = "swing" },
    weapon_stunstick = { hit = "stun_hit", miss = "swing" },
    weapon_physcannon = { shoot = "gravity_gun" }, -- grabbing: sh_explosions.lua
    weapon_bugbait = { shoot = "light", throw = "light" },
}

local ACTIVITIES = {}
for kind, names in pairs( {
    hit = "ACT_VM_HITCENTER ACT_VM_HITCENTER2 ACT_VM_HITLEFT ACT_VM_HITLEFT2 ACT_VM_HITRIGHT ACT_VM_HITRIGHT2 ACT_VM_HITKILL",
    miss = "ACT_VM_MISSCENTER ACT_VM_MISSCENTER2 ACT_VM_MISSLEFT ACT_VM_MISSLEFT2 ACT_VM_MISSRIGHT ACT_VM_MISSRIGHT2 ACT_VM_SWINGMISS",
    shoot = "ACT_VM_PRIMARYATTACK ACT_VM_SECONDARYATTACK",
    throw = "ACT_VM_THROW",
} ) do
    for _, name in ipairs( string.Explode( " ", names ) ) do
        if _G[name] then ACTIVITIES[_G[name]] = kind end
    end
end

-- Weapons with one round loaded refill at once, so the count alone can miss a shot. Their fire animation counts too,
-- and whichever comes first blocks the other. The RPG has no clip but works the same way.
local ONE_ROUND_LOCKOUT = 0.3
local lastOneRound = 0

local function isOneRound( weapon )
    return weapon:GetMaxClip1() == 1 or weapon:GetClass() == "weapon_rpg"
end

local function actionTrigger( action )
    local function bound( id )
        return GetConVar( "consuite_tap_" .. id ):GetString() == action
            or GetConVar( "consuite_hold_" .. id ):GetString() == action
    end
    local left, right = bound( "lt" ), bound( "rt" )
    if left and right then return "both" end
    if left then return "lt" end
    if right then return "rt" end
end

ConSuite.TriggerForAction = actionTrigger

local function heldTrigger()
    local state = ConSuite.Update()
    local left = bit.band( state.buttons, ConSuite.ButtonBits.lt ) ~= 0
    local right = bit.band( state.buttons, ConSuite.ButtonBits.rt ) ~= 0
    if left and right then return "both" end
    if left then return "lt" end
    if right then return "rt" end
end

local function fireOneRound( effects, trigger )
    if RealTime() - lastOneRound < ONE_ROUND_LOCKOUT then return end
    lastOneRound = RealTime()
    ConSuite.PlayEffect( effects.fire, nil, nil, trigger )
    ConSuite.KickTrigger( trigger )
end

-- Reload sounds by view model activity: share of the animation at which each starts, sound script name.
-- The 357, AR2 and crossbow times are the sound events in their models.
local RELOADS = {
    weapon_pistol = { ACT_VM_RELOAD = { { 0, "Weapon_Pistol.Reload" } } },
    weapon_smg1 = { ACT_VM_RELOAD = { { 0, "Weapon_SMG1.Reload" } } },
    weapon_ar2 = { ACT_VM_RELOAD = { { 0.02, "Weapon_AR2.Reload_Rotate" }, { 0.4, "Weapon_AR2.Reload_Push" } } },
    weapon_357 = { ACT_VM_RELOAD = {
        { 0.25, "Weapon_357.OpenLoader" }, { 0.35, "Weapon_357.RemoveLoader" },
        { 0.61, "Weapon_357.ReplaceLoader" }, { 0.84, "Weapon_357.Spin" },
    } },
    weapon_shotgun = {
        ACT_VM_RELOAD = { { 0, "Weapon_Shotgun.Reload" } },
        ACT_SHOTGUN_PUMP = { { 0, "Weapon_Shotgun.Special1" } },
    },
    -- Weapon_Crossbow.Reload is left out: it peaks 0.4 s after the shot and feels like a second one.
    weapon_crossbow = { ACT_VM_RELOAD = { { 0.51, "Weapon_Crossbow.BoltElectrify" } } },
}

-- With rumble, the clicks in those sounds: seconds after the start, strength.
local PULSES = {
    ["Weapon_Pistol.Reload"] = { { 0.17, 0.9 }, { 0.48, 1 }, { 0.82, 1 } },
    ["Weapon_SMG1.Reload"] = { { 0.24, 0.4 }, { 0.79, 1 } },
    ["Weapon_AR2.Reload_Rotate"] = { { 0.02, 1 }, { 0.27, 0.6 } },
    ["Weapon_AR2.Reload_Push"] = { { 0.04, 1 } },
    ["Weapon_357.OpenLoader"] = { { 0.3, 1 } },
    ["Weapon_357.RemoveLoader"] = { { 0.2, 1 } },
    ["Weapon_357.ReplaceLoader"] = { { 0, 1 }, { 0.46, 1 } },
    ["Weapon_357.Spin"] = { { 0, 0.8 } },
    ["Weapon_Shotgun.Reload"] = { { 0.05, 0.8 } },
    ["Weapon_Shotgun.Special1"] = { { 0.14, 1 }, { 0.45, 0.7 } },
    ["Weapon_Crossbow.BoltElectrify"] = { { 0, 0.6 } },
}

local function playReload( name )
    if ConSuite.HapticsActive() then ConSuite.PlayEffect( name ) return end
    if not ConSuite.FeedbackWanted() or ConSuite.cvars.feedback:GetInt() == 0 then return end
    for _, pulse in ipairs( PULSES[name] ) do
        table.insert( playing, { effect = ConSuite.Effects.handling, scale = pulse[2], start = RealTime() + pulse[1], reload = true } )
    end
end

local function stopReload()
    if consuite.AdjustClip then ConSuite.StopReloadHaptic() end
    for i = #playing, 1, -1 do
        if playing[i].reload then table.remove( playing, i ) end
    end
end

local reload, reloadStep

local function startReload( weapon, activity )
    reload, reloadStep = nil, 1
    for name, steps in pairs( RELOADS[weapon:GetClass()] or {} ) do
        if _G[name] == activity then reload = steps end
    end
end

local function updateReload( cycle )
    while reload and reload[reloadStep] and cycle >= reload[reloadStep][1] do
        playReload( reload[reloadStep][2] )
        reloadStep = reloadStep + 1
    end
end

local last = {}

local function readAmmo( ply, weapon )
    local primary, secondary = weapon:GetPrimaryAmmoType(), weapon:GetSecondaryAmmoType()
    local clip = weapon:Clip1()
    if clip < 0 then clip = primary >= 0 and ply:GetAmmoCount( primary ) or 0 end
    return clip, secondary >= 0 and ply:GetAmmoCount( secondary ) or 0
end

local function watchWeapon()
    local ply = LocalPlayer()
    local weapon = ply:GetActiveWeapon()
    local effects = IsValid( weapon ) and ply:Alive() and WEAPONS[weapon:GetClass()]
    if last.weapon ~= weapon then
        if reload then stopReload() end
        reload = nil
    end
    if not effects then
        last.weapon = nil
        return
    end

    local ammo, alt = readAmmo( ply, weapon )
    local model = ply:GetViewModel()
    local sequence, cycle = -1, 0
    if IsValid( model ) then sequence, cycle = model:GetSequence(), model:GetCycle() end

    if last.weapon == weapon then
        local used = last.ammo - ammo
        local oneRound = isOneRound( weapon )
        local primary, secondary = actionTrigger( "attack" ), actionTrigger( "attack2" )
        if used > 0 then
            if oneRound then
                fireOneRound( effects, primary )
            else
                local double = used > 1 and effects.double
                local trigger = primary
                if double then trigger = primary and secondary and "both" or primary or secondary end
                ConSuite.PlayEffect( double or effects.fire, nil, nil, trigger )
                ConSuite.KickTrigger( trigger )
            end
        end
        if alt < last.alt then
            ConSuite.PlayEffect( effects.alt, nil, nil, secondary )
            ConSuite.KickTrigger( secondary )
        end
        -- A repeated animation starts over; the cycle also wavers slightly near its end.
        if sequence ~= last.sequence or cycle < last.cycle and cycle < 0.5 then
            local activity = IsValid( model ) and model:GetSequenceActivity( sequence ) or -1
            startReload( weapon, activity )
            local kind = ACTIVITIES[activity]
            local trigger = kind == "shoot" and ( heldTrigger() or primary ) or primary
            if oneRound and kind == "shoot" then
                fireOneRound( effects, trigger )
            elseif kind then
                ConSuite.PlayEffect( effects[kind], nil, nil, trigger )
            end
        end
        updateReload( cycle )
    end
    last.weapon, last.ammo, last.alt, last.sequence, last.cycle = weapon, ammo, alt, sequence, cycle
end

hook.Add( "Think", "ConSuite.Feedback", function()
    if not IsValid( LocalPlayer() ) or not consuite or not consuite.ready then return end
    ConSuite.UpdateHaptics()
    watchWeapon()
    updateRumble()
end )
