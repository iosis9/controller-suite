-- Haptics for NPCs and map entities: movement of the big ones, their guns, hits on the player, mines, chargers, thumpers.
--
-- Most come from sounds, which the server sees and forwards. Three things do not:
-- Hits on the player come from the damage, because the sounds also play when something else is hit.
-- Guns with one looped sound come from their bullets, because the end of a sound is not reported.
-- Engines are loops too. They last as long as the entity, at the volume reported last.

local LEAST = 0.04           -- level below which nothing is sent or played

-- The first match counts. files: parts of the path. class: only from these entities, by start of the class name.
-- effect: in cl_haptics.lua and cl_feedback.lua. range: units. level: at no distance. loop: engine or signal that goes on.
-- charge: loop that lasts while a player next to it gains health or armor. air: loop that lasts until it lands.
-- full: volume that counts as full, for quiet loops. hostile: only from NPCs that hate the player.
-- rumble: also felt without audio haptics. That is kept to heavy NPCs, thumpers, chargers and what hits or heals the player.
local SOUNDS = {
    -- Scanners
    { files = { "scanner/cbot_fly_loop", "scanner/combat_scan_loop6" }, effect = "engine", range = 450, level = 0.8, loop = true, full = 0.45 },
    { files = { "scanner/scanner_photo1", "scanner/combat_scan1.wav", "scanner/combat_scan2.wav" }, effect = "signal", range = 600, level = 1 },
    -- Manhack
    { files = { "manhack/mh_engine_loop" }, effect = "buzz", range = 500, level = 0.65, loop = true, full = 0.2 },
    { files = { "manhack/grind_flesh" }, effect = "hit", range = 300, level = 0.9, rumble = true },
    { files = { "manhack/bat_away", "manhack/gib" }, effect = "hit", range = 400, level = 0.6 },
    { files = { "manhack/grind", "manhack/mh_blade_snick" }, effect = "signal", range = 300, level = 0.8 },
    { files = { "rmine_blades_", "turret_floor/deploy", "scanner/scanner_siren2" }, class = { "npc_manhack" }, effect = "signal", range = 300, level = 0.6 },
    -- Dropship and gunship
    { files = { "dropship_engine_", "dropship_onground_loop" }, effect = "engine", range = 1800, level = 1, loop = true, rumble = true },
    { files = { "combine_gunship/engine_", "combine_gunship/gunship_engine_loop" }, effect = "engine", range = 1800, level = 1, loop = true, rumble = true },
    { files = { "combine_gunship/attack_start", "combine_gunship/attack_stop" }, effect = "servo_heavy", range = 1500, level = 0.7, rumble = true },
    -- Helicopter
    { files = { "attack_helicopter/aheli_rotor_loop", "attack_helicopter/aheli_wash_loop" }, effect = "engine", range = 1800, level = 1, loop = true, rumble = true },
    { files = { "attack_helicopter/aheli_charge_up" }, effect = "charge", range = 1500, level = 0.6, rumble = true },
    { files = { "attack_helicopter/aheli_mine_seek_loop" }, effect = "tick", range = 700, level = 1, loop = true },
    -- Hunter
    { files = { "ministrider/ministrider_footstep" }, effect = "step", range = 600, level = 1, hostile = true, rumble = true },
    { files = { "ministrider/ministrider_fire" }, effect = "gun", range = 1000, level = 0.9 },
    { files = { "ministrider/ministrider_preflechette" }, effect = "signal", range = 800, level = 0.7 },
    { files = { "ministrider/flechette_explode" }, effect = "burst", range = 500, level = 1 },
    -- Metropolice. The player's own stunstick has its own effect.
    { files = { "stunstick/stunstick_fleshhit", "stunstick/stunstick_impact" }, class = { "npc_" }, effect = "hit", range = 300, level = 1, rumble = true },
    -- Strider. The gunship's belly cannon uses the same sounds.
    { files = { "strider/strider_minigun" }, effect = "gun", range = 1800, level = 1, rumble = true },
    { files = { "strider/charging" }, effect = "charge", range = 2000, level = 1, rumble = true },
    { files = { "npc/strider/fire" }, effect = "cannon", range = 2500, level = 1, rumble = true },
    { files = { "strider/strider_step" }, effect = "step_heavy", range = 1300, level = 1, rumble = true },
    { files = { "strider/strider_legstretch", "strider/creak" }, effect = "servo_heavy", range = 700, level = 0.5, rumble = true },
    -- Camera and turrets
    { files = { "alarms/klaxon1", "roller/remote_yes" }, class = { "npc_combine_camera" }, effect = "signal", range = 600, level = 1 },
    { files = { "turret_floor/shoot" }, effect = "gun", range = 900, level = 0.8 },
    { files = { "smg1/smg1_fire" }, class = { "npc_turret" }, effect = "gun", range = 900, level = 0.8 },
    { files = { "turret_floor/active", "turret_floor/alarm", "turret_floor/alert", "turret_floor/deploy" }, class = { "npc_turret" }, effect = "signal", range = 500, level = 0.8 },
    { files = { "turret_floor/ping" }, class = { "npc_turret" }, effect = "signal", range = 500, level = 0.45 },
    -- Antlion guard and grub
    { files = { "antlion_guard/foot_", "antlion_guard/far_foot_" }, effect = "step_heavy", range = 900, level = 0.9, hostile = true, rumble = true },
    { files = { "antlion_grub/squashed", "antlion_grub/agrub_squish" }, effect = "wet", range = 300, level = 1, rumble = true },
    -- Antlion worker: the spit in the air and where it lands. Wings of every antlion.
    { files = { "antlion/antlion_poisonball" }, effect = "buzz", range = 500, level = 0.6, loop = true },
    { files = { "antlion/antlion_shoot" }, class = { "grenade_spit" }, effect = "hit", range = 500, level = 0.9, rumble = true },
    { files = { "npc/antlion/fly1" }, class = { "npc_antlion" }, effect = "buzz", range = 600, level = 0.7, loop = true, air = true },
    -- Grenades of players and zombines
    { files = { "weapons/grenade/tick1" }, class = { "npc_grenade_frag" }, effect = "signal", range = 500, level = 1 },
    -- Zombine
    { files = { "zombine/zombine_readygrenade" }, effect = "signal", range = 600, level = 1 },
    -- DOG
    { files = { "dog/dog_footstep" }, effect = "step_heavy", range = 800, level = 0.5, rumble = true },
    { files = { "dog/dog_servo", "dog/dog_pneumatic" }, effect = "signal", range = 350, level = 0.4, rumble = true },
    { files = { "weapons/physcannon/" }, class = { "npc_dog" }, effect = "burst", range = 900, level = 1, rumble = true },
    -- Vortigaunt
    { files = { "vort/health_charge" }, effect = "charge", range = 300, level = 0.8, rumble = true },
    -- Barnacle
    { files = { "barnacle/barnacle_crunch", "barnacle/bcl_chew", "barnacle/neck_snap" }, effect = "wet", range = 400, level = 1 },
    { files = { "barnacle/barnacle_tongue_pull", "barnacle/barnacle_pull", "barnacle/barnacle_digesting", "barnacle/barnacle_gulp" }, effect = "wet", range = 350, level = 0.6 },
    -- Combine mine
    { files = { "combine_mine_active_loop" }, effect = "tick", range = 400, level = 0.8, loop = true },
    { files = { "combine_mine_deploy", "combine_mine_deactivate", "roller/blade_in", "roller/blade_cut" }, class = { "combine_mine" }, effect = "signal", range = 400, level = 1 },
    -- Chargers, also a vortigaunt charging the suit
    { files = { "items/medcharge4", "items/suitcharge1" }, effect = "tick", range = 250, level = 0.6, loop = true, charge = true, rumble = true },
    { files = { "items/medshot4", "items/suitchargeok1", "items/medshotno1", "items/suitchargeno1" }, effect = "signal", range = 250, level = 0.9, rumble = true },
    -- Thumper
    { files = { "machines/thumper_hit" }, effect = "cannon", range = 1500, level = 0.9, rumble = true },
    { files = { "machines/thumper_amb" }, effect = "engine", range = 800, level = 0.6, loop = true, rumble = true },
    { files = { "machines/thumper_startup", "machines/thumper_shutdown" }, effect = "charge", range = 800, level = 0.6, rumble = true },
    { files = { "machines/thumper_top" }, effect = "servo_heavy", range = 700, level = 0.4, rumble = true },
    -- Footsteps of the other NPCs. Those with an entry above also play plain steps, which are left out.
    { files = { "/foot", "footstep", "_foot", "/gear", "ph_step" }, class = { "npc_" }, except = { npc_hunter = true, npc_antlionguard = true, npc_strider = true, npc_dog = true, npc_manhack = true },
        effect = "step", range = 450, level = 0.8, hostile = true, step = true },
}
local STEP_GAP = 0.1         -- seconds between two steps of one NPC, whose foot and gear sounds come together

local CHANGE_VOLUME, STOP = 1, 4 -- sound flags

local function classOf( entity )
    if not IsValid( entity ) then return "" end
    if entity:IsWeapon() and IsValid( entity:GetOwner() ) then entity = entity:GetOwner() end
    return entity:GetClass()
end

local known = {}             -- [path] = indices that match its files

local function classify( data )
    local path = ( data.SoundName or "" ):lower():gsub( "\\", "/" ):gsub( "^[^%w_/]+", "" )
    local matches = known[path]
    if not matches then
        matches = {}
        for index, item in ipairs( SOUNDS ) do
            for _, part in ipairs( item.files ) do
                if path:find( part, 1, true ) then table.insert( matches, index ) break end
            end
        end
        known[path] = matches
    end
    for _, index in ipairs( matches ) do
        local classes = SOUNDS[index].class
        if not classes then return index, path end
        local class, except = classOf( data.Entity ), SOUNDS[index].except
        for _, start in ipairs( classes ) do
            if class:sub( 1, #start ) == start and not ( except and except[class] ) then return index, path end
        end
    end
end

local function soundPos( data )
    return data.Pos or IsValid( data.Entity ) and data.Entity:WorldSpaceCenter() or nil
end

local lastStep = {}

-- False for the second sound of one step.
local function isNewStep( entity )
    if CurTime() - ( lastStep[entity] or -1 ) < STEP_GAP then return false end
    lastStep[entity] = CurTime()
    return true
end
hook.Add( "EntityRemoved", "ConSuite.NpcSteps", function( entity ) lastStep[entity] = nil end )

-- Quiet steps, such as an antlion's, are weaker.
local function stepLevel( item, volume )
    return item.level * ( 0.4 + 0.6 * math.min( volume or 1, 1 ) )
end

local function levelOf( item, distance )
    return item.level * math.max( 1 - distance / item.range, 0 )
end

local MOST_HITS = 4          -- per player and tick, the strongest ones
local MOST_LOOPS = 3         -- per player
local MOST_SENT = 10         -- of each. The client picks, because rumble leaves some out.

if SERVER then
    local LOOP_INTERVAL = 0.05
    local SHOT_INTERVAL = 0.07   -- between two felt bullets of a gun
    local CHARGE_START, CHARGE_GAP = 1, 0.5 -- seconds a charger may take to give the first and the next point
    local CHARGE_REACH = 150
    local AIR_START = 0.4        -- seconds it takes to leave the ground
    local HOSTILE_INTERVAL = 0.25
    local HOSTILE_REPEAT = 5     -- for a client that was still loading
    local HIT_INTERVAL = 0.1     -- between two hits by the same attacker

    -- Guns with a looped sound.
    local GUNS = {
        npc_combinegunship = { path = "npc/combine_gunship/gunship_weapon_fire_loop6.wav", range = 1800, level = 1 },
        npc_helicopter = { path = "npc/attack_helicopter/aheli_weapon_fire_loop3.wav", range = 1800, level = 1 },
    }

    -- What did the damage -> sound files. count: numbered files.
    local CLAWS = { path = "npc/zombie/claw_strike%d.wav", count = 3, level = 1 }
    local CRAB = { path = "npc/headcrab/headbite.wav", count = 1, level = 0.8 }
    local HITS = {
        npc_zombie = CLAWS, npc_zombie_torso = CLAWS, npc_poisonzombie = CLAWS, npc_zombine = CLAWS,
        npc_fastzombie = { path = "npc/fast_zombie/claw_strike%d.wav", count = 3, level = 0.9 },
        npc_headcrab = CRAB, npc_headcrab_fast = CRAB, npc_headcrab_black = CRAB, npc_headcrab_poison = CRAB,
        npc_antlion = { path = "npc/zombie/claw_strike%d.wav", count = 3, level = 0.8 },
        npc_antlionguard = { path = "npc/antlion_guard/shove1.wav", count = 1, level = 1, effect = "hit_heavy" },
        npc_hunter = { path = "npc/ministrider/body_medium_impact_hard%d.wav", count = 6, level = 1, effect = "hit_heavy" },
        hunter_flechette = { path = "npc/ministrider/flechette_flesh_impact%d.wav", count = 4, level = 0.8 },
        npc_barnacle = { path = "npc/barnacle/barnacle_crunch%d.wav", first = 2, count = 3, level = 1 },
    }
    HITS.npc_fastzombie_torso = HITS.npc_fastzombie
    HITS.npc_antlion_worker = HITS.npc_antlion
    local GRAB = "npc/barnacle/barnacle_tongue_pull2.wav"

    util.AddNetworkString( "consuite_npc_hits" )
    util.AddNetworkString( "consuite_npc_loops" )

    local hits = {}              -- since the last tick: { effect, path, level, range, pos, player }
    local loops = {}             -- [entity] = { [path] = { index, volume, start, player, gain, points } }
    local nextLoops = 0
    local lastShot, lastHit, lifted = {}, {}, {}

    local function addLoop( entity, index, path, volume )
        local item = SOUNDS[index]
        loops[entity] = loops[entity] or {}
        local loop = loops[entity][path] or { index = index, start = CurTime() }
        loop.volume = math.min( volume / ( item.full or 1 ), 1 )
        if item.air then loop.start = CurTime() end
        if item.charge then
            local nearest = CHARGE_REACH
            loop.start, loop.gain, loop.player = CurTime(), nil, nil
            for _, ply in player.Iterator() do
                local distance = ply:WorldSpaceCenter():Distance( entity:WorldSpaceCenter() )
                if distance < nearest then nearest, loop.player = distance, ply end
            end
            if loop.player then loop.points = loop.player:Health() + loop.player:Armor() end
        end
        loops[entity][path] = loop
    end

    hook.Add( "EntityEmitSound", "ConSuite.Npcs", function( data )
        local index, path = classify( data )
        if not index then return end
        local item, flags = SOUNDS[index], data.Flags or 0
        if item.loop then
            if not IsValid( data.Entity ) then return end
            if bit.band( flags, STOP ) ~= 0 then
                if loops[data.Entity] then loops[data.Entity][path] = nil end
            else
                addLoop( data.Entity, index, path, data.Volume or 1 )
            end
        elseif bit.band( flags, CHANGE_VOLUME + STOP ) == 0 then
            if path:find( "thumper_shutdown", 1, true ) and data.Entity then loops[data.Entity] = nil end
            local pos, level = soundPos( data ), item.level
            if item.step then
                if not isNewStep( data.Entity ) then return end
                level = stepLevel( item, data.Volume )
            end
            if pos then table.insert( hits, { effect = item.effect, path = path, level = level, range = item.range, pos = pos, hostile = item.hostile and data.Entity, rumble = item.rumble } ) end
        end
    end )

    hook.Add( "PostEntityFireBullets", "ConSuite.Npcs", function( entity, data )
        local shooter = IsValid( data.Attacker ) and data.Attacker or entity
        local gun = IsValid( shooter ) and GUNS[shooter:GetClass()]
        if not gun or CurTime() - ( lastShot[shooter] or 0 ) < SHOT_INTERVAL then return end
        lastShot[shooter] = CurTime()
        table.insert( hits, { effect = "gun", path = gun.path, level = gun.level, range = gun.range, pos = shooter:WorldSpaceCenter(), rumble = true } )
    end )

    hook.Add( "PostEntityTakeDamage", "ConSuite.Npcs", function( victim, damage )
        if not victim:IsPlayer() then return end
        local source = damage:GetInflictor()
        if not IsValid( source ) then source = damage:GetAttacker() end
        local hit = IsValid( source ) and HITS[source:GetClass()]
        if not hit or damage:IsBulletDamage() or CurTime() - ( lastHit[source] or 0 ) < HIT_INTERVAL then return end
        lastHit[source] = CurTime()
        local path = hit.path:format( math.random( hit.first or 1, hit.count ) )
        table.insert( hits, { effect = hit.effect or "hit", path = path, level = hit.level, pos = source:WorldSpaceCenter(), player = victim, rumble = true } )
    end )

    hook.Add( "EntityRemoved", "ConSuite.Npcs", function( entity )
        loops[entity], lastShot[entity], lastHit[entity], lifted[entity] = nil, nil, nil, nil
    end )

    local function isHostile( entity, ply )
        return IsValid( entity ) and entity:IsNPC() and entity:Disposition( ply ) == D_HT
    end

    local function strongest( list, ply, most )
        local found, eye = {}, ply:EyePos()
        for _, item in ipairs( list ) do
            local level = 0
            if item.player then
                level = item.player == ply and item.level or 0
            elseif not item.hostile or isHostile( item.hostile, ply ) then
                level = levelOf( item, eye:Distance( item.pos ) )
            end
            if level >= LEAST then table.insert( found, { item = item, level = level } ) end
        end
        table.sort( found, function( a, b ) return a.level > b.level end )
        for i = #found, most + 1, -1 do found[i] = nil end
        return found
    end

    local function send( message, list, most )
        for _, ply in player.Iterator() do
            local found = strongest( list, ply, most )
            if #found > 0 then
                net.Start( message, true )
                net.WriteUInt( #found, 4 )
                for _, entry in ipairs( found ) do
                    if entry.item.key then net.WriteString( entry.item.key ) end
                    net.WriteString( entry.item.effect )
                    net.WriteString( entry.item.path )
                    net.WriteFloat( entry.level )
                    net.WriteVector( entry.item.pos )
                    net.WriteBool( entry.item.rumble == true )
                end
                net.Send( ply )
            end
        end
    end

    -- A charger runs while its user gains points.
    local function charging( loop )
        local ply, now = loop.player, CurTime()
        if not IsValid( ply ) then return false end
        local points = ply:Health() + ply:Armor()
        if points > loop.points then loop.gain = now end
        loop.points = points
        if loop.gain then return now - loop.gain < CHARGE_GAP end
        return now - loop.start < CHARGE_START
    end

    local function sendLoops()
        local list = {}
        for entity, items in pairs( loops ) do
            if not IsValid( entity ) or entity:IsNPC() and entity:GetNPCState() == NPC_STATE_DEAD then
                loops[entity] = nil
            else
                -- One engine for each entity, the loudest of its sounds.
                local best = {}
                for path, loop in pairs( items ) do
                    local item = SOUNDS[loop.index]
                    if item.charge and not charging( loop ) or item.air and CurTime() - loop.start > AIR_START and entity:OnGround() then
                        items[path] = nil
                    elseif loop.volume > ( best[item.effect] and best[item.effect].volume or 0 ) then
                        best[item.effect] = { volume = loop.volume, path = path, item = item }
                    end
                end
                for effect, loop in pairs( best ) do
                    table.insert( list, {
                        key = entity:EntIndex() .. effect, effect = effect, path = loop.path, range = loop.item.range,
                        level = loop.item.level * math.min( loop.volume, 1 ), pos = entity:WorldSpaceCenter(), rumble = loop.item.rumble,
                    } )
                end
                if not next( items ) then loops[entity] = nil end
            end
        end
        if #list > 0 then send( "consuite_npc_loops", list, MOST_SENT ) end
    end

    -- Some steps play on the client only, which does not know who is hostile.
    util.AddNetworkString( "consuite_hostile" )
    local told, nextHostile, nextRepeat = {}, 0, 0 -- told[player][entity index] = true

    local function tellHostile()
        if CurTime() < nextHostile and nextHostile - CurTime() < 1 then return end
        nextHostile = CurTime() + HOSTILE_INTERVAL
        local all = CurTime() >= nextRepeat or nextRepeat - CurTime() > HOSTILE_REPEAT
        if all then nextRepeat = CurTime() + HOSTILE_REPEAT end
        for _, ply in player.Iterator() do
            local now, before, changes = {}, told[ply] or {}, {}
            for _, npc in ents.Iterator() do
                if npc:IsNPC() and isHostile( npc, ply ) then now[npc:EntIndex()] = true end
            end
            for index in pairs( now ) do if all or not before[index] then table.insert( changes, index ) end end
            for index in pairs( before ) do if not now[index] then table.insert( changes, index ) end end
            if #changes > 0 then
                net.Start( "consuite_hostile" )
                net.WriteUInt( #changes, 16 )
                for _, index in ipairs( changes ) do
                    net.WriteUInt( index, 16 )
                    net.WriteBool( now[index] == true )
                end
                net.Send( ply )
                told[ply] = now
            end
        end
    end

    local function watchBarnacles()
        for _, ply in player.Iterator() do
            local now = ply:IsEFlagSet( EFL_IS_BEING_LIFTED_BY_BARNACLE )
            if now and not lifted[ply] then
                table.insert( hits, { effect = "wet", path = GRAB, level = 1, pos = ply:EyePos(), player = ply, rumble = true } )
            end
            lifted[ply] = now
        end
    end

    hook.Add( "Tick", "ConSuite.Npcs", function()
        watchBarnacles()
        tellHostile()
        if #hits > 0 then
            send( "consuite_npc_hits", hits, MOST_SENT )
            hits = {}
        end
        if CurTime() < nextLoops and nextLoops - CurTime() < 1 or not next( loops ) then return end
        nextLoops = CurTime() + LOOP_INTERVAL
        sendLoops()
    end )
    return
end

local MERGE_TIME = 0.04      -- the same file again within this is one event
local lastTime = {}
local hostile = {}           -- [entity index] = true

net.Receive( "consuite_hostile", function()
    for _ = 1, net.ReadUInt( 16 ) do
        local index, state = net.ReadUInt( 16 ), net.ReadBool()
        hostile[index] = state or nil
    end
end )

function ConSuite.IsHostile( entity ) return hostile[entity:EntIndex()] or false end

local function isFelt( rumble )
    return rumble or ConSuite.HapticsActive()
end

local SPEAKER_GAIN = 1.5     -- brings the sounds up to full volume at the charger

local function play( effect, path, level, pos, rumble )
    ConSuite.PlaySpeakerSound( path, level * SPEAKER_GAIN )
    if not isFelt( rumble ) then return end
    level = level * ConSuite.cvars.npcs:GetFloat()
    if level < LEAST or RealTime() - ( lastTime[path] or 0 ) < MERGE_TIME then return end
    lastTime[path] = RealTime()
    ConSuite.PlayPhysics( effect, path, level, pos, rumble )
end

-- Some loops run on the client only, such as a manhack's engine.
local LOOP_INTERVAL = 0.05
local loops, nextLoops = {}, 0 -- [entity] = { [path] = { index, volume } }

hook.Add( "Think", "ConSuite.NpcLoops", function()
    if RealTime() < nextLoops or not next( loops ) then return end
    nextLoops = RealTime() + LOOP_INTERVAL
    local list, eye = {}, EyePos()
    for entity, items in pairs( loops ) do
        if not IsValid( entity ) then
            loops[entity] = nil
        elseif not entity:IsDormant() then
            local best = {}          -- one for each effect, the loudest
            for path, loop in pairs( items ) do
                local item = SOUNDS[loop.index]
                if loop.volume > ( best[item.effect] and best[item.effect].volume or 0 ) then
                    best[item.effect] = { volume = loop.volume, path = path, item = item }
                end
            end
            local pos = entity:WorldSpaceCenter()
            for effect, loop in pairs( best ) do
                local level = levelOf( loop.item, eye:Distance( pos ) ) * loop.volume * ConSuite.cvars.npcs:GetFloat()
                if level >= LEAST and isFelt( loop.item.rumble ) then
                    table.insert( list, { key = entity:EntIndex() .. effect, effect = effect, path = loop.path, level = level, pos = pos, rumble = loop.item.rumble } )
                end
            end
        end
    end
    table.sort( list, function( a, b ) return a.level > b.level end )
    for i = 1, math.min( #list, MOST_LOOPS ) do
        local item = list[i]
        ConSuite.HoldPhysics( item.key, item.path, item.level, item.pos, item.effect, item.rumble )
    end
end )

-- Sounds from animations can play on the client only.
hook.Add( "EntityEmitSound", "ConSuite.Npcs", function( data )
    local index, path = classify( data )
    if not index then return end
    local item, flags, pos = SOUNDS[index], data.Flags or 0, soundPos( data )
    if item.loop then
        -- Loops with an end of their own are left to the server.
        if item.charge or item.air or not IsValid( data.Entity ) then return end
        loops[data.Entity] = loops[data.Entity] or {}
        loops[data.Entity][path] = bit.band( flags, STOP ) == 0 and { index = index, volume = math.min( ( data.Volume or 1 ) / ( item.full or 1 ), 1 ) } or nil
        return
    end
    if bit.band( flags, CHANGE_VOLUME + STOP ) ~= 0 then return end
    if not pos or item.hostile and not ( IsValid( data.Entity ) and hostile[data.Entity:EntIndex()] ) then return end
    local level = levelOf( item, EyePos():Distance( pos ) )
    if item.step then
        if not isNewStep( data.Entity ) then return end
        level = level * stepLevel( item, data.Volume ) / item.level
    end
    play( item.effect, path, level, pos, item.rumble )
end )

net.Receive( "consuite_npc_hits", function()
    local played = 0
    for _ = 1, net.ReadUInt( 4 ) do
        local effect, path, level, pos, rumble = net.ReadString(), net.ReadString(), net.ReadFloat(), net.ReadVector(), net.ReadBool()
        if played < MOST_HITS and isFelt( rumble ) then
            played = played + 1
            play( effect, path, level, pos, rumble )
        end
    end
end )

net.Receive( "consuite_npc_loops", function()
    local held = 0
    for _ = 1, net.ReadUInt( 4 ) do
        local key, effect, path, level, pos, rumble = net.ReadString(), net.ReadString(), net.ReadString(), net.ReadFloat(), net.ReadVector(), net.ReadBool()
        ConSuite.HoldSpeakerSound( path, level * SPEAKER_GAIN )
        if held < MOST_LOOPS and isFelt( rumble ) then
            held = held + 1
            ConSuite.HoldPhysics( key, path, level * ConSuite.cvars.npcs:GetFloat(), pos, effect, rumble )
        end
    end
end )
