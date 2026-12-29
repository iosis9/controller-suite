-- Audio haptics: the game's own sounds, filtered by the module and played on the DualSense's actuators.
-- Needs the pad's USB audio device, so a cable or a program that emulates a wired pad.

local RETRY_INTERVAL = 5
local RELOAD_TONE = 150      -- Hz
local UNDERWATER = 0.6       -- share of the low-pass and the tone left with the head under water
local EXPLOSION_EXTRA = 40   -- Hz above the low-pass setting
local NEAR, SIDE = 100, 300  -- units: explosions within NEAR hit both grips, from SIDE on the direction counts fully

-- Seconds of continuous fire until an automatic weapon is at full strength, here and in cl_triggers.lua.
ConSuite.FireRamp = { smg = 2.7, rifle = 2 }
local RAMP_FROM = 0.35       -- share of the volume at the first shot
local BURST_GAP = 0.2        -- seconds without a shot that end a burst

-- sound: sound script name. time: seconds kept, without it the loudness of the sound drives a tone, for sounds without bass.
-- gain: share of the volume setting. extra: Hz above the low-pass setting.
local EFFECTS = {
    pistol = { sound = "Weapon_Pistol.Single", time = 0.18, extra = 140 },
    magnum = { sound = "Weapon_357.Single", time = 0.3 },
    smg = { sound = "Weapon_SMG1.Single", time = 0.09, extra = 90 },
    rifle = { sound = "Weapon_AR2.Single", time = 0.12 },
    shotgun = { sound = "Weapon_Shotgun.Single", time = 0.35 },
    shotgun_double = { sound = "Weapon_Shotgun.Double", time = 0.5 },
    crossbow = { sound = "Weapon_Crossbow.Single", time = 0.25 },
    launcher = { sound = "Weapon_SMG1.Double", time = 0.3 },
    rocket = { sound = "Weapon_RPG.Single", time = 0.35, gain = 0.7 },
    energy_ball = { sound = "Weapon_IRifle.Single", time = 0.5 },
    gravity_gun = { sound = "Weapon_PhysCannon.Launch", time = 0.35 },
    gravity_pickup = { sound = "Weapon_PhysCannon.Pickup", time = 0.8, gain = 0.9 },
    gravity_fail = { sound = "Weapon_PhysCannon.TooHeavy", time = 0.8, gain = 0.7 },
    melee_hit = { sound = "Weapon_Crowbar.Melee_HitWorld", time = 0.15, gain = 0.7 },
    stun_hit = { sound = "Weapon_StunStick.Melee_HitWorld", time = 0.2, gain = 0.7 },
    swing = { sound = "Weapon_Crowbar.Single", time = 0.1, gain = 0.2 },
    throw = { sound = "WeaponFrag.Throw", time = 0.08, gain = 0.2 },
    light = { sound = "WeaponFrag.Throw", time = 0.1, gain = 0.35 },
    explosion = { sound = "BaseExplosionEffect.Sound", time = 1, gain = 0.9, extra = EXPLOSION_EXTRA },
    ball_explosion = { sound = "NPC_CombineBall.Explosion", time = 0.8, gain = 0.9, extra = EXPLOSION_EXTRA },
    ball_bounce = { sound = "NPC_CombineBall.Impact", time = 0.2, gain = 0.7 },
    ball_kill = { sound = "NPC_CombineBall.KillImpact", time = 0.6, gain = 0.8 },
    -- Physics sounds. These have many files, which load when they are first heard.
    impact = { time = 0.2, gain = 0.7, extra = 40 },
    breaking = { time = 0.4, gain = 0.9, extra = 40 },
    bullet = { time = 0.1, gain = 0.45, extra = 60 },
    scrape = { time = 4, gain = 0.5, extra = 60 },
    -- NPCs and map entities, see sh_npcsounds.lua.
    engine = { time = 4, gain = 0.4, extra = 40 },
    gun = { time = 0.12, gain = 0.55, extra = 60 },
    cannon = { time = 1, gain = 1, extra = 40 },
    charge = { time = 2.5, gain = 0.45, extra = 60 },
    burst = { time = 0.4, gain = 0.6, extra = 40 },
    step = { time = 0.25, gain = 0.5, extra = 40 },
    step_heavy = { time = 0.4, gain = 0.8, extra = 40 },
    hit = { time = 0.3, gain = 0.8, extra = 40 },
    hit_heavy = { time = 0.6, gain = 1, extra = 40 },
    wet = { time = 0.8, gain = 0.6, extra = 100 },
    servo_heavy = { time = 1, gain = 0.4, extra = 100 },
    signal = { gain = 0.4 },
    tick = { gain = 0.4 },
    buzz = { time = 3, gain = 0.8, extra = 60 },
    -- The player, see sh_playersounds.lua.
    own_step = { time = 0.12, gain = 0.45, extra = 60 },
    pickup = { gain = 0.5 },
    flashlight = { gain = 0.35 },
    gravity_hold = { time = 2.4, gain = 0.2, extra = 40 },
    underwater = { time = 5, gain = 0.12 },
}
for _, name in ipairs( {
    "Weapon_Pistol.Reload", "Weapon_SMG1.Reload", "Weapon_AR2.Reload_Rotate", "Weapon_AR2.Reload_Push",
    "Weapon_357.OpenLoader", "Weapon_357.RemoveLoader", "Weapon_357.ReplaceLoader", "Weapon_357.Spin",
    "Weapon_Shotgun.Reload", "Weapon_Shotgun.Special1", "Weapon_Crossbow.BoltElectrify",
} ) do EFFECTS[name] = { sound = name, reload = true } end
EFFECTS["Weapon_Crossbow.BoltElectrify"].gain = 0.6

local queue = {}             -- clips still to load, one per frame
local loaded = {}            -- effect name -> { [false] = clip names, [true] = those for under water }
local rebuildAt
local nextTry = 0
local moving = {}            -- playing explosions, which follow the view
local reloading              -- id of the last reload clip

local function underwater()
    local ply = LocalPlayer()
    return IsValid( ply ) and ply:WaterLevel() == 3
end

-- Low-pass of an effect, or the tone that takes its place.
local function toneOf( effect, wet )
    local tone = effect and effect.time and ConSuite.cvars.haptic_lowpass:GetFloat() + ( effect.extra or 0 ) or RELOAD_TONE
    return wet and tone * UNDERWATER or tone
end

local function available()
    local pad = ConSuite.GetPad()
    return pad and pad.type == "ps5" and consuite.StartAudio ~= nil
end

local function fillQueue()
    queue, loaded, rebuildAt = {}, {}, nil
    for name, effect in pairs( EFFECTS ) do
        loaded[name] = { [false] = {}, [true] = {} }
        local script = effect.sound and sound.GetProperties( effect.sound )
        local files = script and script.sound or {}
        if isstring( files ) then files = { files } end
        for i, path in ipairs( files ) do
            table.insert( queue, { name = name, effect = effect, clip = name .. "/" .. i, path = path, wet = false } )
            table.insert( queue, 1, { name = name, effect = effect, clip = name .. "/wet/" .. i, path = path, wet = true } ) -- loads last
        end
    end
end

local function loadNext()
    local item = table.remove( queue )
    if not item then return end
    -- Sound characters such as ) and ^ come before the path.
    local data = file.Read( "sound/" .. item.path:gsub( "^[^%w_/\\]+", "" ), "GAME" )
    if not data then return end -- some scripts name files that do not exist
    local effect, ok = item.effect
    if effect.reload then
        ok = consuite.AddClip( item.clip, data, toneOf( nil, item.wet ) )
    else
        ok = consuite.AddClip( item.clip, data, toneOf( effect, item.wet ), effect.time )
    end
    if ok then table.insert( loaded[item.name][item.wet], item.clip ) end
end

-- Whether the player should feel anything, by the input device in use.
function ConSuite.FeedbackWanted()
    return ConSuite.UsingPad or ConSuite.cvars.feedback_always:GetBool()
end

-- True while audio haptics are chosen and the pad's audio device is open.
function ConSuite.HapticsActive()
    return ConSuite.cvars.feedback:GetInt() == 2 and available() and consuite.AudioState() == "running"
end

function ConSuite.HapticsStatus()
    if ConSuite.cvars.feedback:GetInt() ~= 2 then return end
    if not consuite or not consuite.StartAudio then return "Audio haptics need a newer module." end
    if not available() then return "Audio haptics need a DualSense. Using rumble." end
    local state, details = consuite.AudioState()
    if state == "running" then return "Audio haptics: " .. details end
    if state == "failed" then return "Audio haptics: " .. details .. ". Using rumble. The pad must be wired, or emulated as wired." end
end

-- Sounds of weapon bases, filtered the first time they are needed.
local LIVE_LIMIT = 250       -- clips kept
local LIVE_WAIT = 0.1        -- seconds a sound may take to load and still play
local FULL_PEAK, MIN_PEAK = 0.8, 0.1 -- handling sounds this loud play at full volume, quieter ones less or not at all

local SILENT_PEAK = 0.01     -- below this nothing plays, whatever the least level

local live = {}              -- clip name -> time of last use
local waiting = {}           -- plays whose clip is still loading

-- effect: the entry in EFFECTS whose length and low-pass are used, nil for reload and handling sounds.
local function liveClip( path, effect )
    path = path:lower():gsub( "^[^%w_/\\]+", "" )
    local settings = EFFECTS[effect]
    local tone = toneOf( settings, underwater() )
    local clip = "live/" .. ( effect or "" ) .. "/" .. tone .. "/" .. path
    if not live[clip] then
        if table.Count( live ) >= LIVE_LIMIT then
            local oldest
            for name, used in pairs( live ) do if not oldest or used < live[oldest] then oldest = name end end
            consuite.RemoveClip( oldest )
            live[oldest] = nil
        end
        consuite.LoadClip( clip, file.Read( "sound/" .. path, "GAME" ) or "", tone, settings and settings.time or 0 )
    end
    live[clip] = RealTime()
    return clip
end

function ConSuite.PreloadHaptic( path, effect )
    if consuite.LoadClip and ( ConSuite.HapticsActive() or not effect and ConSuite.cvars.feedback:GetInt() ~= 0 ) then liveClip( path, effect ) end
end

local function place( pos )
    local offset = pos - EyePos()
    local distance = offset:Length()
    if distance <= NEAR then return 0 end
    return offset:Dot( EyeAngles():Right() ) / distance * math.min( ( distance - NEAR ) / ( SIDE - NEAR ), 1 )
end

-- False while the clip is still loading.
local function playLive( item )
    local peak = consuite.ClipPeak( item.clip )
    if not peak then return false end
    local gain = item.gain
    if not item.effect then
        local level = peak < MIN_PEAK and 0 or math.min( peak / FULL_PEAK, 1 )
        gain = gain * ( peak >= SILENT_PEAK and math.max( level, item.least ) or 0 )
    end
    if gain <= 0 then return true end
    if not ConSuite.HapticsActive() then
        if not item.effect then ConSuite.PlayEffect( "handling", gain ) end
        return true
    end
    local id = consuite.PlayClip( item.clip, gain, item.pos and place( item.pos ) or item.pan )
    if item.pos and id ~= 0 then table.insert( moving, { id = id, gain = gain, pos = item.pos } ) end
    return true
end

-- least: lowest level for a quiet handling sound. pan: -1 left grip to 1 right grip. pos: takes the place of pan.
function ConSuite.PlaySoundHaptic( path, effect, scale, least, pan, pos )
    if not consuite.LoadClip or not ConSuite.FeedbackWanted() then return end
    local gain = scale or 1
    if not ConSuite.HapticsActive() then
        -- Handling sounds become rumble, by how loud they are.
        if effect or ConSuite.cvars.feedback:GetInt() == 0 then return end
    else
        gain = gain * ConSuite.cvars.haptic_volume:GetFloat() * ( effect and ( EFFECTS[effect].gain or 1 ) or ConSuite.cvars.haptic_reload:GetFloat() )
    end
    if gain <= 0 then return end
    local item = { clip = liveClip( path, effect ), effect = effect, gain = gain, least = least or 0, pan = pan or 0, pos = pos, time = RealTime() }
    if not playLive( item ) then table.insert( waiting, item ) end
end

-- Looped sounds, held by repeated calls.
local LOOP_TIMEOUT = 0.15    -- seconds without a call that end one
local LOOP_KEPT = 0.4        -- the module fades a clip out after this share of its length, except for tones
local LOOP_SPEED = 12        -- how fast the level follows, per second
local loops = {}             -- [key] = { clip, target, level, pos, time, id, restart }

function ConSuite.HoldSoundHaptic( key, path, effect, scale, pos )
    if not consuite.LoadClip or not ConSuite.FeedbackWanted() then return end
    local clip, loop = liveClip( path, effect ), loops[key]
    if not loop or loop.clip ~= clip then
        if loop and loop.id then consuite.AdjustClip( loop.id, 0, 0 ) end
        loop = { clip = clip, level = 0, length = SoundDuration( path ) }
        local time = EFFECTS[effect].time
        if time then loop.length = math.min( loop.length, time ) * LOOP_KEPT end
        loops[key] = loop
    end
    loop.target, loop.pos, loop.time = ConSuite.cvars.haptic_volume:GetFloat() * EFFECTS[effect].gain * scale, pos, RealTime()
end

local function updateLoops()
    local now = RealTime()
    for key, loop in pairs( loops ) do
        local ended = now - loop.time > LOOP_TIMEOUT
        loop.level = Lerp( math.min( FrameTime() * LOOP_SPEED, 1 ), loop.level, ended and 0 or loop.target )
        local pan = place( loop.pos )
        if ended and loop.level < 0.01 then
            if loop.id then consuite.AdjustClip( loop.id, 0, 0 ) end
            loops[key] = nil
        elseif loop.id and now < loop.restart and consuite.AdjustClip( loop.id, loop.level, pan ) then
            -- Still playing.
        elseif not ended and loop.length > 0 and consuite.ClipPeak( loop.clip ) then
            -- The old clip fades within milliseconds under the new one.
            if loop.id then consuite.AdjustClip( loop.id, 0, 0 ) end
            loop.id, loop.restart = consuite.PlayClip( loop.clip, loop.level, pan ), now + loop.length
        end
    end
end

local burst, burstStart, lastShot

-- Share of the volume for this shot. Automatic weapons build up. seconds: instead of the effect's own build-up time.
function ConSuite.FireRampScale( name, seconds )
    local length, now = ConSuite.FireRamp[name], RealTime()
    if not length then return 1 end
    length = seconds or length
    if burst ~= name or now - lastShot > BURST_GAP then burst, burstStart = name, now end
    lastShot = now
    return RAMP_FROM + ( 1 - RAMP_FROM ) * math.min( ( now - burstStart ) / length, 1 )
end

function ConSuite.PlayHaptic( name, scale, pos )
    local effect, choices = EFFECTS[name], loaded[name]
    if not effect or not choices then return end
    choices = choices[underwater() and #choices[true] > 0]
    if #choices == 0 then return end
    local gain = ConSuite.cvars.haptic_volume:GetFloat() * ( effect.gain or 1 ) * ( scale or 1 ) * ConSuite.FireRampScale( name )
    if effect.reload then gain = gain * ConSuite.cvars.haptic_reload:GetFloat() end
    if gain <= 0 then return end
    local id = consuite.PlayClip( choices[math.random( #choices )], gain, pos and place( pos ) or 0 )
    if effect.reload then reloading = id end
    if pos and id ~= 0 then table.insert( moving, { id = id, gain = gain, pos = pos } ) end
end

-- For a reload that was interrupted.
function ConSuite.StopReloadHaptic()
    if reloading then consuite.AdjustClip( reloading, 0, 0 ) end
    reloading = nil
end

function ConSuite.UpdateHaptics()
    if not consuite.StartAudio then return end
    for i = #waiting, 1, -1 do
        if RealTime() - waiting[i].time > LIVE_WAIT or playLive( waiting[i] ) then table.remove( waiting, i ) end
    end
    local state = consuite.AudioState()
    local isHaptic = ConSuite.cvars.feedback:GetInt() == 2
    if not isHaptic and not ConSuite.SpeakerWanted() or not ConSuite.cvars.enabled:GetBool() or not available() then
        ConSuite.UpdateSpeaker()
        if state ~= "closed" then consuite.StopAudio() end
        nextTry = 0
        return
    end
    if state ~= "running" then
        if state ~= "opening" and RealTime() >= nextTry then
            nextTry = RealTime() + RETRY_INTERVAL
            consuite.StartAudio()
        end
        ConSuite.UpdateSpeaker()
        return
    end
    ConSuite.UpdateSpeaker( ConSuite.GetPad().slot )
    if not isHaptic then return end

    if not next( loaded ) or rebuildAt and RealTime() >= rebuildAt then fillQueue() end
    loadNext()
    updateLoops()
    for i = #moving, 1, -1 do
        local item = moving[i]
        if not consuite.AdjustClip( item.id, item.gain, place( item.pos ) ) then table.remove( moving, i ) end
    end
end

-- The clips are filtered when they load.
cvars.AddChangeCallback( "consuite_haptic_lowpass", function() rebuildAt = RealTime() + 0.3 end, "ConSuite.Haptics" )
