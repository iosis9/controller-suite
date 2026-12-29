local function cvar( name, default, help, min, max )
    return CreateClientConVar( "consuite_" .. name, default, true, false, help, min, max )
end

ConSuite.cvars = {
    enabled = cvar( "enabled", "1", "Enable controller input", 0, 1 ),
    sens_x = cvar( "sens_x", "200", "Horizontal look speed at full stick, degrees per second", 10, 720 ),
    sens_y = cvar( "sens_y", "130", "Vertical look speed at full stick, degrees per second", 10, 720 ),
    invert_y = cvar( "invert_y", "0", "Invert vertical look", 0, 1 ),
    look_curve = cvar( "look_curve", "2", "Look response exponent, 1 is linear", 1, 4 ),
    move_curve = cvar( "move_curve", "1", "Movement response exponent, 1 is linear", 1, 4 ),
    deadzone_left = cvar( "deadzone_left", "0.15", "Left stick deadzone", 0, 0.9 ),
    deadzone_right = cvar( "deadzone_right", "0.1", "Right stick deadzone", 0, 0.9 ),
    toggle_sprint = cvar( "toggle_sprint", "1", "Sprint is a toggle", 0, 1 ),
    toggle_duck = cvar( "toggle_duck", "1", "Crouch is a toggle", 0, 1 ),
    toggle_aim = cvar( "toggle_aim", "0", "Secondary attack is a toggle", 0, 1 ),
    hold_time = cvar( "hold_time", "0.2", "Seconds before a press counts as a hold", 0.1, 1 ),
    cursor_speed = cvar( "cursor_speed", "1", "Menu cursor speed for the stick", 0.1, 5 ),
    rotate_speed = cvar( "rotate_speed", "240", "Physgun rotation, degrees per second at full stick before it speeds up", 10, 720 ),
    prop_distance_speed = cvar( "prop_distance_speed", "15", "Physgun distance, wheel steps per second", 1, 60 ),
    feedback = cvar( "feedback", "1", "Feedback: 0 off, 1 rumble, 2 audio haptics (DualSense, wired)", 0, 2 ),
    feedback_always = cvar( "feedback_always", "0", "Rumble and haptics also while mouse and keyboard are used", 0, 1 ),
    haptic_volume = cvar( "haptic_volume", "0.8", "Audio haptics volume", 0, 1 ),
    haptic_reload = cvar( "haptic_reload", "1", "Reload share of the audio haptics volume", 0, 1 ),
    physics = cvar( "physics", "0.7", "Strength of nearby impacts, breaking, scraping and bullets of others, 0 turns them off", 0, 1 ),
    npcs = cvar( "npcs", "0.8", "Strength of nearby NPCs, mines, chargers and thumpers, 0 turns them off", 0, 1 ),
    footsteps = cvar( "footsteps", "0.5", "Strength of the player's own footsteps, 0 turns them off", 0, 1 ),
    haptic_lowpass = cvar( "haptic_lowpass", "160", "Audio haptics low-pass for shots, Hz. Explosions use 40 Hz more, the SMG 90, the pistol 140", 60, 400 ),
    triggers = cvar( "triggers", "1", "Adaptive trigger resistance, 0 turns it off", 0, 1 ),
    trigger_rumble = cvar( "trigger_rumble", "1", "Xbox impulse trigger strength, 0 turns it off", 0, 1 ),
    rumble = cvar( "rumble", "1", "Rumble strength", 0, 1 ),
    touch_speed = cvar( "touch_speed", "1", "Menu cursor speed for the touchpad", 0.1, 5 ),
}

-- Bits 0-14 match SDL_GamepadButton. cl_device.lua adds the rest.
ConSuite.Buttons = {
    { id = "a", bit = 0, name = "A / Cross" },
    { id = "b", bit = 1, name = "B / Circle" },
    { id = "x", bit = 2, name = "X / Square" },
    { id = "y", bit = 3, name = "Y / Triangle" },
    { id = "lb", bit = 9, name = "LB / L1" },
    { id = "rb", bit = 10, name = "RB / R1" },
    { id = "lt", bit = 29, name = "LT / L2" },
    { id = "rt", bit = 30, name = "RT / R2" },
    { id = "ls", bit = 7, name = "Left stick press" },
    { id = "rs", bit = 8, name = "Right stick press" },
    { id = "up", bit = 11, name = "D-pad up" },
    { id = "down", bit = 12, name = "D-pad down" },
    { id = "left", bit = 13, name = "D-pad left" },
    { id = "right", bit = 14, name = "D-pad right" },
    { id = "back", bit = 4, name = "View / Create" },
    { id = "start", bit = 6, name = "Menu / Options" },
    { id = "touch_left", bit = 27, name = "Touchpad left press" },
    { id = "touch_right", bit = 28, name = "Touchpad right press" },
}

ConSuite.ButtonBits = {}
for _, button in ipairs( ConSuite.Buttons ) do ConSuite.ButtonBits[button.id] = bit.lshift( 1, button.bit ) end

-- The first preset lists every button and is the default. Later presets list only what differs from it.
ConSuite.Presets = {
    {
        id = "default", name = "Wheel and fast switch",
        tap = {
            a = "jump", b = "reload", x = "use", y = "flashlight",
            lb = "prev_weapon", rb = "next_weapon", lt = "attack2", rt = "attack",
            ls = "sprint", rs = "duck",
            up = "undo", down = "noclip", left = "spawnmenu", right = "contextmenu",
            back = "scoreboard", start = "pause",
            touch_left = "zoom", touch_right = "walk",
        },
        hold = { lb = "weapon_wheel", rb = "tools", left = "inspect", right = "customize", down = "underbarrel" },
    },
    { id = "fast", name = "Fast switch only", tap = {}, hold = { lb = "none", rb = "none" } },
    { id = "wheel", name = "Wheel only", tap = { lb = "weapon_wheel", rb = "none" }, hold = { lb = "none" } },
}

local function presetAction( preset, kind, id )
    return preset[kind][id] or ConSuite.Presets[1][kind][id] or "none"
end

for _, button in ipairs( ConSuite.Buttons ) do
    button.tap = cvar( "tap_" .. button.id, presetAction( ConSuite.Presets[1], "tap", button.id ), "Press action for " .. button.name )
    button.hold = cvar( "hold_" .. button.id, presetAction( ConSuite.Presets[1], "hold", button.id ), "Hold action for " .. button.name )
end

-- Saved buttons keep their old value when a default changes. Hold actions added since are filled in once, where the button
-- has none.
local ADDED = { left = 1, right = 1, down = 2 } -- [button id] = layout that gave it a hold action
local LAYOUT = 2
local layout = cvar( "layout", "0", "Button defaults this config has been updated to" )
if layout:GetInt() < LAYOUT then
    for _, button in ipairs( ConSuite.Buttons ) do
        if ( ADDED[button.id] or 0 ) > layout:GetInt() and button.hold:GetString() == "none" then
            button.hold:SetString( ConSuite.Presets[1].hold[button.id] )
        end
    end
    layout:SetInt( LAYOUT )
end

function ConSuite.ApplyPreset( id )
    for _, preset in ipairs( ConSuite.Presets ) do
        if preset.id == id then
            for _, button in ipairs( ConSuite.Buttons ) do
                button.tap:SetString( presetAction( preset, "tap", button.id ) )
                button.hold:SetString( presetAction( preset, "hold", button.id ) )
            end
            return true
        end
    end
    return false
end

function ConSuite.PresetActive( preset )
    for _, button in ipairs( ConSuite.Buttons ) do
        if button.tap:GetString() ~= presetAction( preset, "tap", button.id ) or button.hold:GetString() ~= presetAction( preset, "hold", button.id ) then return false end
    end
    return true
end

concommand.Add( "consuite_preset", function( _, _, args )
    if ConSuite.ApplyPreset( args[1] ) then return end
    print( "Presets:" )
    for _, preset in ipairs( ConSuite.Presets ) do print( "  " .. preset.id .. " - " .. preset.name ) end
end )

hook.Add( "PopulateToolMenu", "ConSuite.Settings", function()
    spawnmenu.AddToolMenuOption( "Utilities", "User", "ConSuite", "Controller Suite", "", "", function( panel )
        panel:Button( "Open settings", "consuite_settings" )
    end )
end )
