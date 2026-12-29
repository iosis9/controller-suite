#include "consuite.h"

#define SDL_MAIN_HANDLED
#include <SDL3/SDL_main.h>

static Slot slots[MAX_SLOTS];

bool PadsInit()
{
    SDL_SetMainReady();
    SDL_SetHint( SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1" );
    SDL_SetHint( SDL_HINT_JOYSTICK_ENHANCED_REPORTS, "1" );
    // SDL's default XInput driver on Windows has no impulse trigger support; RawInput correlates with WGI for it.
    SDL_SetHint( SDL_HINT_JOYSTICK_RAWINPUT, "1" );
    return SDL_Init( SDL_INIT_GAMEPAD );
}

static void Close( Slot& slot )
{
    SDL_CloseGamepad( slot.pad );
    slot = {};
}

void PadsShutdown()
{
    for ( Slot& slot : slots )
        if ( slot.pad ) Close( slot );
    SDL_Quit();
}

static bool IsOpen( SDL_JoystickID id )
{
    for ( const Slot& slot : slots )
        if ( slot.pad && slot.id == id ) return true;
    return false;
}

int PadsPoll()
{
    SDL_UpdateGamepads();
    SDL_FlushEvents( SDL_EVENT_FIRST, SDL_EVENT_LAST );

    for ( Slot& slot : slots )
        if ( slot.pad && !SDL_GamepadConnected( slot.pad ) ) Close( slot );

    int count = 0;
    if ( SDL_JoystickID* ids = SDL_GetGamepads( &count ) ) {
        for ( int i = 0; i < count; ++i ) {
            if ( IsOpen( ids[i] ) ) continue;
            for ( Slot& slot : slots ) {
                if ( slot.pad ) continue;
                slot.pad = SDL_OpenGamepad( ids[i] );
                slot.id = ids[i];
                break;
            }
        }
        SDL_free( ids );
    }

    int open = 0;
    for ( const Slot& slot : slots )
        if ( slot.pad ) ++open;
    return open;
}

Slot* PadAt( int slot )
{
    if ( slot < 1 || slot > MAX_SLOTS || !slots[slot - 1].pad ) return nullptr;
    return &slots[slot - 1];
}
