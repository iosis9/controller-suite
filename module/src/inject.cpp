#include "consuite.h"

#include <cstring>

// IInputSystem is called by vtable slot: this module is built with MinGW and the interface is MSVC.
// Slots checked against bin/win64/inputsystem.dll.
constexpr int SLOT_GET_POLL_TICK = 10;
constexpr int SLOT_IS_BUTTON_DOWN = 11;
constexpr int SLOT_POST_USER_EVENT = 18;
constexpr int SLOT_ENABLE_JOYSTICK_INPUT = 20;
constexpr int SLOT_RESET_INPUT_STATE = 25;
constexpr int SLOT_BUTTON_CODE_TO_VIRTUAL_KEY = 33;

constexpr int CODE_MOUSE_LEFT = 107;
constexpr int CODE_MOUSE_5 = 111;
constexpr int CODE_JOYSTICK_FIRST = 114;
constexpr int CODE_JOYSTICK_LAST = 161;
constexpr int CODE_LAST = 171;

struct InputEvent {
    int type; // 0 pressed, 1 released
    int tick;
    int data, data2, data3;
};

using CreateInterfaceFn = void* ( * )( const char*, int* );

static void* InputSystem()
{
    static void* instance = nullptr;
    if ( instance ) return instance;
    HMODULE dll = GetModuleHandleW( L"inputsystem.dll" );
    if ( !dll ) return nullptr;
    auto create = reinterpret_cast<CreateInterfaceFn>( GetProcAddress( dll, "CreateInterface" ) );
    if ( create ) instance = create( "InputSystemVersion001", nullptr );
    return instance;
}

template <typename Fn>
static Fn Method( void* object, int slot )
{
    return reinterpret_cast<Fn>( ( *reinterpret_cast<void***>( object ) )[slot] );
}

static BOOL CALLBACK FindGameWindow( HWND hwnd, LPARAM out )
{
    DWORD pid = 0;
    char name[32] = "";
    GetWindowThreadProcessId( hwnd, &pid );
    GetClassNameA( hwnd, name, sizeof( name ) );
    if ( pid != GetCurrentProcessId() || std::strcmp( name, "Valve001" ) != 0 ) return TRUE;
    *reinterpret_cast<HWND*>( out ) = hwnd;
    return FALSE;
}

static HWND GameWindow()
{
    static HWND window = nullptr;
    if ( !IsWindow( window ) ) {
        window = nullptr;
        EnumWindows( FindGameWindow, reinterpret_cast<LPARAM>( &window ) );
    }
    return window;
}

static bool SendWindowMessage( int code, int vk, bool down )
{
    HWND hwnd = GameWindow();
    if ( !hwnd ) return false;

    if ( code >= CODE_MOUSE_LEFT && code <= CODE_MOUSE_5 ) {
        static const UINT downMessage[] = { WM_LBUTTONDOWN, WM_RBUTTONDOWN, WM_MBUTTONDOWN, WM_XBUTTONDOWN, WM_XBUTTONDOWN };
        static const UINT upMessage[] = { WM_LBUTTONUP, WM_RBUTTONUP, WM_MBUTTONUP, WM_XBUTTONUP, WM_XBUTTONUP };
        static const WPARAM mask[] = { MK_LBUTTON, MK_RBUTTON, MK_MBUTTON, MK_XBUTTON1, MK_XBUTTON2 };
        static WPARAM held = 0;
        const int i = code - CODE_MOUSE_LEFT;
        held = down ? held | mask[i] : held & ~mask[i];
        const WPARAM extra = i >= 3 ? WPARAM( i - 2 ) << 16 : 0;
        POINT pos;
        GetCursorPos( &pos );
        ScreenToClient( hwnd, &pos );
        return PostMessageW( hwnd, down ? downMessage[i] : upMessage[i], held | extra, MAKELPARAM( pos.x, pos.y ) );
    }

    const LPARAM scan = LPARAM( MapVirtualKeyW( UINT( vk ), MAPVK_VK_TO_VSC ) ) << 16;
    return down ? PostMessageW( hwnd, WM_KEYDOWN, WPARAM( vk ), scan | 1 )
                : PostMessageW( hwnd, WM_KEYUP, WPARAM( vk ), scan | 0xC0000001 );
}

static bool SendSystemInput( int code, int vk, bool down )
{
    INPUT input = {};
    if ( code >= CODE_MOUSE_LEFT && code <= CODE_MOUSE_5 ) {
        static const DWORD flags[] = { MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_MIDDLEDOWN,
            MOUSEEVENTF_XDOWN, MOUSEEVENTF_XDOWN };
        const int i = code - CODE_MOUSE_LEFT;
        input.type = INPUT_MOUSE;
        input.mi.dwFlags = down ? flags[i] : flags[i] << 1;
        if ( i >= 3 ) input.mi.mouseData = i == 3 ? XBUTTON1 : XBUTTON2;
    } else {
        input.type = INPUT_KEYBOARD;
        input.ki.wVk = WORD( vk );
        input.ki.wScan = WORD( MapVirtualKeyW( UINT( vk ), MAPVK_VK_TO_VSC ) );
        input.ki.dwFlags = down ? 0 : KEYEVENTF_KEYUP;
    }
    return SendInput( 1, &input, sizeof( input ) ) == 1;
}

// The engine's legacy joystick reading. It ignores `joystick 0` and -nojoy, and takes R2 of a DualSense for Start of an
// Xbox pad. Its XInput reading does not check this switch.
bool EnableEngineJoystick( bool enable )
{
    void* system = InputSystem();
    if ( !system ) return false;
    Method<void ( * )( void*, int, bool )>( system, SLOT_ENABLE_JOYSTICK_INPUT )( system, 0, enable );
    if ( enable ) return true;

    // Buttons held at this moment would never be released.
    static bool reset = false;
    if ( reset ) return true;
    reset = true;
    for ( int code = CODE_JOYSTICK_FIRST; code <= CODE_JOYSTICK_LAST; code++ ) {
        if ( !Method<bool ( * )( void*, int )>( system, SLOT_IS_BUTTON_DOWN )( system, code ) ) continue;
        Method<void ( * )( void* )>( system, SLOT_RESET_INPUT_STATE )( system );
        break;
    }
    return true;
}

bool InjectButton( int code, bool down, int method, const char** error )
{
    if ( code <= 0 || code > CODE_LAST ) {
        *error = "button code out of range";
        return false;
    }
    void* system = InputSystem();
    if ( !system ) {
        *error = "inputsystem interface not found";
        return false;
    }

    if ( method == INJECT_POST_EVENT ) {
        InputEvent event = {};
        event.type = down ? 0 : 1;
        event.tick = Method<int ( * )( void* )>( system, SLOT_GET_POLL_TICK )( system );
        event.data = code;
        event.data2 = code;
        if ( code < CODE_MOUSE_LEFT )
            event.data2 = Method<int ( * )( void*, int )>( system, SLOT_BUTTON_CODE_TO_VIRTUAL_KEY )( system, code );
        Method<void ( * )( void*, const InputEvent* )>( system, SLOT_POST_USER_EVENT )( system, &event );
        return true;
    }

    if ( code > CODE_MOUSE_5 ) {
        *error = "this method supports keyboard and mouse buttons only";
        return false;
    }
    const int vk = Method<int ( * )( void*, int )>( system, SLOT_BUTTON_CODE_TO_VIRTUAL_KEY )( system, code );

    if ( method == INJECT_WINDOW_MESSAGE ) {
        if ( SendWindowMessage( code, vk, down ) ) return true;
        *error = "window message failed";
        return false;
    }
    // Releases always go through, or a key held during a focus change would stay down system-wide.
    if ( down && GetForegroundWindow() != GameWindow() ) {
        *error = "game window is not focused";
        return false;
    }
    if ( SendSystemInput( code, vk, down ) ) return true;
    *error = "SendInput failed";
    return false;
}

// Positions are in game pixels (ScrW x ScrH), which differ from window pixels when the game runs below native resolution.
bool GetCursor( int width, int height, double* x, double* y )
{
    HWND hwnd = GameWindow();
    RECT rect;
    POINT pos;
    if ( !hwnd || !GetClientRect( hwnd, &rect ) || rect.right <= 0 || rect.bottom <= 0 ) return false;
    if ( !GetCursorPos( &pos ) || !ScreenToClient( hwnd, &pos ) ) return false;
    *x = double( pos.x ) * width / rect.right;
    *y = double( pos.y ) * height / rect.bottom;
    return true;
}

bool SetCursor( int width, int height, double x, double y )
{
    HWND hwnd = GameWindow();
    RECT rect;
    if ( !hwnd || GetForegroundWindow() != hwnd || !GetClientRect( hwnd, &rect ) || width <= 0 || height <= 0 ) return false;
    POINT pos = { LONG( x * rect.right / width + 0.5 ), LONG( y * rect.bottom / height + 0.5 ) };
    return ClientToScreen( hwnd, &pos ) && SetCursorPos( pos.x, pos.y );
}

bool InjectWheel( int steps )
{
    if ( GetForegroundWindow() != GameWindow() ) return false;
    INPUT input = {};
    input.type = INPUT_MOUSE;
    input.mi.dwFlags = MOUSEEVENTF_WHEEL;
    input.mi.mouseData = DWORD( steps * WHEEL_DELTA );
    return SendInput( 1, &input, sizeof( input ) ) == 1;
}
