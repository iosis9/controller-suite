-- Xbox impulse triggers: records what would be sent to the trigger motors.
local pads = { { slot = 1, name = "Simulated", type = "xboxone", transport = "wired", steam_virtual = false, touchpads = 0, trigger_rumble = true } }
local leftPeak, rightPeak, sends, lastLeft, lastRight = 0, 0, 0, 0, 0
local function clear() leftPeak, rightPeak, sends = 0, 0, 0 end
local function result() return ( "left %.2f right %.2f, %d updates" ):format( leftPeak, rightPeak, sends ) end

local function run()
    if not begin() then return end
    local ply = LocalPlayer()
    RunConsoleCommand( "consuite_feedback", "1" )
    RunConsoleCommand( "consuite_trigger_rumble", "1" )
    consuite.RumbleTriggers = function( _, left, right )
        leftPeak, rightPeak, sends = math.max( leftPeak, left ), math.max( rightPeak, right ), sends + 1
        lastLeft, lastRight = left, right
        return true
    end
    consuite.GetPads = function() return pads end
    wait( 1.2 )
    pad.rx = 1 wait( 0.05 ) pad.rx = 0 wait( 0.05 )
    check( "pad reports impulse triggers", ConSuite.GetPad() and ConSuite.GetPad().trigger_rumble == true, ConSuite.ImpulseStatus() )

    clear() ConSuite.PulseTrigger( "lt", 1, 0.3 ) wait( 0.15 )
    check( "left trigger pulses alone", leftPeak > 0.2 and rightPeak == 0, result() )
    wait( 0.4 )
    check( "motors end at zero", lastLeft == 0 and lastRight == 0, result() )
    clear() ConSuite.PulseTrigger( "rt", 1, 0.3 ) wait( 0.15 )
    check( "right trigger pulses alone", rightPeak > 0.2 and leftPeak == 0, result() )
    wait( 0.4 )
    clear() ConSuite.PulseTrigger( "both", 0.7, 0.3 ) wait( 0.15 )
    check( "both triggers pulse", leftPeak > 0.1 and rightPeak > 0.1, result() )
    wait( 0.4 )

    RunConsoleCommand( "consuite_test_arm" ) wait( 0.5 )
    faceOpen()
    local pistol = ply:GetWeapon( "weapon_pistol" )
    input.SelectWeapon( pistol ) wait( 1.1 )
    pad.rx = 1 wait( 0.05 ) pad.rx = 0 wait( 0.05 )
    clear() set( "rt", true ) wait( 0.06 ) set( "rt", false ) wait( 0.4 )
    check( "pistol pulses the right trigger", rightPeak > 0.15 and sends > 0, result() )
    clear() wait( 0.3 )

    clear() pad.rt = 0.28 wait( 0.12 )
    check( "partial pull gives pre-shot resistance", rightPeak > 0.1, result() )
    clear() pad.rt = 0.34 wait( 0.12 )
    check( "resistance drops after the click point", rightPeak == 0, result() )
    pad.rt = 0 wait( 0.2 )

    RunConsoleCommand( "consuite_feedback", "0" ) wait( 0.1 ) clear()
    pad.rt = 0.28 wait( 0.12 )
    check( "feedback 0 silences resistance buzz", sends == 0, result() )
    pad.rt = 0 wait( 0.1 )
    RunConsoleCommand( "consuite_feedback", "1" ) wait( 0.1 )

    local maxClip = pistol:GetMaxClip1()
    pistol:SetClip1( maxClip ) wait( 0.05 )
    clear() ConSuite.PulseTrigger( "rt", 0.5, 0.12, true ) wait( 0.06 )
    local fullPeak = rightPeak
    wait( 0.25 )
    pistol:SetClip1( 1 ) wait( 0.05 )
    clear() ConSuite.PulseTrigger( "rt", 0.5, 0.12, true ) wait( 0.06 )
    check( "low ammo increases trigger intensity", fullPeak > 0.1 and rightPeak > fullPeak * 1.15, ( "%.2f -> %.2f" ):format( fullPeak, rightPeak ) )
    pistol:SetClip1( maxClip ) wait( 0.05 ) clear() wait( 0.25 )

    local oldSetTrigger, oldType, oldTriggerRumble = consuite.SetTrigger, pads[1].type, pads[1].trigger_rumble
    local adaptiveStrength
    consuite.SetTrigger = function( _, right, mode, a, b, c )
        if right and mode == 2 then adaptiveStrength = c end
        return true
    end
    pads[1].type, pads[1].trigger_rumble = "ps5", false
    pistol:SetClip1( maxClip ) wait( 0.05 )
    pads[1].type = "xboxone" wait( 0.05 ) pads[1].type = "ps5" wait( 0.1 )
    local adaptiveFull = adaptiveStrength
    adaptiveStrength = nil
    pads[1].type = "xboxone" wait( 0.05 )
    pistol:SetClip1( 1 ) wait( 0.05 )
    pads[1].type = "ps5" wait( 0.1 )
    check( "adaptive trigger strength ignores clip", adaptiveFull == 3 and adaptiveStrength == 3, tostring( adaptiveFull ) .. " -> " .. tostring( adaptiveStrength ) )
    pads[1].type, pads[1].trigger_rumble = oldType, oldTriggerRumble
    consuite.SetTrigger = oldSetTrigger
    pistol:SetClip1( maxClip ) wait( 0.05 ) wait( 0.1 )

    local smg = ply:GetWeapon( "weapon_smg1" )
    input.SelectWeapon( smg ) wait( 1.1 )
    clear() set( "lt", true ) wait( 0.06 ) set( "lt", false ) wait( 0.6 )
    check( "SMG alt fire pulses the left trigger", leftPeak > 0.15 and rightPeak == 0, result() )

    smg:SetClip1( smg:GetMaxClip1() ) wait( 0.05 )
    clear() ConSuite.PulseTrigger( "lt", 0.7, 0.12, true ) wait( 0.06 )
    local altFull = leftPeak
    wait( 0.25 )
    smg:SetClip1( 1 ) wait( 0.05 )
    clear() ConSuite.PulseTrigger( "lt", 0.7, 0.12, true ) wait( 0.06 )
    check( "alt fire ignores primary clip intensity", altFull > 0.1 and leftPeak < altFull * 1.2, ( "%.2f -> %.2f" ):format( altFull, leftPeak ) )
    smg:SetClip1( smg:GetMaxClip1() ) wait( 0.05 ) clear() wait( 0.2 )

    clear() ConSuite.PulseTrigger( "rt", 0.4, 0.12, true ) wait( 0.06 )
    local firstPeak = rightPeak
    wait( 0.4 )
    for _ = 1, 20 do ConSuite.PulseTrigger( "rt", 0.4, 0.12, true ) wait( 0.06 ) end
    clear()
    for _ = 1, 10 do ConSuite.PulseTrigger( "rt", 0.4, 0.12, true ) wait( 0.06 ) end
    check( "auto fire ramps trigger intensity", firstPeak > 0.1 and rightPeak > firstPeak * 1.4, ( "%.2f -> %.2f" ):format( firstPeak, rightPeak ) )
    clear() wait( 0.4 )

    RunConsoleCommand( "consuite_trigger_rumble", "0" ) wait( 0.1 ) clear()
    ConSuite.PulseTrigger( "rt", 1, 0.3 ) wait( 0.2 )
    check( "strength 0 turns impulse triggers off", sends == 0, result() )
    RunConsoleCommand( "consuite_trigger_rumble", "1" ) wait( 0.1 )

    RunConsoleCommand( "consuite_feedback", "0" ) wait( 0.1 ) clear()
    ConSuite.PlayEffect( "pistol", nil, nil, "rt" ) wait( 0.2 )
    check( "feedback off leaves triggers quiet", sends == 0, result() )
    RunConsoleCommand( "consuite_feedback", "1" ) wait( 0.1 )

    local oldHapticsActive, oldPlayHaptic, oldUsingPad = ConSuite.HapticsActive, ConSuite.PlayHaptic, ConSuite.UsingPad
    local played
    ConSuite.UsingPad = true
    ConSuite.HapticsActive = function() return true end
    ConSuite.PlayHaptic = function( name ) played = name return true end
    RunConsoleCommand( "consuite_feedback", "2" ) wait( 0.1 )
    ConSuite.PlayEffect( "Weapon_Pistol.Reload" )
    check( "reload sounds reach audio haptics", played == "Weapon_Pistol.Reload", tostring( played ) )
    RunConsoleCommand( "consuite_feedback", "1" ) wait( 0.1 )
    ConSuite.HapticsActive, ConSuite.PlayHaptic, ConSuite.UsingPad = oldHapticsActive, oldPlayHaptic, oldUsingPad

    local oldTapA = GetConVar( "consuite_tap_a" ):GetString()
    input.SelectWeapon( pistol ) wait( 1.1 )
    pad.rx = 1 wait( 0.05 ) pad.rx = 0 wait( 0.05 )
    pistol:SetClip1( maxClip ) wait( 0.05 )
    RunConsoleCommand( "consuite_tap_rt", "jump" ) RunConsoleCommand( "consuite_tap_a", "attack" ) wait( 0.1 )
    clear() tap( "a", 0.06 ) wait( 0.4 )
    check( "unbound trigger attack fires without pulsing RT", rightPeak == 0 and leftPeak == 0 and pistol:Clip1() < maxClip,
        result() .. " clip " .. pistol:Clip1() )
    RunConsoleCommand( "consuite_tap_a", oldTapA ) RunConsoleCommand( "consuite_tap_rt", "attack" ) RunConsoleCommand( "consuite_tap_lt", "attack2" ) wait( 0.1 )

    RunConsoleCommand( "consuite_tap_rt", "jump" ) wait( 0.05 )
    check( "attack off triggers has no trigger pulse", ConSuite.TriggerForAction( "attack" ) == nil,
        ConSuite.TriggerForAction( "attack" ) and tostring( ConSuite.TriggerForAction( "attack" ) ) or "none" )
    check( "pickup follows attack2 binding", ConSuite.TriggerForAction( "attack2" ) == "lt", tostring( ConSuite.TriggerForAction( "attack2" ) ) )
    RunConsoleCommand( "consuite_tap_lt", "attack" ) RunConsoleCommand( "consuite_tap_rt", "attack2" ) wait( 0.05 )
    check( "trigger actions follow remapping", ConSuite.TriggerForAction( "attack" ) == "lt" and ConSuite.TriggerForAction( "attack2" ) == "rt",
        tostring( ConSuite.TriggerForAction( "attack" ) ) .. " " .. tostring( ConSuite.TriggerForAction( "attack2" ) ) )
    RunConsoleCommand( "consuite_tap_lt", "attack2" ) RunConsoleCommand( "consuite_tap_rt", "attack" ) wait( 0.1 )
    log( "failures", failures )
end

start( run )
