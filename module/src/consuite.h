#pragma once

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>

#include <SDL3/SDL.h>

#include <cstdint>

constexpr int MAX_SLOTS = 4;

struct Slot {
    SDL_Gamepad* pad;
    SDL_JoystickID id;
};

// pads.cpp
bool PadsInit();
void PadsShutdown();
int PadsPoll();
Slot* PadAt( int slot ); // 1-based, nullptr when empty

// dualsense.cpp
enum TriggerMode { TRIGGER_OFF, TRIGGER_FEEDBACK, TRIGGER_WEAPON, TRIGGER_VIBRATION };

// feedback: a = position, b = strength
// weapon: a = start, b = end, c = strength
// vibration: a = position, b = amplitude, c = frequency
// Turns the pad's own speaker on. volume: 0 to 1.
bool DualSenseSetSpeaker( SDL_Gamepad* pad, float volume );
bool DualSenseSetTrigger( SDL_Gamepad* pad, bool right, int mode, int a, int b, int c );

// haptics.cpp: Bluetooth audio haptics, one pad
bool HapticsStart( SDL_Gamepad* pad, const char** error );
void HapticsStop();
bool HapticsTone( float freq, float left, float right, int ms );

struct HapticsStats {
    bool running;
    unsigned sent, failed;
    double maxGapMs;
};
HapticsStats HapticsGetStats();

// inject.cpp
enum InjectMethod { INJECT_POST_EVENT, INJECT_WINDOW_MESSAGE, INJECT_SEND_INPUT };
bool GetCursor( int width, int height, double* x, double* y );
bool SetCursor( int width, int height, double x, double y );
bool InjectWheel( int steps );
bool EnableEngineJoystick( bool enable );
bool InjectButton( int code, bool down, int method, const char** error );
