#include "consuite.h"

#include <cstring>

// Offsets into the 47-byte effects block (SDL's DS5EffectsState_t).
constexpr int EFFECTS_SIZE = 47;
constexpr int OFFSET_RIGHT_TRIGGER = 10;
constexpr int OFFSET_LEFT_TRIGGER = 21;
constexpr uint8_t ENABLE_RIGHT_TRIGGER = 0x04;
constexpr uint8_t ENABLE_LEFT_TRIGGER = 0x08;

// Same value in every zone from `position` to the end of travel.
static void PackZones( uint8_t* out, int position, int value )
{
    uint32_t values = 0;
    uint16_t active = 0;
    for ( int i = position; i < 10; ++i ) {
        values |= uint32_t( value ) << ( 3 * i );
        active |= uint16_t( 1 << i );
    }
    std::memcpy( out + 1, &active, 2 );
    std::memcpy( out + 3, &values, 4 );
}

static bool Encode( uint8_t* out, int mode, int a, int b, int c )
{
    std::memset( out, 0, 11 );
    switch ( mode ) {
    case TRIGGER_OFF:
        out[0] = 0x05;
        return true;
    case TRIGGER_FEEDBACK:
        if ( a < 0 || a > 9 || b < 1 || b > 8 ) return false;
        out[0] = 0x21;
        PackZones( out, a, b - 1 );
        return true;
    case TRIGGER_WEAPON: {
        if ( a < 2 || a > 7 || b <= a || b > 8 || c < 1 || c > 8 ) return false;
        const uint16_t zones = uint16_t( ( 1 << a ) | ( 1 << b ) );
        out[0] = 0x25;
        std::memcpy( out + 1, &zones, 2 );
        out[3] = uint8_t( c - 1 );
        return true;
    }
    case TRIGGER_VIBRATION:
        if ( a < 0 || a > 9 || b < 1 || b > 8 || c < 1 || c > 255 ) return false;
        out[0] = 0x26;
        PackZones( out, a, b - 1 );
        out[9] = uint8_t( c );
        return true;
    }
    return false;
}

bool DualSenseSetTrigger( SDL_Gamepad* pad, bool right, int mode, int a, int b, int c )
{
    if ( SDL_GetGamepadType( pad ) != SDL_GAMEPAD_TYPE_PS5 ) return false;

    uint8_t effects[EFFECTS_SIZE] = {};
    effects[0] = right ? ENABLE_RIGHT_TRIGGER : ENABLE_LEFT_TRIGGER;
    if ( !Encode( effects + ( right ? OFFSET_RIGHT_TRIGGER : OFFSET_LEFT_TRIGGER ), mode, a, b, c ) ) return false;
    return SDL_SendGamepadEffect( pad, effects, sizeof( effects ) );
}

// The pad plays channels 1 and 2 on its headphone jack until told otherwise. Volume 0 goes back to that. Offsets and values as in Linux's hid-playstation.
bool DualSenseSetSpeaker( SDL_Gamepad* pad, float volume )
{
    if ( SDL_GetGamepadType( pad ) != SDL_GAMEPAD_TYPE_PS5 ) return false;

    uint8_t effects[EFFECTS_SIZE] = {};
    effects[0] = 0x20 | 0x80;                                        // speaker volume and output path are set
    effects[1] = 0x80;                                               // preamp is set
    effects[5] = volume > 0 ? uint8_t( 0x3D + volume * 0x27 ) : 0;   // silent below 0x3D, 0x64 is the most
    effects[7] = volume > 0 ? 3 << 4 : 0;                            // speaker or headphones
    effects[37] = 2;                                                 // preamp gain
    return SDL_SendGamepadEffect( pad, effects, sizeof( effects ) );
}
