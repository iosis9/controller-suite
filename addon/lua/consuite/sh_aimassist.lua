-- Server limits for aim assist. The client applies them, see cl_aimassist.lua.

local FLAGS = bit.bor( FCVAR_ARCHIVE, FCVAR_REPLICATED )
local function cvar( name, default, help, min, max )
    return CreateConVar( "consuite_sv_aimassist" .. name, default, FLAGS, help, min, max )
end

ConSuite.AimLimits = {
    mode = cvar( "", "0", "Controller aim assist: 0 off, 1 modern, 2 modern and classic. Always allowed in singleplayer", 0, 2 ),
    strength = cvar( "_strength", "1", "Most slowdown, rotation and snap players can use", 0, 1 ),
    range = cvar( "_range", "3000", "Range in units. The modern mode fades from half of it, the classic mode uses 2048 at most", 0, 10000 ),
    cone = cvar( "_cone", "1", "Size of the area around the crosshair, as a multiplier", 0, 2 ),
    players = cvar( "_players", "1", "Aim assist works on players", 0, 1 ),
    npcs = cvar( "_npcs", "1", "Aim assist works on NPCs", 0, 1 ),
}

if CLIENT then return end

-- The classic mode depends on the difficulty.
timer.Create( "ConSuite.Skill", 1, 0, function() SetGlobalInt( "ConSuiteSkill", game.GetSkillLevel() ) end )
