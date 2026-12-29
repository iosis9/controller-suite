-- Lists pads and pulses the left, right and both trigger motors for one second each.
print( "ready", consuite.ready, consuite.error )
local pad
for _ = 1, 50 do
    if consuite.Poll() > 0 then
        for _, p in ipairs( consuite.GetPads() ) do
            print( p.slot, p.name, p.type, p.transport, "trigger_rumble=" .. tostring( p.trigger_rumble ) )
            if p.trigger_rumble and not pad then pad = p end
        end
        if pad then break end
    end
    sleep( 100 )
end
if not pad then
    print( "no pad with trigger rumble" )
    return
end

-- RawInput correlates with XInput/WGI over a few updates before trigger rumble works.
for _ = 1, 50 do
    consuite.Poll()
    sleep( 50 )
end

print( "left" ) print( consuite.RumbleTriggers( pad.slot, 1, 0, 1000 ) ) sleep( 1200 )
print( "right" ) print( consuite.RumbleTriggers( pad.slot, 0, 1, 1000 ) ) sleep( 1200 )
print( "both" ) print( consuite.RumbleTriggers( pad.slot, 1, 1, 1000 ) ) sleep( 1200 )
print( "off" ) print( consuite.RumbleTriggers( pad.slot, 0, 0, 0 ) )
