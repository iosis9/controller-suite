// Lua API. Uses the LuaJIT C API exported by lua_shared.dll, so no GMod headers are needed.
#include "consuite.h"
#include "audio.h"

#include <chrono>
#include <future>
#include <string>
#include <unordered_map>
#include <vector>

struct lua_State;
using lua_CFunction = int ( * )( lua_State* );

constexpr int LUA_GLOBALSINDEX = -10002;
constexpr int LUA_TTABLE = 5;

#define LUA_API_LIST( X )                                    \
    X( void, lua_createtable, lua_State*, int, int )         \
    X( void, lua_setfield, lua_State*, int, const char* )    \
    X( void, lua_pushcclosure, lua_State*, lua_CFunction, int ) \
    X( void, lua_pushnumber, lua_State*, double )            \
    X( void, lua_pushboolean, lua_State*, int )              \
    X( void, lua_pushstring, lua_State*, const char* )       \
    X( void, lua_pushvalue, lua_State*, int )                \
    X( void, lua_rawseti, lua_State*, int, int )             \
    X( int, lua_toboolean, lua_State*, int )                 \
    X( double, luaL_checknumber, lua_State*, int )           \
    X( double, luaL_optnumber, lua_State*, int, double )     \
    X( const char*, luaL_checklstring, lua_State*, int, size_t* ) \
    X( void, luaL_checktype, lua_State*, int, int )

#define DECLARE( ret, name, ... ) static ret ( *name )( __VA_ARGS__ );
LUA_API_LIST( DECLARE )

static bool LoadLuaApi()
{
    HMODULE dll = GetModuleHandleW( L"lua_shared.dll" );
    if ( !dll ) return false;
#define RESOLVE( ret, name, ... )                                                     \
    name = reinterpret_cast<ret ( * )( __VA_ARGS__ )>( GetProcAddress( dll, #name ) ); \
    if ( !name ) return false;
    LUA_API_LIST( RESOLVE )
    return true;
}

static bool ready;

static int CheckInt( lua_State* L, int arg ) { return int( luaL_checknumber( L, arg ) ); }
static Slot* CheckPad( lua_State* L ) { return ready ? PadAt( CheckInt( L, 1 ) ) : nullptr; }

static void SetNumber( lua_State* L, const char* key, double value )
{
    lua_pushnumber( L, value );
    lua_setfield( L, -2, key );
}

static void SetString( lua_State* L, const char* key, const char* value )
{
    lua_pushstring( L, value ? value : "" );
    lua_setfield( L, -2, key );
}

static void SetBool( lua_State* L, const char* key, bool value )
{
    lua_pushboolean( L, value );
    lua_setfield( L, -2, key );
}

static int Result( lua_State* L, bool ok, const char* error )
{
    lua_pushboolean( L, ok );
    if ( ok ) return 1;
    lua_pushstring( L, error );
    return 2;
}

static int Poll( lua_State* L )
{
    lua_pushnumber( L, ready ? PadsPoll() : 0 );
    return 1;
}

static int GetPads( lua_State* L )
{
    lua_createtable( L, 0, 0 );
    int n = 0;
    for ( int i = 1; ready && i <= MAX_SLOTS; ++i ) {
        Slot* slot = PadAt( i );
        if ( !slot ) continue;
        const SDL_JoystickConnectionState state = SDL_GetGamepadConnectionState( slot->pad );
        lua_createtable( L, 0, 7 );
        SetNumber( L, "slot", i );
        SetString( L, "name", SDL_GetGamepadName( slot->pad ) );
        SetString( L, "type", SDL_GetGamepadStringForType( SDL_GetGamepadType( slot->pad ) ) );
        SetString( L, "transport", state == SDL_JOYSTICK_CONNECTION_WIRELESS ? "wireless"
                : state == SDL_JOYSTICK_CONNECTION_WIRED                     ? "wired"
                                                                             : "unknown" );
        SetBool( L, "steam_virtual", SDL_GetGamepadSteamHandle( slot->pad ) != 0 );
        SetNumber( L, "touchpads", SDL_GetNumGamepadTouchpads( slot->pad ) );
        SetBool( L, "trigger_rumble", SDL_GetBooleanProperty( SDL_GetGamepadProperties( slot->pad ),
            SDL_PROP_GAMEPAD_CAP_TRIGGER_RUMBLE_BOOLEAN, false ) );
        lua_rawseti( L, -2, ++n );
    }
    return 1;
}

static double Axis( SDL_Gamepad* pad, SDL_GamepadAxis axis )
{
    const double value = SDL_GetGamepadAxis( pad, axis ) / 32767.0;
    return value < -1 ? -1 : value;
}

static int GetState( lua_State* L )
{
    Slot* slot = CheckPad( L );
    luaL_checktype( L, 2, LUA_TTABLE );
    if ( !slot ) {
        lua_pushboolean( L, 0 );
        return 1;
    }
    lua_pushvalue( L, 2 );
    SetNumber( L, "lx", Axis( slot->pad, SDL_GAMEPAD_AXIS_LEFTX ) );
    SetNumber( L, "ly", Axis( slot->pad, SDL_GAMEPAD_AXIS_LEFTY ) );
    SetNumber( L, "rx", Axis( slot->pad, SDL_GAMEPAD_AXIS_RIGHTX ) );
    SetNumber( L, "ry", Axis( slot->pad, SDL_GAMEPAD_AXIS_RIGHTY ) );
    SetNumber( L, "lt", Axis( slot->pad, SDL_GAMEPAD_AXIS_LEFT_TRIGGER ) );
    SetNumber( L, "rt", Axis( slot->pad, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER ) );
    unsigned buttons = 0;
    for ( int i = 0; i < SDL_GAMEPAD_BUTTON_COUNT; ++i )
        if ( SDL_GetGamepadButton( slot->pad, SDL_GamepadButton( i ) ) ) buttons |= 1u << i;
    SetNumber( L, "buttons", buttons );
    lua_pushboolean( L, 1 );
    return 1;
}

static int GetTouch( lua_State* L )
{
    Slot* slot = CheckPad( L );
    bool down = false;
    float x = 0, y = 0, pressure = 0;
    if ( !slot || !SDL_GetGamepadTouchpadFinger( slot->pad, 0, int( luaL_optnumber( L, 2, 0 ) ), &down, &x, &y, &pressure ) )
        down = false;
    lua_pushboolean( L, down );
    lua_pushnumber( L, x );
    lua_pushnumber( L, y );
    lua_pushnumber( L, pressure );
    return 4;
}

static int Rumble( lua_State* L )
{
    Slot* slot = CheckPad( L );
    if ( !slot ) return Result( L, false, "no pad" );
    const double low = luaL_checknumber( L, 2 ), high = luaL_checknumber( L, 3 );
    const auto motor = []( double v ) { return Uint16( ( v < 0 ? 0 : v > 1 ? 1 : v ) * 65535 ); };
    return Result( L, SDL_RumbleGamepad( slot->pad, motor( low ), motor( high ), Uint32( CheckInt( L, 4 ) ) ), SDL_GetError() );
}

// RumbleTriggers( slot, left, right, duration_ms )
static int RumbleTriggers( lua_State* L )
{
    Slot* slot = CheckPad( L );
    if ( !slot ) return Result( L, false, "no pad" );
    const double left = luaL_checknumber( L, 2 ), right = luaL_checknumber( L, 3 );
    const auto motor = []( double v ) { return Uint16( ( v < 0 ? 0 : v > 1 ? 1 : v ) * 65535 ); };
    double duration = luaL_optnumber( L, 4, 0 );
    if ( duration < 0 ) duration = 0;
    return Result( L, SDL_RumbleGamepadTriggers( slot->pad, motor( left ), motor( right ), Uint32( duration ) ), SDL_GetError() );
}

// SetTrigger( slot, right, mode, a, b, c )
static int SetTrigger( lua_State* L )
{
    Slot* slot = CheckPad( L );
    if ( !slot ) return Result( L, false, "no pad" );
    return Result( L,
        DualSenseSetTrigger( slot->pad, lua_toboolean( L, 2 ), CheckInt( L, 3 ), int( luaL_optnumber( L, 4, 0 ) ),
            int( luaL_optnumber( L, 5, 0 ) ), int( luaL_optnumber( L, 6, 0 ) ) ),
        "not a DualSense, or invalid parameters" );
}

// SetSpeaker( slot, volume )
static int SetSpeaker( lua_State* L )
{
    Slot* slot = CheckPad( L );
    if ( !slot ) return Result( L, false, "no pad" );
    const double volume = luaL_checknumber( L, 2 );
    return Result( L, DualSenseSetSpeaker( slot->pad, volume > 0 ? float( volume < 1 ? volume : 1 ) : 0 ), "not a DualSense" );
}

static int SetLED( lua_State* L )
{
    Slot* slot = CheckPad( L );
    if ( !slot ) return Result( L, false, "no pad" );
    return Result( L, SDL_SetGamepadLED( slot->pad, Uint8( CheckInt( L, 2 ) ), Uint8( CheckInt( L, 3 ) ), Uint8( CheckInt( L, 4 ) ) ),
        SDL_GetError() );
}

static int StartHaptics( lua_State* L )
{
    Slot* slot = CheckPad( L );
    const char* error = "no pad";
    return Result( L, slot && HapticsStart( slot->pad, &error ), error );
}

static int StopHaptics( lua_State* )
{
    HapticsStop();
    return 0;
}

// PlayTone( freq, left, right, ms )
static int PlayTone( lua_State* L )
{
    return Result( L, HapticsTone( float( luaL_checknumber( L, 1 ) ), float( luaL_checknumber( L, 2 ) ),
        float( luaL_checknumber( L, 3 ) ), CheckInt( L, 4 ) ), "no free voice" );
}

static int HapticStats( lua_State* L )
{
    const HapticsStats stats = HapticsGetStats();
    lua_createtable( L, 0, 4 );
    SetBool( L, "running", stats.running );
    SetNumber( L, "sent", stats.sent );
    SetNumber( L, "failed", stats.failed );
    SetNumber( L, "max_gap_ms", stats.maxGapMs );
    return 1;
}

// Audio haptics through the DualSense's USB audio device. Clips are kept by name.
static std::unordered_map<std::string, audio::Clip> clips;

static int StartAudio( lua_State* )
{
    audio::Open();
    return 0;
}

static int StopAudio( lua_State* )
{
    audio::Close();
    return 0;
}

// AudioState() -> "closed" | "opening" | "running" | "failed", details
static int AudioState( lua_State* L )
{
    static const char* const names[] = { "closed", "opening", "running", "failed" };
    std::string status;
    lua_pushstring( L, names[int( audio::GetState( &status ) )] );
    lua_pushstring( L, status.c_str() );
    return 2;
}

// AddClip( name, WAV data, low-pass Hz, seconds )      shots and explosions
// AddClip( name, WAV data, tone Hz )                   reloads
static int AddClip( lua_State* L )
{
    size_t size = 0;
    const char* name = luaL_checklstring( L, 1, nullptr );
    const char* data = luaL_checklstring( L, 2, &size );
    double frequency = luaL_checknumber( L, 3 ), seconds = luaL_optnumber( L, 4, 0 );
    frequency = frequency > 20 ? ( frequency < 1000 ? frequency : 1000 ) : 20; // also catches NaN
    seconds = seconds > 0 ? ( seconds < 10 ? seconds : 10 ) : 0;
    const std::vector<float> wav = audio::DecodeWav( reinterpret_cast<const uint8_t*>( data ), size );
    if ( wav.empty() ) return Result( L, false, "not an 8 or 16 bit PCM WAV" );
    clips[name] = seconds > 0 ? audio::MakePunch( wav, float( frequency ), float( seconds ) ) : audio::MakeClicks( wav, float( frequency ) );
    return Result( L, true, "" );
}

// Clips made in the background, for sounds that are only known while playing.
struct Loaded { audio::Clip clip; float peak; };
static std::unordered_map<std::string, std::future<Loaded>> loading;
static std::unordered_map<std::string, float> peaks;

// LoadClip( name, sound file data, low-pass or tone Hz, seconds )   like AddClip, returns at once. Also reads OGG and MP3.
static int LoadClip( lua_State* L )
{
    size_t size = 0;
    const std::string name = luaL_checklstring( L, 1, nullptr );
    const char* data = luaL_checklstring( L, 2, &size );
    double frequency = luaL_checknumber( L, 3 ), seconds = luaL_optnumber( L, 4, 0 );
    frequency = frequency > 20 ? ( frequency < 1000 ? frequency : 1000 ) : 20;
    seconds = seconds > 0 ? ( seconds < 10 ? seconds : 10 ) : 0;
    if ( loading.count( name ) ) return 0;
    loading[name] = std::async( std::launch::async, [bytes = std::vector<uint8_t>( data, data + size ), frequency, seconds]() -> Loaded {
        const std::vector<float> samples = audio::Decode( bytes.data(), bytes.size() );
        if ( samples.empty() ) return { nullptr, 0 };
        return { seconds > 0 ? audio::MakePunch( samples, float( frequency ), float( seconds ) ) : audio::MakeClicks( samples, float( frequency ) ), audio::Peak( samples ) };
    } );
    return 0;
}

// LoadSound( name, sound file data )   the whole sound, for PlaySpeaker. Returns at once, see ClipPeak.
static int LoadSound( lua_State* L )
{
    size_t size = 0;
    const std::string name = luaL_checklstring( L, 1, nullptr );
    const char* data = luaL_checklstring( L, 2, &size );
    if ( loading.count( name ) ) return 0;
    loading[name] = std::async( std::launch::async, [bytes = std::vector<uint8_t>( data, data + size )]() -> Loaded {
        std::vector<float> samples = audio::Decode( bytes.data(), bytes.size() );
        if ( samples.empty() ) return { nullptr, 0 };
        const float peak = audio::Peak( samples );
        return { audio::MakePlain( std::move( samples ) ), peak };
    } );
    return 0;
}

// ClipPeak( name ) -> nil while loading, 0 when it failed, else the loudest sample of the original sound
static int ClipPeak( lua_State* L )
{
    const std::string name = luaL_checklstring( L, 1, nullptr );
    const auto job = loading.find( name );
    if ( job != loading.end() ) {
        if ( job->second.wait_for( std::chrono::seconds( 0 ) ) != std::future_status::ready ) return 0;
        Loaded result = job->second.get();
        loading.erase( job );
        peaks[name] = result.clip ? result.peak : 0;
        if ( result.clip ) clips[name] = std::move( result.clip );
    }
    const auto peak = peaks.find( name );
    lua_pushnumber( L, peak == peaks.end() ? 0 : peak->second );
    return 1;
}

static int RemoveClip( lua_State* L )
{
    const std::string name = luaL_checklstring( L, 1, nullptr );
    loading.erase( name );
    peaks.erase( name );
    clips.erase( name );
    return 0;
}

static float Level( double value ) { return value > 0 ? float( value < 1 ? value : 1 ) : 0; }

// PlayClip( name, gain, pan ) -> id, 0 when nothing plays
static int PlayClip( lua_State* L )
{
    const auto clip = clips.find( luaL_checklstring( L, 1, nullptr ) );
    const float gain = Level( luaL_checknumber( L, 2 ) ), pan = float( luaL_optnumber( L, 3, 0 ) );
    lua_pushnumber( L, clip == clips.end() ? 0 : audio::Play( clip->second, gain, pan ) );
    return 1;
}

// PlaySpeaker( name, gain ) -> id, 0 when nothing plays
static int PlaySpeaker( lua_State* L )
{
    const auto clip = clips.find( luaL_checklstring( L, 1, nullptr ) );
    lua_pushnumber( L, clip == clips.end() ? 0 : audio::Play( clip->second, Level( luaL_checknumber( L, 2 ) ), 0, true ) );
    return 1;
}

// AdjustClip( id, gain, pan ) -> false once it has ended
static int AdjustClip( lua_State* L )
{
    lua_pushboolean( L, audio::Adjust( uint32_t( luaL_checknumber( L, 1 ) ), Level( luaL_checknumber( L, 2 ) ), float( luaL_optnumber( L, 3, 0 ) ) ) );
    return 1;
}

// InjectButton( code, down, method )
static int Inject( lua_State* L )
{
    const char* error = "";
    const bool ok = InjectButton( CheckInt( L, 1 ), lua_toboolean( L, 2 ), int( luaL_optnumber( L, 3, 0 ) ), &error );
    return Result( L, ok, error );
}

// GetCursor( ScrW(), ScrH() ) -> x, y
static int GetCursorPosition( lua_State* L )
{
    double x, y;
    if ( !GetCursor( CheckInt( L, 1 ), CheckInt( L, 2 ), &x, &y ) ) return 0;
    lua_pushnumber( L, x );
    lua_pushnumber( L, y );
    return 2;
}

// SetCursor( ScrW(), ScrH(), x, y )
static int SetCursorPosition( lua_State* L )
{
    return Result( L, SetCursor( CheckInt( L, 1 ), CheckInt( L, 2 ), luaL_checknumber( L, 3 ), luaL_checknumber( L, 4 ) ), "cursor not moved" );
}

static int Wheel( lua_State* L )
{
    return Result( L, InjectWheel( CheckInt( L, 1 ) ), "wheel input failed" );
}

static int EngineJoystick( lua_State* L )
{
    return Result( L, EnableEngineJoystick( lua_toboolean( L, 1 ) ), "inputsystem interface not found" );
}

extern "C" __declspec( dllexport ) int gmod13_open( lua_State* L )
{
    if ( !LoadLuaApi() ) return 0;
    ready = PadsInit();

    const struct { const char* name; lua_CFunction fn; } functions[] = {
        { "Poll", Poll }, { "GetPads", GetPads }, { "GetState", GetState }, { "GetTouch", GetTouch },
        { "Rumble", Rumble }, { "RumbleTriggers", RumbleTriggers }, { "SetTrigger", SetTrigger }, { "SetSpeaker", SetSpeaker }, { "SetLED", SetLED },
        { "StartHaptics", StartHaptics }, { "StopHaptics", StopHaptics }, { "PlayTone", PlayTone },
        { "HapticStats", HapticStats }, { "InjectButton", Inject },
        { "StartAudio", StartAudio }, { "StopAudio", StopAudio }, { "AudioState", AudioState },
        { "LoadClip", LoadClip }, { "LoadSound", LoadSound }, { "PlaySpeaker", PlaySpeaker }, { "ClipPeak", ClipPeak }, { "RemoveClip", RemoveClip },
        { "AddClip", AddClip }, { "PlayClip", PlayClip }, { "AdjustClip", AdjustClip },
        { "GetCursor", GetCursorPosition }, { "SetCursor", SetCursorPosition }, { "InjectWheel", Wheel },
        { "EnableEngineJoystick", EngineJoystick },
    };
    lua_createtable( L, 0, 28 );
    for ( const auto& f : functions ) {
        lua_pushcclosure( L, f.fn, 0 );
        lua_setfield( L, -2, f.name );
    }
    SetBool( L, "ready", ready );
    SetString( L, "error", ready ? "" : SDL_GetError() );
    lua_setfield( L, LUA_GLOBALSINDEX, "consuite" );
    return 0;
}

extern "C" __declspec( dllexport ) int gmod13_close( lua_State* )
{
    audio::Close();
    loading.clear(); // waits for the ones still running
    peaks.clear();
    clips.clear();
    HapticsStop();
    if ( ready ) PadsShutdown();
    ready = false;
    return 0;
}
