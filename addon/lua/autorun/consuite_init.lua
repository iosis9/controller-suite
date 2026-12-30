-- The binary module sets the global `consuite`. The addon uses `ConSuite`.
ConSuite = ConSuite or {}

-- Shared files come first: cl_actions.lua uses sh_weaponactions.lua.
for _, name in ipairs( { "sh_noclip", "sh_explosions", "sh_physics", "sh_npcsounds", "sh_playersounds", "sh_arc9", "sh_weaponactions", "sh_aimassist" } ) do
    AddCSLuaFile( "consuite/" .. name .. ".lua" )
    include( "consuite/" .. name .. ".lua" )
end

local files = { "cl_settings", "cl_style", "cl_device", "cl_actions", "cl_wheel", "cl_physgun", "cl_toolgun", "cl_navigate", "cl_mwbmenu", "cl_cursor", "cl_spawndata", "cl_spawnmenu", "cl_padmodel", "cl_settingsmenu", "cl_aimassist", "cl_move", "cl_speaker", "cl_haptics", "cl_feedback", "cl_weaponsounds", "cl_triggers" }

for _, name in ipairs( files ) do
    local path = "consuite/" .. name .. ".lua"
    if SERVER then AddCSLuaFile( path ) else include( path ) end
end
