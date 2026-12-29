-- Full screen settings menu, for the pad and for mouse and keyboard. Everything is painted by one panel, which also
-- records where the clickable areas are.
--
-- Pad: LB/RB tabs, D-pad or left stick moves and changes values, right stick scrolls, A selects, X default, B back.
-- Keyboard: Q/E, arrows or WASD, Enter or Space, R, Esc. Mouse: click, drag sliders, wheel, right click for default.

local FAST_ROWS = 14              -- rows per second at full right stick
local WHEEL_ROWS = 2

local style = ConSuite.Style
local px = style.px
local bits = ConSuite.ButtonBits
local vars = ConSuite.cvars

local root
local tab = 1
local focus, column = {}, "tap"   -- [tab] = row index; column of the button rows
local offsets, targets = {}, {}   -- [tab] = scroll position, and where it is going
local picker                      -- { button, kind, index, offset }
local device = "mouse"            -- "pad", "keys" or "mouse": what was used last, for the hints
local previous, ignored = 0, 0
local mouseX, mouseY = 0, 0
local dragging                    -- function( x ) while a slider is held
local areas = {}                  -- { x, y, w, h, click, reset, wheel, hover }
local fast = 0
local keysDown = {}

function ConSuite.SettingsOpen() return IsValid( root ) end

-- Rows ------------------------------------------------------------------------------------------------------------

local function header( name ) return { kind = "header", name = name } end
local function toggle( name, var ) return { kind = "toggle", name = name, var = var } end
local function slider( name, var, step, decimals ) return { kind = "slider", name = name, var = var, step = step, decimals = decimals or 0 } end
local function choice( name, var, options ) return { kind = "choice", name = name, var = var, options = options } end

local AIM_ASSIST = { { "0", "Off" }, { "1", "Modern" }, { "2", "Classic lock-on" } }
local FEEDBACK = { { "0", "Off" }, { "1", "Rumble" }, { "2", "Audio haptics" } }

local buttonRows = { header( "Presets" ) }
for _, preset in ipairs( ConSuite.Presets ) do table.insert( buttonRows, { kind = "preset", name = preset.name, preset = preset } ) end
table.insert( buttonRows, { kind = "header", name = "Buttons", columns = true } )
for _, button in ipairs( ConSuite.Buttons ) do table.insert( buttonRows, { kind = "button", name = button.name, button = button } ) end
table.insert( buttonRows, header( "Behaviour" ) )
table.insert( buttonRows, slider( "Hold time, seconds", vars.hold_time, 0.05, 2 ) )
table.insert( buttonRows, toggle( "Toggle sprint", vars.toggle_sprint ) )
table.insert( buttonRows, toggle( "Toggle crouch", vars.toggle_duck ) )
table.insert( buttonRows, toggle( "Toggle secondary attack", vars.toggle_aim ) )

local TABS = {
    { name = "General", rows = {
        toggle( "Controller input", vars.enabled ),
        header( "Look" ),
        slider( "Horizontal speed", vars.sens_x, 10 ),
        slider( "Vertical speed", vars.sens_y, 10 ),
        slider( "Response curve", vars.look_curve, 0.1, 1 ),
        slider( "Right stick deadzone", vars.deadzone_right, 0.01, 2 ),
        toggle( "Invert vertical look", vars.invert_y ),
        header( "Aim assist" ),
        choice( "Mode", vars.aimassist, AIM_ASSIST ),
        slider( "Slowdown (modern)", vars.aimassist_slowdown, 0.05, 2 ),
        slider( "Rotation (modern)", vars.aimassist_rotation, 0.05, 2 ),
        toggle( "Snap when aiming (modern)", vars.aimassist_snap ),
        header( "Movement" ),
        slider( "Response curve", vars.move_curve, 0.1, 1 ),
        slider( "Left stick deadzone", vars.deadzone_left, 0.01, 2 ),
        header( "Vibration" ),
        choice( "Mode", vars.feedback, FEEDBACK ),
        slider( "Rumble strength", vars.rumble, 0.05, 2 ),
        slider( "Own footsteps", vars.footsteps, 0.05, 2 ),
        slider( "Nearby physics", vars.physics, 0.05, 2 ),
        slider( "Nearby NPCs and machines", vars.npcs, 0.05, 2 ),
        header( "Physgun" ),
        slider( "Rotation speed", vars.rotate_speed, 10 ),
        slider( "Distance speed", vars.prop_distance_speed, 1 ),
        header( "Menu cursor" ),
        slider( "Stick speed", vars.cursor_speed, 0.1, 1 ),
    } },
    { name = "Buttons", rows = buttonRows, buttons = true },
    { name = "DualSense", haptics = true, rows = {
        header( "Audio haptics" ),
        choice( "Vibration mode", vars.feedback, FEEDBACK ),
        slider( "Volume", vars.haptic_volume, 0.05, 2 ),
        slider( "Reload volume", vars.haptic_reload, 0.05, 2 ),
        slider( "Low-pass, Hz", vars.haptic_lowpass, 10 ),
        toggle( "On with mouse and keyboard", vars.feedback_always ),
        { kind = "run", name = "Play a test shot", run = function() ConSuite.PlayEffect( "pistol" ) end },
        header( "Speaker" ),
        slider( "Health and suit sounds", vars.speaker, 0.05, 2 ),
        header( "Adaptive triggers" ),
        slider( "Resistance", vars.triggers, 0.05, 2 ),
        header( "Touchpad" ),
        slider( "Menu cursor speed", vars.touch_speed, 0.1, 1 ),
    } },
    { name = "Xbox", impulse = true, rows = {
        header( "Impulse triggers" ),
        slider( "Strength", vars.trigger_rumble, 0.05, 2 ),
        { kind = "run", name = "Test left trigger", run = function() ConSuite.PulseTrigger( "lt", 1, 0.6 ) end },
        { kind = "run", name = "Test right trigger", run = function() ConSuite.PulseTrigger( "rt", 1, 0.6 ) end },
    } },
}

local function rows() return TABS[tab].rows end
local function focused() return rows()[focus[tab]] end

local function setNumber( row, value )
    value = math.Round( value / row.step ) * row.step
    value = math.Clamp( value, row.var:GetMin(), row.var:GetMax() )
    row.var:SetString( string.format( "%." .. row.decimals .. "f", value ) )
end

local function stepChoice( row, direction, wrap )
    local at = 1
    for i, option in ipairs( row.options ) do
        if option[1] == row.var:GetString() then at = i end
    end
    at = at + direction
    if wrap then at = ( at - 1 ) % #row.options + 1 end
    if row.options[at] then row.var:SetString( row.options[at][1] ) end
end

local function actionName( convar )
    local action = ConSuite.Actions[convar:GetString()]
    return action and action.name or "None"
end

local function openPicker( row, kind )
    picker = { button = row.button, kind = kind, index = 1 }
    for i, action in ipairs( ConSuite.ActionList ) do
        if action.id == row.button[kind]:GetString() then picker.index = i end
    end
end

local function pick( index )
    picker.button[picker.kind]:SetString( ConSuite.ActionList[index].id )
    picker = nil
end

local function activate( row )
    if row.kind == "toggle" then
        row.var:SetString( row.var:GetBool() and "0" or "1" )
    elseif row.kind == "choice" then
        stepChoice( row, 1, true )
    elseif row.kind == "preset" then
        ConSuite.ApplyPreset( row.preset.id )
    elseif row.kind == "button" then
        openPicker( row, column )
    elseif row.kind == "run" then
        row.run()
    end
end

local function adjust( row, direction, repeated )
    if row.kind == "slider" then
        setNumber( row, row.var:GetFloat() + direction * row.step )
    elseif row.kind == "toggle" then
        row.var:SetString( direction > 0 and "1" or "0" )
    elseif row.kind == "choice" and not repeated then
        stepChoice( row, direction )
    elseif row.kind == "button" then
        column = direction > 0 and "hold" or "tap"
    end
end

local function reset( row )
    local var = row.var or row.button and row.button[column]
    if var then var:SetString( var:GetDefault() ) end
end

-- Layout ----------------------------------------------------------------------------------------------------------

local function rowHeight( row ) return px( row.kind == "header" and 50 or 46 ) end

-- Top of a row in its list, and the height of the whole list.
local function rowTop( index )
    local y = 0
    for i, row in ipairs( rows() ) do
        if i == index then return y end
        y = y + rowHeight( row )
    end
    return y
end

local function listHeight() return ScrH() - px( 48 ) * 2 - px( 56 ) - px( 48 ) - px( 16 ) * 2 end

local function showFocus()
    local total = rowTop()
    -- The first row brings the header above it along.
    local middle = rowTop( focus[tab] ) + px( 23 )
    targets[tab] = math.Clamp( middle - listHeight() / 2, 0, math.max( total - listHeight(), 0 ) )
end

local function moveFocus( direction )
    local at = focus[tab] + direction
    while rows()[at] and rows()[at].kind == "header" do at = at + direction end
    if rows()[at] then focus[tab] = at end
    showFocus()
end

local function setTab( value )
    tab = ( value - 1 ) % #TABS + 1
    picker, dragging = nil, nil
    if not focus[tab] then
        focus[tab] = 0
        moveFocus( 1 )
    end
end

-- Painting --------------------------------------------------------------------------------------------------------

local function inside( x, y, area )
    return x >= area.x and y >= area.y and x < area.x + area.w and y < area.y + area.h
end

local function addArea( x, y, w, h, area )
    area.x, area.y, area.w, area.h = x, y, w, h
    table.insert( areas, area )
end

-- The part of a row inside the list, so that hidden parts cannot be clicked.
local function addRowArea( x, y, w, h, top, bottom, area )
    local from, to = math.max( y, top ), math.min( y + h, bottom )
    if to > from then addArea( x, from, w, to - from, area ) end
end

local function valueText( row )
    if row.kind == "preset" then return ConSuite.PresetActive( row.preset ) and "Active" or "" end
    if not row.var then return "" end
    local function text( value )
        if row.kind == "slider" then return string.format( "%." .. row.decimals .. "f", tonumber( value ) or 0 ) end
        if row.kind == "toggle" then return tobool( value ) and "On" or "Off" end
        for _, option in ipairs( row.options ) do
            if option[1] == value then return option[2] end
        end
        return value
    end
    return text( row.var:GetString() ) .. " (Default: " .. text( row.var:GetDefault() ) .. ")"
end

local function paintSlider( row, x, y, w, h, top, bottom )
    local low, high = row.var:GetMin(), row.var:GetMax()
    local share = math.Clamp( ( row.var:GetFloat() - low ) / ( high - low ), 0, 1 )
    local thick, knob = px( 6 ), px( 16 )
    draw.RoundedBox( thick / 2, x, y + ( h - thick ) / 2, w, thick, style.BAR )
    if share > 0 then draw.RoundedBox( thick / 2, x, y + ( h - thick ) / 2, math.max( w * share, thick ), thick, style.OUTLINE ) end
    draw.RoundedBox( knob / 2, x + ( w - knob ) * share, y + ( h - knob ) / 2, knob, knob, style.TEXT )
    addRowArea( x - knob / 2, y, w + knob, h, top, bottom, {
        click = function( mx )
            dragging = function( at ) setNumber( row, low + ( high - low ) * math.Clamp( ( at - x - knob / 2 ) / ( w - knob ), 0, 1 ) ) end
            dragging( mx )
        end,
        reset = function() reset( row ) end,
    } )
end

local function paintRows( x, y, w, h )
    draw.RoundedBox( style.RADIUS, x, y, w, h, style.PANE )
    local total = rowTop()
    targets[tab] = math.Clamp( targets[tab] or 0, 0, math.max( total - h, 0 ) )
    offsets[tab] = style.Approach( offsets[tab], targets[tab] )
    local pad, cell = px( 16 ), px( 190 )

    render.SetScissorRect( x, y, x + w, y + h, true )
    local ry = y - math.Round( offsets[tab] )
    for i, row in ipairs( rows() ) do
        local rh = rowHeight( row )
        if ry + rh > y and ry < y + h then
            local middle = ry + rh / 2
            if row.kind == "header" then
                draw.SimpleText( row.name, "ConSuiteSmall", x + pad, ry + rh - px( 8 ), style.OUTLINE, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM )
                if row.columns then
                    draw.SimpleText( "Press", "ConSuiteSmall", x + w - pad / 2 - cell * 1.5 - px( 3 ), ry + rh - px( 8 ), style.TEXT_WEAK, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM )
                    draw.SimpleText( "Hold", "ConSuiteSmall", x + w - pad / 2 - cell * 0.5 - px( 3 ), ry + rh - px( 8 ), style.TEXT_WEAK, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM )
                end
            else
                local selected = i == focus[tab]
                if selected then draw.RoundedBox( style.RADIUS, x, ry, w, rh, picker and style.ACCENT_WEAK or style.ACCENT ) end
                addRowArea( x, ry, w, rh, y, y + h, {
                    hover = function() focus[tab] = i end,
                    click = function() focus[tab] = i activate( row ) end,
                    reset = function() focus[tab] = i reset( row ) end,
                } )
                local color = selected and style.TEXT or style.TEXT_WEAK
                if row.kind == "button" then
                    draw.SimpleText( style.Fit( row.name, "ConSuiteText", w - cell * 2 - pad * 2 ), "ConSuiteText", x + pad, middle, color, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER )
                    for slot, kind in ipairs( { "tap", "hold" } ) do
                        local cx, cw = x + w - pad / 2 - cell * ( 3 - slot ), cell - px( 6 )
                        local current = selected and column == kind
                        draw.RoundedBox( 5, cx, ry + px( 4 ), cw, rh - px( 8 ), current and style.TEXT or style.TILE )
                        draw.SimpleText( style.Fit( actionName( row.button[kind] ), "ConSuiteSmall", cw - px( 12 ) ), "ConSuiteSmall", cx + cw / 2, middle,
                            current and style.TILE_SELECTED or style.TEXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER )
                        addRowArea( cx, ry, cell, rh, y, y + h, {
                            hover = function() focus[tab], column = i, kind end,
                            click = function() focus[tab], column = i, kind openPicker( row, kind ) end,
                            reset = function() focus[tab], column = i, kind reset( row ) end,
                        } )
                    end
                else
                    draw.SimpleText( row.name, "ConSuiteText", x + pad, middle, color, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER )
                    draw.SimpleText( valueText( row ), "ConSuiteText", x + w - pad, middle, style.TEXT, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER )
                    if row.kind == "slider" then
                        local sw = math.min( w * 0.3, px( 420 ) )
                        paintSlider( row, x + w - pad - px( 220 ) - sw, ry, sw, rh, y, y + h )
                    end
                end
            end
        end
        ry = ry + rh
    end
    render.SetScissorRect( 0, 0, 0, 0, false )
    style.ScrollBar( x + w, y, h, offsets[tab], total )
    addArea( x, y, w, h, { wheel = function( steps ) targets[tab] = targets[tab] - steps * WHEEL_ROWS * px( 46 ) end } )
end

-- The list of actions takes the place of the rows.
local function paintPicker( x, y, w, h )
    draw.RoundedBox( style.RADIUS, x, y, w, h, style.PANE )
    local pad, rh = px( 16 ), px( 38 )
    local title = picker.button.name .. ( picker.kind == "tap" and ", press" or ", hold" )
    draw.SimpleText( style.Fit( title, "ConSuiteText", w - pad * 2 ), "ConSuiteText", x + pad, y + px( 24 ), style.TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER )
    y, h = y + px( 48 ), h - px( 48 )
    local total = #ConSuite.ActionList * rh
    picker.target = math.Clamp( picker.target or style.ScrollTo( picker.index - 1, rh, h, total ), 0, math.max( total - h, 0 ) )
    picker.offset = style.Approach( picker.offset, picker.target )
    local current = picker.button[picker.kind]:GetString()

    -- Clicks next to the list go back.
    addArea( 0, 0, ScrW(), ScrH(), { click = function() picker = nil end } )
    render.SetScissorRect( x, y, x + w, y + h, true )
    for i, action in ipairs( ConSuite.ActionList ) do
        local ry = y + ( i - 1 ) * rh - math.Round( picker.offset )
        if ry + rh > y and ry < y + h then
            if i == picker.index then draw.RoundedBox( style.RADIUS, x, ry, w, rh, style.ACCENT ) end
            draw.SimpleText( action.name, "ConSuiteSmall", x + pad, ry + rh / 2, ( i == picker.index or action.id == current ) and style.TEXT or style.TEXT_WEAK, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER )
            local note = action.id == "tools" and not ConSuite.HasToolList() and "Needs Advanced Toolgun [Hotbar]" or action.id == current and "Current"
            if note then draw.SimpleText( note, "ConSuiteSmall", x + w - pad, ry + rh / 2, style.TEXT_WEAK, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER ) end
            addRowArea( x, ry, w, rh, y, y + h, { hover = function() picker.index = i end, click = function() pick( i ) end } )
        end
    end
    render.SetScissorRect( 0, 0, 0, 0, false )
    style.ScrollBar( x + w, y, h, picker.offset, total )
    addArea( x, y, w, h, { wheel = function( steps ) picker.target = picker.target - steps * WHEEL_ROWS * rh end } )
end

local function back()
    if picker then picker = nil else ConSuite.CloseSettings() end
end

local function paint( _, w, h )
    areas = {}
    surface.SetDrawColor( style.DIM )
    surface.DrawRect( 0, 0, w, h )

    local lb, rb = style.ShoulderNames()
    local pad = device == "pad"
    style.Tabs( TABS, tab, pad and lb or "Q", pad and rb or "E", function( i, x, y, tw, th )
        addArea( x, y, tw, th, { click = function() setTab( i ) end } )
    end )
    local margin, gap = px( 48 ), px( 16 )
    local top, height = margin + px( 56 ) + gap, listHeight()

    surface.SetFont( "ConSuiteSmall" )
    local closeWidth = surface.GetTextSize( "Close" ) + px( 16 )
    style.Key( "Close", w - margin - px( 12 ) - closeWidth, margin + px( 28 ) )
    addArea( w - margin - px( 12 ) - closeWidth, margin, closeWidth, px( 56 ), { click = function() ConSuite.CloseSettings() end } )

    local listWidth = w - margin * 2
    if TABS[tab].buttons then
        listWidth = px( 700 )
        local x, side = margin + listWidth + gap, w - margin * 2 - listWidth - gap
        local row = picker or focused()
        draw.RoundedBox( style.RADIUS, x, top, side, height, style.PANE )
        ConSuite.PaintPad( x, top, side, height, row.button and row.button.id )
    end
    if picker then paintPicker( margin, top, listWidth, height ) else paintRows( margin, top, listWidth, height ) end

    local extra = TABS[tab].haptics and ConSuite.HapticsStatus() or TABS[tab].impulse and ConSuite.ImpulseStatus()
    local status = ( ConSuite.StatusText() .. ( extra and "\n" .. extra or "" ) ):gsub( "\n", ". " )
    if pad then
        style.Hints( { { face = "bottom", text = "Select" }, { face = "left", text = "Default" }, { face = "right", text = picker and "Back" or "Close" } }, status )
    else
        style.Hints( { { keys = { "Enter" }, text = "Select" }, { keys = { "R", "Right click" }, text = "Default" }, { keys = { "Esc" }, text = picker and "Back" or "Close" } }, status )
    end
end

-- Controls --------------------------------------------------------------------------------------------------------

-- The last matching area lies on top.
local function areaAt( x, y, field )
    for i = #areas, 1, -1 do
        if areas[i][field] and inside( x, y, areas[i] ) then return areas[i] end
    end
end

local function select()
    if picker then pick( picker.index ) else activate( focused() ) end
end

local function resetFocused()
    if not picker then reset( focused() ) end
end

local updateDirection = style.Repeater( function( dx, dy, repeated )
    if picker then
        if dy == 0 then return end
        picker.index = math.Clamp( picker.index + dy, 1, #ConSuite.ActionList )
        picker.target = nil
    elseif dy ~= 0 then
        moveFocus( dy )
    else
        adjust( focused(), dx, repeated )
    end
end )

local KEYS = {
    { KEY_Q, function() setTab( tab - 1 ) end }, { KEY_E, function() setTab( tab + 1 ) end },
    { KEY_ENTER, select }, { KEY_PAD_ENTER, select }, { KEY_SPACE, select }, { KEY_R, resetFocused },
}
local KEY_DIRECTIONS = { up = { KEY_UP, KEY_W }, down = { KEY_DOWN, KEY_S }, left = { KEY_LEFT, KEY_A }, right = { KEY_RIGHT, KEY_D } }

local function updateKeys()
    for _, entry in ipairs( KEYS ) do
        local down = input.IsKeyDown( entry[1] )
        if down and keysDown[entry[1]] == false then
            device = "keys"
            entry[2]()
        end
        keysDown[entry[1]] = down
    end
    for direction, keys in pairs( KEY_DIRECTIONS ) do
        if input.IsKeyDown( keys[1] ) or input.IsKeyDown( keys[2] ) then
            device = "keys"
            return direction
        end
    end
end

local function updateMouse()
    local x, y = input.GetCursorPos()
    local moved = math.abs( x - mouseX ) + math.abs( y - mouseY ) > 1
    mouseX, mouseY = x, y
    if dragging then
        if input.IsMouseDown( MOUSE_LEFT ) then dragging( x ) else dragging = nil end
    elseif moved then
        device = "mouse"
        local area = areaAt( x, y, "hover" )
        -- With the action list open, only its own rows react.
        if area and ( not picker or areaAt( x, y, "click" ) == area ) then area.hover() end
    end
end

local function mousePressed( _, code )
    device = "mouse"
    local x, y = input.GetCursorPos()
    local field = code == MOUSE_LEFT and "click" or code == MOUSE_RIGHT and not picker and "reset"
    local area = field and areaAt( x, y, field )
    if area then area[field]( x ) end
end

local function mouseWheeled( _, steps )
    local area = areaAt( mouseX, mouseY, "wheel" )
    if area then area.wheel( steps ) end
    return true
end

local function updateFast( state )
    local _, y = ConSuite.ShapeStick( state.rx, state.ry, vars.deadzone_right:GetFloat(), 1.5 )
    if y == 0 then
        fast = 0
        return
    end
    device = "pad"
    fast = fast + y * FAST_ROWS * math.min( RealFrameTime(), 0.1 )
    while math.abs( fast ) >= 1 do
        local step = fast > 0 and 1 or -1
        fast = fast - step
        if picker then
            picker.index, picker.target = math.Clamp( picker.index + step, 1, #ConSuite.ActionList ), nil
        else
            moveFocus( step )
        end
    end
end

-- Called once per frame.
function ConSuite.UpdateSettings( state )
    if not IsValid( root ) then return end
    if root:GetWide() ~= ScrW() or root:GetTall() ~= ScrH() then ConSuite.CloseSettings() return end
    -- The pause menu and the console go first.
    if gui.IsGameUIVisible() or not system.HasFocus() then
        ignored, keysDown, dragging = state.buttons, {}, nil
        return
    end

    ignored = bit.band( ignored, state.buttons )
    local buttons = bit.band( state.buttons, bit.bnot( ignored ) )
    local pressed = bit.band( buttons, bit.bnot( previous ) )
    previous = buttons
    local function hit( id ) return bit.band( pressed, bits[id] ) ~= 0 end
    if pressed ~= 0 then device = "pad" end

    updateMouse()
    if hit( "b" ) then back() return end
    if hit( "lb" ) then setTab( tab - 1 ) elseif hit( "rb" ) then setTab( tab + 1 ) end
    if hit( "a" ) then select() elseif hit( "x" ) then resetFocused() end

    local direction = style.Direction( state, buttons )
    if direction then device = "pad" end
    updateDirection( direction or updateKeys() )
    updateFast( state )
    root:SetCursor( device == "pad" and "blank" or "arrow" )
end

function ConSuite.CloseSettings()
    if IsValid( root ) then root:Remove() end
    root = nil
    ConSuite.RemovePad()
    picker, dragging = nil, nil
end

function ConSuite.OpenSettings()
    if IsValid( root ) then return end
    ConSuite.CloseSpawnMenu()
    for _, menu in ipairs( { g_SpawnMenu or false, g_ContextMenu or false } ) do
        if IsValid( menu ) and menu:IsVisible() then
            menu:SetHangOpen( false )
            menu:Close()
        end
    end

    style.Prepare()
    previous, ignored, fast, keysDown = 0, ConSuite.Update().buttons, 0, {}
    device = ConSuite.UsingPad and "pad" or "mouse"
    mouseX, mouseY = input.GetCursorPos()
    root = vgui.Create( "EditablePanel" )
    root:SetSize( ScrW(), ScrH() )
    root:MakePopup()
    root.Paint, root.OnMousePressed, root.OnMouseWheeled = paint, mousePressed, mouseWheeled
    setTab( tab )
end

concommand.Add( "consuite_settings", ConSuite.OpenSettings )

-- Esc goes back instead of opening the pause menu.
hook.Add( "OnPauseMenuShow", "ConSuite.Settings", function()
    if not IsValid( root ) then return end
    back()
    return false
end )

list.Set( "DesktopWindows", "ConSuite", {
    title = "Controller", icon = "consuite/gamepad.png", width = 1, height = 1, onewindow = true,
    init = function( _, window )
        window:Remove()
        ConSuite.OpenSettings()
    end,
} )
