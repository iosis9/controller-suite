-- Input check: lists pads and prints the state for a few seconds.
print( "ready", consuite.ready, consuite.error )
for _ = 1, 30 do
    if consuite.Poll() > 0 then break end
    sleep( 50 )
end

local pads = consuite.GetPads()
print( "pads", #pads )
for _, p in ipairs( pads ) do
    print( p.slot, p.name, p.type, p.transport, "steam_virtual=" .. tostring( p.steam_virtual ), "touchpads=" .. p.touchpads, "trigger_rumble=" .. tostring( p.trigger_rumble ) )
end

local s = {}
for _ = 1, #pads > 0 and 6 or 0 do
    consuite.Poll()
    for _, p in ipairs( pads ) do
        consuite.GetState( p.slot, s )
        print( p.slot, ( "L %.2f %.2f  R %.2f %.2f  T %.2f %.2f  buttons %x" ):format( s.lx, s.ly, s.rx, s.ry, s.lt, s.rt, s.buttons ) )
    end
    sleep( 250 )
end
print( "bad slot", consuite.GetState( 99, s ), consuite.Rumble( 99, 1, 1, 10 ), consuite.RumbleTriggers( 99, 1, 1, 10 ) )
