#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// Sound for the DualSense's USB audio device: 48 kHz, 4 channels. 1 and 2 are the speaker, 3 and 4 drive the actuators.
namespace audio {

constexpr int kRate = 48000;
using Clip = std::shared_ptr<const std::vector<float>>; // mono, 48 kHz

// PCM WAV (8 or 16 bit) to mono 48 kHz. Empty on unsupported data.
std::vector<float> DecodeWav(const uint8_t* data, size_t size);
// The same for OGG, MP3 and other WAV formats too, through the bass.dll that the game ships. At most 10 seconds.
std::vector<float> Decode(const uint8_t* data, size_t size);
float Peak(const std::vector<float>& samples);

// Shots and explosions: low-pass, limiter, tail faded out over `seconds`.
Clip MakePunch(const std::vector<float>& in, float cutoff, float seconds);
// Reloads: the loudness of the clicks drives a low tone.
Clip MakeClicks(const std::vector<float>& in, float tone);

// Unchanged, for the speaker.
Clip MakePlain(std::vector<float> in);

enum class State { Closed, Opening, Running, Failed };

// Opens the pad's device on the mixer thread and returns at once. Failed: no device, or it went away.
void Open();
void Close();
State GetState(std::string* status = nullptr);

// pan: -1 left, 0 both grips at full strength, 1 right. Returns an id for Adjust, 0 when nothing plays.
// speaker: heard from the pad instead of felt, without pan.
uint32_t Play(Clip clip, float gain, float pan = 0, bool speaker = false);
bool Adjust(uint32_t id, float gain, float pan); // false once it has ended

} // namespace audio
