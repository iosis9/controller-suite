-- Health and suit sounds on the DualSense's own speaker. They still play in the game too.
-- Uses the audio stream of cl_haptics.lua, with haptics or without.

local ALWAYS_AGAIN = 5       -- seconds after which the speaker is turned on again before a sound, in case something reset it
local LOOP_TIMEOUT = 0.15    -- seconds without a call that end a loop
local LOAD_WAIT = 0.2        -- seconds a sound may take to load and still play
local MERGE_TIME = 0.04      -- the same file again within this is one event

local SOUNDS = {}
for _, name in ipairs( {
    "smallmedkit1", "battery_pickup", "medshot4", "medshotno1", "medcharge4", "suitchargeok1", "suitchargeno1", "suitcharge1",
} ) do SOUNDS["items/" .. name .. ".wav"] = true end

local isLoaded = false
local onSlot, onTime         -- the pad whose speaker is on
local waiting = {}           -- { path, gain, time }
local lastTime = {}          -- [path] = time
local loops = {}             -- [path] = { gain, time, id }

local function clipOf( path ) return "speaker/" .. path end

-- Whether the audio stream is needed for the speaker.
function ConSuite.SpeakerWanted()
    return consuite.LoadSound ~= nil and ConSuite.cvars.speaker:GetFloat() > 0
end

local function isActive()
    return onSlot ~= nil and ConSuite.FeedbackWanted()
end

local function turnOn( slot )
    consuite.SetSpeaker( slot, 1 )
    onSlot, onTime = slot, RealTime()
end

-- Gives the pad's sound back to its headphone jack.
local function turnOff()
    if onSlot then consuite.SetSpeaker( onSlot, 0 ) end
    for _, loop in pairs( loops ) do
        if loop.id then consuite.AdjustClip( loop.id, 0 ) end
    end
    onSlot, waiting, loops = nil, {}, {}
end

local function start( path, gain )
    if RealTime() - onTime > ALWAYS_AGAIN then turnOn( onSlot ) end
    return consuite.PlaySpeaker( clipOf( path ), gain * ConSuite.cvars.speaker:GetFloat() )
end

function ConSuite.PlaySpeakerSound( path, gain )
    if not SOUNDS[path] or not isActive() or RealTime() - ( lastTime[path] or 0 ) < MERGE_TIME then return end
    lastTime[path] = RealTime()
    table.insert( waiting, { path = path, gain = math.min( gain, 1 ), time = RealTime() } )
end

-- Looped sounds, held by repeated calls.
function ConSuite.HoldSpeakerSound( path, gain )
    if not SOUNDS[path] or not isActive() then return end
    loops[path] = loops[path] or {}
    loops[path].gain, loops[path].time = math.min( gain, 1 ), RealTime()
end

local function updateLoops()
    for path, loop in pairs( loops ) do
        if RealTime() - loop.time > LOOP_TIMEOUT then
            if loop.id then consuite.AdjustClip( loop.id, 0 ) end
            loops[path] = nil
        elseif not loop.id or not consuite.AdjustClip( loop.id, loop.gain * ConSuite.cvars.speaker:GetFloat() ) then
            local peak = consuite.ClipPeak( clipOf( path ) )
            local id = peak and peak > 0 and start( path, loop.gain ) or 0
            loop.id = id ~= 0 and id or nil
        end
    end
end

-- Called once per frame. slot: the DualSense whose audio stream runs, or nil.
function ConSuite.UpdateSpeaker( slot )
    if not consuite.LoadSound then return end
    if not slot or not ConSuite.SpeakerWanted() then
        turnOff()
        return
    end
    if not isLoaded then
        isLoaded = true
        for path in pairs( SOUNDS ) do consuite.LoadSound( clipOf( path ), file.Read( "sound/" .. path, "GAME" ) or "" ) end
    end
    if onSlot ~= slot then turnOn( slot ) end
    for i = #waiting, 1, -1 do
        local item = waiting[i]
        local peak = consuite.ClipPeak( clipOf( item.path ) )
        if peak and peak > 0 then start( item.path, item.gain ) end
        if peak or RealTime() - item.time > LOAD_WAIT then table.remove( waiting, i ) end
    end
    updateLoops()
end

hook.Add( "ShutDown", "ConSuite.Speaker", function() if consuite and consuite.LoadSound then turnOff() end end )
