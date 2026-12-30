-- Trigger feedback: adaptive triggers of the DualSense and impulse triggers of Xbox pads,
-- by weapon and by the action bound to each trigger.

local OFF, FEEDBACK, WEAPON, VIBRATION = 0, 1, 2, 3

-- Positions are tenths of the trigger's travel, strengths 1-8.
-- click = { start, stop, strength, kick }: resistance that gives way at `stop`; the shot is fired SHOT_AFTER later, and
-- kicks once with that strength.
-- hold = { start, strength }: steady resistance.
-- auto = { start, strength, kick, rate }: resistance that gives way at `stop`, then `rate` kicks per second while firing.
-- rise = { kick, seconds }: the kick an auto effect grows to while firing goes on.
-- buzz: strength of the impulse trigger while an auto effect is pulled, next to the kicks of the shots.
-- ammo = "secondary": for impulse triggers, which are quiet when the gun is empty and stronger as the clip empties.
local SHOT_AFTER = 1.5
local KICK_DELAY = 0.04      -- seconds from the shot to its kick
local KICK_TIME = 0.1        -- seconds
local KICK_RATE = 15         -- per second; KICK_TIME holds one whole kick
local PROFILES = {
    weapon_pistol = { attack = { click = { 2, 3, 3, 4 } } },
    weapon_357 = { attack = { click = { 2, 5, 7, 8 } } },
    weapon_smg1 = { attack = { auto = { 2, 6, 4, 13 }, stop = 4, rise = { 8, ConSuite.FireRamp.smg }, buzz = 2 }, attack2 = { click = { 2, 5, 6, 7 }, ammo = "secondary" } },
    weapon_ar2 = { attack = { auto = { 2, 7, 4, 10 }, stop = 4, rise = { 8, ConSuite.FireRamp.rifle }, buzz = 3 }, attack2 = { click = { 2, 6, 8, 8 }, ammo = "secondary" } },
    weapon_shotgun = { attack = { click = { 2, 4, 6, 7 } }, attack2 = { click = { 2, 5, 8, 8 } } },
    weapon_crossbow = { attack = { click = { 2, 4, 5, 5 } } },
    weapon_rpg = { attack = { click = { 2, 5, 6, 8 } } },
    weapon_physcannon = { attack = { click = { 2, 3, 5 } }, attack2 = { hold = { 1, 3 } } },
}

-- MW Base and ARC9 guns, by the HL2 effect that fits their ammo.
local MWB_CLICKS = {
    pistol = { 2, 3, 3, 4 }, magnum = { 2, 4, 6, 8 }, smg = { 2, 4, 5, 5 }, rifle = { 2, 4, 5, 6 }, shotgun = { 2, 4, 6, 7 },
    crossbow = { 2, 4, 5, 5 }, rocket = { 2, 5, 6, 8 }, launcher = { 2, 5, 6, 7 },
}
-- { strength, first kick, last kick }. The rate and the time between the kicks come from the gun.
local MWB_AUTOS = {
    pistol = { 4, 3, 6 }, smg = { 6, 4, 8 }, rifle = { 7, 4, 8 },
}
local MWB_AUTO = { 6, 6, 8 }
local MWB_RAMP = 2           -- seconds between first and last kick for guns without a magazine
-- Double action: the hammer follows the trigger through the resistance, and the shot comes at its end.
local MWB_STAGED = { click = { 2, 6, 7, 8 }, staged = true }
local HAMMER_CURVE = 1.6     -- 1 moves the hammer evenly with the trigger, more starts slower and ends faster
local SOUND_FROM = 0.95      -- share of the pull after which the gun plays its trigger sound
local STAGE_FROM = 0.05      -- trigger travel into the resistance that starts the pull

local SIDES = { lt = false, rt = true } -- value: the right one
local sent = {}              -- [button id] = effect the pad has now
local points = {}            -- [button id] = { press, release, travel at which a double action gun fires }
local sentSlot
local firingSince = {}       -- [button id] = time
local kicks = {}             -- [button id] = { weapon, start and end time of its kick }

-- Impulse triggers of Xbox One and Series pads: one motor in each trigger, strength 0..1.
-- The motors are kept alive with a duration, so they stop by themselves if updates stop.
local PULSE_REFRESH_MS = 150
local PULSE_INTERVAL = 0.025
local PULSE_MIN, PULSE_MAX = 0.04, 1
local LOW_AMMO_BOOST = 0.6  -- up to +60% motor strength as the clip empties
local CLICK_SHARE = 0.6     -- share of the resistance feel used before the shot kick
local BURST_GAP = 0.35
local pulses = { lt = {}, rt = {} }
local pulseBurst = { lt = { last = 0, start = 0 }, rt = { last = 0, start = 0 } }
local impulseSlot, impulseLeft, impulseRight, nextImpulseSend
local impulseError

local function supportsImpulse( pad )
    return pad ~= nil and consuite ~= nil and consuite.RumbleTriggers ~= nil and pad.trigger_rumble == true
end

-- Trigger travel at which the button counts as pressed and as released, or nil for the usual values.
function ConSuite.TriggerPoints( pad, id )
    if pad.slot == sentSlot and points[id] then return points[id][1], points[id][2] end
end

local function hasAmmo( ply, weapon, kind )
    if kind ~= "secondary" and weapon:Clip1() >= 0 then return weapon:Clip1() > 0 end
    local ammo = kind == "secondary" and weapon:GetSecondaryAmmoType() or weapon:GetPrimaryAmmoType()
    return ammo < 0 or ply:GetAmmoCount( ammo ) > 0
end

local function ammoScale( weapon, effect )
    if not IsValid( weapon ) or ( effect and effect.ammo == "secondary" ) then return 1 end
    local clip, maxClip = weapon:Clip1(), weapon:GetMaxClip1()
    if clip < 0 or maxClip <= 1 then return 1 end
    return 1 + ( 1 - math.Clamp( clip / maxClip, 0, 1 ) ) * LOW_AMMO_BOOST
end

local function profileEffect( weapon, id )
    local profile = IsValid( weapon ) and PROFILES[weapon:GetClass()]
    return profile and profile[GetConVar( "consuite_tap_" .. id ):GetString()]
end

local function strength( value )
    return math.Clamp( math.Round( value * ConSuite.cvars.triggers:GetFloat() ), 1, 8 )
end

-- Rounds in the gun that an attack action fires, whether its trigger is held, and whether it is the right one of a pair.
local function mwbGun( weapon, action )
    if not weapon:IsAkimbo() then return weapon:Clip1(), weapon:HasFlag( "HoldingTrigger" ), false end
    local right = ConSuite.IsRightGun( action )
    return weapon:GetHandClip( right and weapon.AKIMBO_HAND_RIGHT or weapon.AKIMBO_HAND_LEFT ),
        weapon:HasFlag( right and "AkimboRightHeld" or "AkimboLeftHeld" ) and weapon:GetCurrentTask() <= 0, right
end

local function gunState( weapon, action )
    if weapon.ARC9 then return weapon:Clip1(), false, ConSuite.IsArc9Split( weapon ) and ConSuite.IsRightGun( action ) end
    return mwbGun( weapon, action )
end

local function autoEffect( weapon, kind, rpm )
    local auto = MWB_AUTOS[kind] or MWB_AUTO
    local rate = math.Clamp( math.Round( rpm / 60 ), 1, 40 )
    return { auto = { 2, auto[1], auto[2], rate }, stop = 4, rise = { auto[3], ConSuite.GunRamp( weapon ) or MWB_RAMP } }
end

-- Both return the effect and whether the gun is firing.
local function arc9Effect( weapon, kind, action )
    local split = ConSuite.IsArc9Split( weapon )
    if action ~= "attack" and not ( split and action == "attack2" ) or weapon.NotAWeapon or weapon:GetSafe()
        or weapon:GetProcessedValue( "Throwable", true ) or weapon:GetProcessedValue( "PrimaryBash", true ) then return end
    if weapon:GetCurrentFiremode() < 0 then
        return autoEffect( weapon, kind, weapon:GetProcessedValue( "RPM" ) or 600 ),
            ConSuite.IsGunFiring( weapon, split and ConSuite.IsRightGun( action ) ) and weapon:HasAmmoInClip() and not weapon:GetReloading()
    end
    if ConSuite.IsArc9Staged( weapon ) then return MWB_STAGED end
    return { click = MWB_CLICKS[kind] or MWB_CLICKS.rifle }
end

local function mwbEffect( weapon, kind, action )
    local akimbo = weapon:IsAkimbo()
    if action ~= "attack" and not ( akimbo and action == "attack2" ) then return end

    local primary, trigger = weapon.Primary, weapon.Trigger or {}
    if not akimbo and weapon:HasFlag( "UsingUnderbarrel" ) then return { click = MWB_CLICKS.launcher } end
    local clip, held = mwbGun( weapon, action )

    if primary.Automatic then
        return autoEffect( weapon, kind, primary.RPM or 600 ), held and clip ~= 0
    end
    -- Only these guns move their hammer with the trigger.
    if trigger.PressedAnimation and ( trigger.Time or 0 ) > 0 then return MWB_STAGED end
    return { click = MWB_CLICKS[kind] or MWB_CLICKS.rifle }
end

-- Call when a shot was fired. trigger: "lt", "rt", "both" or nil. Only effects with a click have this kick.
function ConSuite.KickTrigger( trigger )
    for id in pairs( SIDES ) do
        if trigger == id or trigger == "both" then
            local start = RealTime() + KICK_DELAY
            kicks[id] = { LocalPlayer():GetActiveWeapon(), start, start + KICK_TIME }
        end
    end
end

-- Returns the mode, its three values, whether the pull is staged and the strength of a kick going on.
local function chooseEffect( ply, id, state, inMenu )
    -- Kept only while firing goes on, so an empty clip, a reload or another weapon starts the kicks over.
    local since = firingSince[id]
    firingSince[id] = nil
    if inMenu or not ConSuite.UsingPad or not ConSuite.cvars.enabled:GetBool() or ConSuite.cvars.triggers:GetFloat() <= 0
        or not system.HasFocus() or not ply:Alive() or ply:InVehicle() or ConSuite.WheelOpen() then return OFF end
    local weapon = ply:GetActiveWeapon()
    if not IsValid( weapon ) then return OFF end
    local action = GetConVar( "consuite_tap_" .. id ):GetString()
    local profile, kind, isArc9 = PROFILES[weapon:GetClass()], ConSuite.GunEffect( weapon )
    if kind and ( isArc9 and weapon:GetInspecting() or not isArc9 and weapon:HasFlag( "Inspecting" ) ) then return OFF end
    local effect, firing
    if kind then
        effect, firing = ( isArc9 and arc9Effect or mwbEffect )( weapon, kind, action )
    elseif profile and profile[action] then
        effect = profile[action]
        -- The next shot is far off only while reloading or drawing.
        firing = weapon:Clip1() ~= 0 and weapon:GetNextPrimaryFire() - CurTime() < 0.3
    end
    if not effect then return OFF end

    if effect.click then
        local start, stop, resistance, force = unpack( effect.click )
        local kick = kicks[id]
        local kicking = kick and force and kick[1] == weapon and RealTime() >= kick[2] and RealTime() < kick[3]
        return WEAPON, start, stop, strength( resistance ), effect.staged, kicking and strength( force ) or nil
    end
    if effect.hold then return FEEDBACK, effect.hold[1], strength( effect.hold[2] ), 0 end
    local auto = effect.auto
    if firing and bit.band( state.buttons, ConSuite.ButtonBits[id] ) ~= 0 then
        firingSince[id] = since or RealTime()
        local kick, rise = auto[3], effect.rise
        if rise then kick = kick + ( rise[1] - kick ) * math.min( ( RealTime() - firingSince[id] ) / rise[2], 1 ) end
        return VIBRATION, auto[1], strength( kick ), auto[4]
    end
    return WEAPON, auto[1], effect.stop, strength( auto[2] )
end

-- A kick takes the place of the resistance for a moment. The trigger points stay.
local function send( slot, id, mode, a, b, c, staged, kick )
    a, b, c = a or 0, b or 0, c or 0
    local key = mode .. " " .. a .. " " .. b .. " " .. c .. ( staged and " staged" or "" ) .. ( kick and " kick " .. kick or "" )
    if sent[id] == key then return end
    sent[id] = key
    local ok
    if kick then
        ok = consuite.SetTrigger( slot, SIDES[id], VIBRATION, a, kick, KICK_RATE )
    else
        ok = consuite.SetTrigger( slot, SIDES[id], mode, a, b, c )
    end
    -- The shot comes after the resistance has given way, and the next one needs the trigger back at its start.
    points[id] = nil
    if not ok or mode ~= WEAPON then return end
    local shot = ( b + SHOT_AFTER ) / 10
    points[id] = staged and { a / 10 + STAGE_FROM, a / 10, shot } or { shot, a / 10 }
end

local broken = {}            -- [button id] = true from the shot of a double action gun until its trigger is let go
local posed = {}             -- [button id] = { viewmodel, sequence name } whose hammer follows the trigger

-- MW Base moves the hammer in an animation that runs on by itself. Here its position comes from the trigger instead.
local function poseHammer( weapon, id, right, share, dry )
    local model = weapon:IsAkimbo() and not right and weapon:GetViewModelLeft() or weapon:GetViewModel()
    if not IsValid( model ) then return end
    local name = weapon:GetTranslatedAnimIndex( weapon.Trigger.PressedAnimation )
    local animation = weapon:GetAnimation( name )
    -- Most guns do not move their hammer when empty.
    if dry and model.m_LastSequenceIndex ~= name then model:PlayAnimation( name, true ) end
    local length = model:SequenceDuration( model:GetSequence() )
    if model.m_LastSequenceIndex ~= name or not animation or length <= 0 then return end
    -- Where the animation is when the gun would fire. At its end the model goes back to idle.
    local cocked = math.min( weapon.Trigger.Time * animation.Fps / 30 / length, 0.9 )
    model:SetPlaybackRate( 0 )
    model:SetCycle( cocked * share ^ HAMMER_CURVE )
    posed[id] = { model, name, animation.Fps / 30 }
end

-- ARC9 uses the player's viewmodel, whose cycle the engine sets every frame, so ours is set right before drawing.
-- { weapon, sequence, share (of the pull), speed (cycles per second), cocked (cycle at the shot), from (time the pull went through) }
local arc9Pose

local function poseArc9( weapon, share )
    local model = LocalPlayer():GetViewModel()
    if not IsValid( model ) then return end
    if not weapon:GetPrimedAttack() and not ConSuite.IsArc9Dry( weapon ) then
        arc9Pose = nil
        return
    end
    if not arc9Pose or arc9Pose.weapon ~= weapon or arc9Pose.from then
        local speed = weapon:GetSequenceSpeed()
        if speed <= 0 then return end
        arc9Pose = { weapon = weapon, sequence = model:GetSequence(), speed = speed,
            cocked = math.min( weapon:GetProcessedValue( "TriggerDelayTime" ) * speed, 0.9 ) }
    end
    arc9Pose.share = share
end

-- fired: the pull went through, so the animation carries on from there.
local function releaseArc9( fired )
    if fired and arc9Pose then arc9Pose.from = arc9Pose.from or RealTime() else arc9Pose = nil end
end

hook.Add( "PreDrawViewModels", "ConSuite.Arc9Hammer", function()
    local pose = arc9Pose
    if not pose then return end
    local model = LocalPlayer():GetViewModel()
    local cycle = pose.from and pose.cocked + ( RealTime() - pose.from ) * pose.speed or pose.cocked * pose.share ^ HAMMER_CURVE
    if not IsValid( model ) or not IsValid( pose.weapon ) or LocalPlayer():GetActiveWeapon() ~= pose.weapon
        or model:GetSequence() ~= pose.sequence or cycle >= 1 then
        arc9Pose = nil
        return
    end
    model:SetCycle( cycle )
    model:InvalidateBoneCache()
end )

-- Whether the trigger moves the hammer of this viewmodel now.
function ConSuite.IsHammerPosed( model )
    for _, pose in pairs( posed ) do
        if pose[1] == model then return true end
    end
    return false
end

-- fired: the pull went through, so the animation carries on. Otherwise the hammer goes down again.
local function releaseHammer( id, fired )
    local model, name, rate = unpack( posed[id] or {} )
    posed[id] = nil
    if not IsValid( model ) or model.m_LastSequenceIndex ~= name then return end
    if fired then
        model:SetPlaybackRate( rate )
    elseif IsValid( model:GetOwner() ) then
        model:PlayAnimation( model:GetOwner():GetIdleAnimation(), true )
    end
end

local lightPulls = {}        -- [true for the right gun of a pair] = true
local stagedPulls = {}       -- the same, for any pull that has not reached its shot

-- Whether the trigger of a double action gun is pulled too little for its sound.
function ConSuite.IsLightPull( right ) return lightPulls[right] or false end

function ConSuite.IsStagedPull( right ) return stagedPulls[right] or false end

-- Holds back the shot of double action guns until the trigger is through its resistance.
local function updateStages( state )
    local stage, arc9 = 0, nil
    lightPulls, stagedPulls = {}, {}
    for id in pairs( SIDES ) do
        local shot = points[id] and points[id][3]
        local down = bit.band( state.buttons, ConSuite.ButtonBits[id] ) ~= 0
        if not down then broken[id] = nil elseif shot and state[id] >= shot then broken[id] = true end
        local weapon, clip, held, right
        if shot then
            weapon = LocalPlayer():GetActiveWeapon()
            clip, held, right = gunState( weapon, GetConVar( "consuite_tap_" .. id ):GetString() )
        end
        if shot and down and not broken[id] then
            local share = math.Clamp( ( state[id] - points[id][1] ) / ( shot - points[id][1] ), 0, 1 )
            lightPulls[right], stagedPulls[right] = share < SOUND_FROM, true
            stage = stage + ( lightPulls[right] and 1 or 2 ) * ( right and 3 or 1 )
            if weapon.ARC9 then
                -- A pair shares one viewmodel, which shows the gun whose turn it is.
                if ConSuite.IsArc9Turn( weapon, right ) then
                    arc9 = "pull"
                    poseArc9( weapon, share )
                end
            else
                poseHammer( weapon, id, right, share, clip == 0 and held )
            end
        elseif shot and broken[id] and arc9Pose and ConSuite.IsArc9Turn( weapon, right ) then
            arc9 = arc9 or "fired"
        elseif posed[id] then
            releaseHammer( id, broken[id] )
        end
    end
    if arc9Pose and arc9 ~= "pull" and not arc9Pose.from then releaseArc9( arc9 == "fired" ) end
    ConSuite.SetTriggerStage( stage )
end

local function setSentSlot( slot )
    if slot == sentSlot then return end
    if sentSlot then
        for id in pairs( SIDES ) do consuite.SetTrigger( sentSlot, SIDES[id], OFF, 0, 0, 0 ) end
    end
    sent, points, sentSlot = {}, {}, slot
end

local function shotStrength( id, amount, weapon )
    local effect = profileEffect( weapon, id )
    if not effect then return amount end
    local now = RealTime()
    if effect.click then
        amount = math.max( amount, effect.click[3] / 8 )
    elseif effect.auto then
        local burst = pulseBurst[id]
        if burst.weapon ~= weapon or now - burst.last > BURST_GAP or now < burst.last then
            burst.weapon, burst.start = weapon, now
        end
        burst.last = now
        local kick, rise = effect.auto[3], effect.rise
        if rise then kick = kick + ( rise[1] - kick ) * math.min( ( now - burst.start ) / rise[2], 1 ) end
        amount = math.max( amount, kick / 8 )
    elseif effect.hold then
        amount = math.max( amount, effect.hold[2] / 8 )
    end
    return amount * ammoScale( weapon, effect )
end

-- Queue a trigger motor pulse: side "lt", "rt" or "both"; amount and duration in seconds.
-- With fromShot, use the active weapon's profile and remaining clip.
function ConSuite.PulseTrigger( side, amount, duration, fromShot )
    if not supportsImpulse( ConSuite.GetPad() ) then return end
    if not ConSuite.cvars.enabled:GetBool() or ConSuite.cvars.trigger_rumble:GetFloat() <= 0
        or ConSuite.cvars.feedback:GetInt() == 0 then return end
    amount = math.Clamp( tonumber( amount ) or 0, 0, PULSE_MAX )
    duration = math.Clamp( tonumber( duration ) or 0.12, PULSE_MIN, 1 )
    if amount <= 0 then return end

    local ply = LocalPlayer()
    local weapon = fromShot and IsValid( ply ) and ply:GetActiveWeapon() or nil
    local start = RealTime()
    local function add( id )
        local value = amount
        if fromShot then value = shotStrength( id, value, weapon ) end
        local list = pulses[id]
        list[#list + 1] = { strength = value, start = start, stop = start + duration }
    end
    if side == "both" or side == "lt" or side == "left" then add( "lt" ) end
    if side == "both" or side == "rt" or side == "right" then add( "rt" ) end
end

function ConSuite.ImpulseStatus()
    if not consuite or not consuite.RumbleTriggers then return "Impulse triggers need a newer module." end
    local pad = ConSuite.GetPad()
    if not pad then return "Connect an Xbox One or Series pad." end
    if not supportsImpulse( pad ) then return "This pad has no impulse triggers." end
    if not ConSuite.cvars.enabled:GetBool() then return "Controller input is off." end
    if ConSuite.cvars.trigger_rumble:GetFloat() <= 0 then return "Impulse triggers are off." end
    if impulseError and impulseError ~= "" then return "Impulse trigger error: " .. impulseError end
    return "Impulse triggers ready."
end

local function pulseLevel( list, now )
    local level = 0
    for i = #list, 1, -1 do
        local item = list[i]
        if now >= item.stop then
            table.remove( list, i )
        else
            level = math.max( level, item.strength * ( item.stop - now ) / ( item.stop - item.start ) )
        end
    end
    return level
end

-- Motor feedback that mirrors the adaptive trigger profiles: pre-shot resistance buzz, steady hold, or auto base.
local function profileLevel( ply, id, state, inMenu )
    if inMenu or not ConSuite.UsingPad or not ConSuite.cvars.enabled:GetBool() or ConSuite.cvars.trigger_rumble:GetFloat() <= 0
        or ConSuite.cvars.feedback:GetInt() == 0 or not system.HasFocus() or not ply:Alive() or ply:InVehicle()
        or ConSuite.WheelOpen() then return 0 end
    local weapon = ply:GetActiveWeapon()
    local effect = profileEffect( weapon, id )
    if not effect or not hasAmmo( ply, weapon, effect.ammo ) then return 0 end

    local travel, level = state[id] or 0, 0
    if effect.click then
        local start, stop = effect.click[1] / 10, effect.click[2] / 10
        if travel > start and travel < stop then
            level = math.Clamp( ( travel - start ) / ( stop - start ), 0, 1 ) * ( effect.click[3] / 8 ) * CLICK_SHARE
        end
    elseif effect.hold then
        if travel > effect.hold[1] / 10 then level = effect.hold[2] / 8 end
    elseif effect.auto then
        if travel > effect.auto[1] / 10 then level = effect.buzz / 8 end
    end
    return level * ammoScale( weapon, effect )
end

local function clearImpulse()
    if impulseSlot and consuite.RumbleTriggers then consuite.RumbleTriggers( impulseSlot, 0, 0, 0 ) end
    pulses.lt, pulses.rt = {}, {}
    for _, burst in pairs( pulseBurst ) do burst.weapon, burst.last, burst.start = nil, 0, 0 end
    impulseSlot, impulseLeft, impulseRight, nextImpulseSend = nil, 0, 0, 0
end

local function sendImpulse( slot, left, right )
    left, right = math.Clamp( left, 0, PULSE_MAX ), math.Clamp( right, 0, PULSE_MAX )
    if slot ~= impulseSlot then
        if impulseSlot and consuite.RumbleTriggers then consuite.RumbleTriggers( impulseSlot, 0, 0, 0 ) end
        impulseSlot, impulseLeft, impulseRight, nextImpulseSend = slot, 0, 0, 0
    end
    local now = RealTime()
    local active = left > 0 or right > 0
    local changed = math.abs( left - impulseLeft ) > 0.01 or math.abs( right - impulseRight ) > 0.01
    if active and now < nextImpulseSend then return end
    if not changed and not active then return end
    local ok, err = consuite.RumbleTriggers( slot, left, right, active and PULSE_REFRESH_MS or 0 )
    impulseLeft, impulseRight, nextImpulseSend = left, right, now + PULSE_INTERVAL
    if ok then
        if active then impulseError = nil end
    elseif active then
        impulseError = err ~= "" and err or "RumbleTriggers failed"
    end
end

local function updateImpulse( pad, state, inMenu )
    if not supportsImpulse( pad ) or not ConSuite.cvars.enabled:GetBool() or ConSuite.cvars.trigger_rumble:GetFloat() <= 0
        or ConSuite.cvars.feedback:GetInt() == 0 or not system.HasFocus() then
        if impulseSlot or #pulses.lt > 0 or #pulses.rt > 0 then clearImpulse() end
        return
    end
    local now, scale = RealTime(), ConSuite.cvars.trigger_rumble:GetFloat()
    local left, right = pulseLevel( pulses.lt, now ), pulseLevel( pulses.rt, now )
    local ply = LocalPlayer()
    if IsValid( ply ) then
        left = math.max( left, profileLevel( ply, "lt", state, inMenu ) )
        right = math.max( right, profileLevel( ply, "rt", state, inMenu ) )
    end
    sendImpulse( pad.slot, left * scale, right * scale )
end

function ConSuite.UpdateTriggers( state, inMenu )
    local pad = ConSuite.GetPad()
    local slot = pad and pad.type == "ps5" and pad.slot or nil
    setSentSlot( slot )
    if slot then
        local ply = LocalPlayer()
        for id in pairs( SIDES ) do send( slot, id, chooseEffect( ply, id, state, inMenu ) ) end
    end
    updateStages( state )
    updateImpulse( pad, state, inMenu )
end

-- The pad keeps its last effect after the game is gone.
hook.Add( "ShutDown", "ConSuite.Triggers", function()
    if sentSlot then for id in pairs( SIDES ) do send( sentSlot, id, OFF ) end end
    clearImpulse()
end )
