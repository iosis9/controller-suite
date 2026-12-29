#include "audio.h"

#include <windows.h>
#include <audioclient.h>
#include <avrt.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <mutex>
#include <thread>

namespace audio {

float Peak(const std::vector<float>& a) {
    float peak = 0;
    for (float x : a) peak = std::max(peak, std::fabs(x));
    return peak;
}

namespace {

constexpr float kPi = 3.14159265f;
constexpr int kChannels = 4;
constexpr ULONGLONG kSafeTime = 10000; // ms with a full buffer after a late wake

template <class T> struct Com {
    T* p = nullptr;
    Com() = default;
    Com(const Com&) = delete;
    Com& operator=(const Com&) = delete;
    ~Com() { if (p) p->Release(); }
    T* operator->() const { return p; }
    void** out() { return reinterpret_cast<void**>(&p); }
};

// Spelled out so that no GUID library is needed.
const GUID kDeviceEnumerator = {0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}};
const GUID kIDeviceEnumerator = {0xA95664D2, 0x9614, 0x4F35, {0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6}};
const GUID kIAudioClient = {0x1CB9AD4C, 0xDBFA, 0x4C32, {0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2}};
const GUID kIAudioRenderClient = {0xF294ACFC, 0x3146, 0x4483, {0xA7, 0xBF, 0xAD, 0xDC, 0xA7, 0xC2, 0x60, 0xE2}};
const GUID kIEndpointVolume = {0x5CDF2C82, 0x841E, 0x4546, {0x97, 0x22, 0x0C, 0xF7, 0x40, 0x78, 0x22, 0x9A}};
const GUID kFloatFormat = {0x00000003, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71}};
const PROPERTYKEY kFriendlyName = {{0xA45C254E, 0xDF1C, 0x4EFD, {0x80, 0x20, 0x67, 0xD1, 0x46, 0xA8, 0x50, 0xE0}}, 14};

struct Voice {
    uint32_t id;
    Clip clip;
    size_t pos;
    float left, right, toLeft, toRight;
    bool speaker;
};

std::mutex g_mutex;
std::vector<Voice> g_voices;
std::thread g_thread;
std::atomic<bool> g_stop{false};
std::atomic<uint32_t> g_late{0}; // wakes that came too late
std::atomic<State> g_state{State::Closed};
std::string g_status; // under g_mutex
uint32_t g_lastId = 0;

// The far grip keeps a little, so that a sound at the side does not feel cut off.
void Grips(float gain, float pan, float& left, float& right) {
    const float kFar = 0.1f;
    pan = std::clamp(pan, -1.0f, 1.0f);
    left = gain * (1 - std::max(pan, 0.0f) * (1 - kFar));
    right = gain * (1 - std::max(-pan, 0.0f) * (1 - kFar));
}

void Normalize(std::vector<float>& a) {
    float peak = Peak(a);
    if (peak > 1e-4f) for (float& x : a) x /= peak;
}

// Second order Butterworth.
void Biquad(std::vector<float>& a, float cutoff, bool highpass) {
    float w = 2 * kPi * cutoff / kRate, c = std::cos(w), alpha = std::sin(w) / std::sqrt(2.0f), a0 = 1 + alpha;
    float b1 = (highpass ? -(1 + c) : 1 - c) / a0, b0 = std::fabs(b1) / 2;
    float a1 = -2 * c / a0, a2 = (1 - alpha) / a0;
    float x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    for (float& x : a) {
        float y = b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x; y2 = y1; y1 = y;
        x = y;
    }
}

// Linear interpolation to 48 kHz.
std::vector<float> Resample(const std::vector<float>& mono, uint32_t rate) {
    if (mono.size() < 2) return {};
    std::vector<float> out(size_t(double(mono.size() - 1) * kRate / rate));
    for (size_t i = 0; i < out.size(); i++) {
        double at = double(i) * rate / kRate;
        size_t k = std::min(size_t(at), mono.size() - 2);
        out[i] = mono[k] + (mono[k + 1] - mono[k]) * float(at - k);
    }
    return out;
}

// The part of the BASS API that decoding needs.
struct Bass {
    struct Info { DWORD freq, chans, flags, ctype, origres, plugin, sample; const char* filename; };
    BOOL(WINAPI* Init)(int device, DWORD freq, DWORD flags, HWND window, const void* guid);
    int(WINAPI* ErrorGetCode)();
    DWORD(WINAPI* StreamCreateFile)(BOOL memory, const void* file, uint64_t offset, uint64_t length, DWORD flags);
    BOOL(WINAPI* ChannelGetInfo)(DWORD handle, Info* info);
    DWORD(WINAPI* ChannelGetData)(DWORD handle, void* buffer, DWORD length);
    BOOL(WINAPI* StreamFree)(DWORD handle);
    bool ok = false;

    Bass() {
        HMODULE dll = LoadLibraryA("bass.dll");
        if (!dll) return;
        auto get = [&](auto& f, const char* name) { return (f = reinterpret_cast<std::decay_t<decltype(f)>>(GetProcAddress(dll, name))) != nullptr; };
        ok = get(Init, "BASS_Init") && get(ErrorGetCode, "BASS_ErrorGetCode") && get(StreamCreateFile, "BASS_StreamCreateFile") &&
             get(ChannelGetInfo, "BASS_ChannelGetInfo") && get(ChannelGetData, "BASS_ChannelGetData") && get(StreamFree, "BASS_StreamFree");
    }
    DWORD Open(const uint8_t* data, size_t size) const { return StreamCreateFile(TRUE, data, 0, size, 0x100 | 0x200000); } // float, decode only
};

bool FindPad(IMMDeviceEnumerator* devices, Com<IMMDevice>& found) {
    Com<IMMDeviceCollection> list;
    UINT count = 0;
    if (FAILED(devices->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &list.p)) || FAILED(list->GetCount(&count))) return false;
    for (UINT i = 0; i < count; i++) {
        Com<IMMDevice> device;
        Com<IPropertyStore> store;
        if (FAILED(list->Item(i, &device.p)) || FAILED(device->OpenPropertyStore(STGM_READ, &store.p))) continue;
        PROPVARIANT name;
        PropVariantInit(&name);
        bool match = SUCCEEDED(store->GetValue(kFriendlyName, &name)) && name.vt == VT_LPWSTR && wcsstr(name.pwszVal, L"DualSense");
        PropVariantClear(&name);
        if (match) {
            std::swap(found.p, device.p);
            return true;
        }
    }
    return false;
}

void Mix(float* out, UINT32 frames) {
    const float kGlide = 1 - std::exp(-1 / (0.01f * kRate)); // adjusted levels move over about 10 ms
    std::fill(out, out + size_t(frames) * kChannels, 0.0f);
    std::lock_guard<std::mutex> lock(g_mutex);
    for (UINT32 i = 0; i < frames; i++) {
        float left = 0, right = 0, speaker = 0;
        for (Voice& v : g_voices) {
            if (v.pos >= v.clip->size()) continue;
            float x = (*v.clip)[v.pos++];
            v.left += (v.toLeft - v.left) * kGlide;
            v.right += (v.toRight - v.right) * kGlide;
            if (v.speaker) {
                speaker += x * v.left;
                continue;
            }
            left += x * v.left;
            right += x * v.right;
        }
        out[i * kChannels] = out[i * kChannels + 1] = std::clamp(speaker, -1.0f, 1.0f);
        out[i * kChannels + 2] = std::clamp(left, -1.0f, 1.0f);
        out[i * kChannels + 3] = std::clamp(right, -1.0f, 1.0f);
    }
    g_voices.erase(std::remove_if(g_voices.begin(), g_voices.end(), [](const Voice& v) { return v.pos >= v.clip->size(); }), g_voices.end());
}

void Report(State state, std::string status) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_status = std::move(status);
    g_state = state;
}

void Run() {
    HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    HANDLE event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    {
        Com<IMMDeviceEnumerator> devices;
        Com<IMMDevice> device;
        Com<IAudioClient> client;
        Com<IAudioRenderClient> render;
        Com<IAudioEndpointVolume> volume;
        WAVEFORMATEX* format = nullptr;
        UINT32 size = 0, period = 0;
        HRESULT hr = S_OK;
        auto open = [&]() -> std::string {
            if (FAILED(hr = CoCreateInstance(kDeviceEnumerator, nullptr, CLSCTX_ALL, kIDeviceEnumerator, devices.out()))) return "no audio service";
            if (!FindPad(devices.p, device)) return "no DualSense audio device";
            if (FAILED(hr = device->Activate(kIAudioClient, CLSCTX_ALL, nullptr, client.out()))) return "cannot open the device";
            if (FAILED(hr = client->GetMixFormat(&format))) return "no mix format";
            auto* ext = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(format);
            bool isFloat = format->wFormatTag == WAVE_FORMAT_IEEE_FLOAT || (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE && IsEqualGUID(ext->SubFormat, kFloatFormat));
            if (format->nChannels != kChannels || format->nSamplesPerSec != kRate || !isFloat || format->wBitsPerSample != 32)
                return "the device is not 4 channel 48 kHz";
            if (FAILED(hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_EVENTCALLBACK, 0, 0, format, nullptr))) return "cannot start a stream";
            if (FAILED(hr = client->SetEventHandle(event)) || FAILED(hr = client->GetBufferSize(&size)) ||
                FAILED(hr = client->GetService(kIAudioRenderClient, render.out())) || FAILED(hr = client->Start())) return "cannot start the stream";
            return "";
        };
        std::string error = open();
        bool running = error.empty();
        if (running) {
            REFERENCE_TIME cycle = 0;
            client->GetDevicePeriod(&cycle, nullptr);
            period = UINT32(cycle * kRate / 10000000);
            if (!period || period > size) period = size;
            float level = 1;
            BOOL mute = FALSE;
            if (SUCCEEDED(device->Activate(kIEndpointVolume, CLSCTX_ALL, nullptr, volume.out()))) {
                volume->GetMasterVolumeLevelScalar(&level);
                volume->GetMute(&mute);
            }
            char text[160];
            snprintf(text, sizeof text, "open, %.0f of %.0f ms queued, Windows volume %.0f%%%s", period * 1000.0 / kRate, size * 1000.0 / kRate, level * 100, mute ? ", muted" : "");
            Report(State::Running, text);
        } else {
            char code[32] = "";
            if (FAILED(hr)) snprintf(code, sizeof code, " (0x%08lx)", (unsigned long)hr);
            Report(State::Failed, error + code);
        }
        auto lost = [] { Report(State::Failed, "the device went away"); };
        // Only the next period is queued, so that new clips start soon. A wake that comes too late for
        // that leaves a gap; the whole buffer is then used for a while.
        DWORD task = 0;
        HANDLE priority = running ? AvSetMmThreadCharacteristicsW(L"Pro Audio", &task) : nullptr;
        LARGE_INTEGER frequency, wake, lastWake = {};
        QueryPerformanceFrequency(&frequency);
        ULONGLONG safeUntil = 0;
        while (running && !g_stop) {
            if (WaitForSingleObject(event, 200) != WAIT_OBJECT_0) {
                UINT32 probe;
                if (FAILED(client->GetCurrentPadding(&probe))) { lost(); break; }
                continue;
            }
            UINT32 padding = 0;
            BYTE* data = nullptr;
            if (FAILED(client->GetCurrentPadding(&padding))) { lost(); break; }
            QueryPerformanceCounter(&wake);
            bool late = lastWake.QuadPart && double(wake.QuadPart - lastWake.QuadPart) / frequency.QuadPart > 1.8 * period / kRate;
            lastWake = wake;
            if (late) {
                g_late++;
                safeUntil = GetTickCount64() + kSafeTime;
            }
            UINT32 target = GetTickCount64() < safeUntil ? size : period;
            if (padding >= target) continue;
            UINT32 frames = target - padding;
            if (FAILED(render->GetBuffer(frames, &data))) { lost(); break; }
            Mix(reinterpret_cast<float*>(data), frames);
            render->ReleaseBuffer(frames, 0);
        }
        if (running) client->Stop();
        if (priority) AvRevertMmThreadCharacteristics(priority);
        if (format) CoTaskMemFree(format);
    }
    CloseHandle(event);
    if (SUCCEEDED(com)) CoUninitialize();
}

} // namespace

std::vector<float> DecodeWav(const uint8_t* d, size_t size) {
    auto u16 = [&](size_t i) { return uint32_t(d[i] | d[i + 1] << 8); };
    auto u32 = [&](size_t i) { return u16(i) | u16(i + 2) << 16; };
    if (size < 12 || memcmp(d, "RIFF", 4) || memcmp(d + 8, "WAVE", 4)) return {};
    uint32_t channels = 0, rate = 0, bits = 0;
    size_t start = 0, length = 0;
    for (size_t i = 12; i + 8 <= size;) {
        size_t chunk = std::min<size_t>(u32(i + 4), size - i - 8);
        if (!memcmp(d + i, "fmt ", 4) && chunk >= 16) {
            if (u16(i + 8) != 1) return {};
            channels = u16(i + 10); rate = u32(i + 12); bits = u16(i + 22);
        } else if (!memcmp(d + i, "data", 4)) {
            start = i + 8; length = chunk;
        }
        i += 8 + chunk + (chunk & 1);
    }
    if (!channels || rate < 4000 || rate > 192000 || (bits != 8 && bits != 16) || !start) return {};
    size_t frame = channels * bits / 8, count = length / frame;
    if (count < 2) return {};
    std::vector<float> mono(count);
    for (size_t i = 0; i < count; i++) {
        float sum = 0;
        for (uint32_t c = 0; c < channels; c++) {
            size_t at = start + i * frame + c * bits / 8;
            sum += bits == 8 ? (d[at] - 128) / 128.0f : int16_t(u16(at)) / 32768.0f;
        }
        mono[i] = sum / channels;
    }
    return Resample(mono, rate);
}

std::vector<float> Decode(const uint8_t* d, size_t size) {
    const size_t kMax = 10 * kRate;
    std::vector<float> out = DecodeWav(d, size);
    if (out.empty()) {
        static const Bass bass;
        if (!bass.ok) return {};
        DWORD stream = bass.Open(d, size);
        // Decoding needs any device. The game has opened one by now; if not, the silent device 0 does.
        if (!stream && bass.ErrorGetCode() == 8) {
            bass.Init(0, kRate, 0, nullptr, nullptr);
            stream = bass.Open(d, size);
        }
        if (!stream) return {};
        Bass::Info info = {};
        std::vector<float> mono;
        if (bass.ChannelGetInfo(stream, &info) && info.chans >= 1 && info.chans <= 8 && info.freq >= 4000 && info.freq <= 192000) {
            std::vector<float> block(size_t(info.chans) * 4096);
            while (mono.size() < size_t(info.freq) * 10) {
                DWORD bytes = bass.ChannelGetData(stream, block.data(), DWORD(block.size() * sizeof(float)) | 0x40000000);
                if (bytes == DWORD(-1) || !bytes) break;
                for (size_t i = 0, n = bytes / sizeof(float); i + info.chans <= n; i += info.chans) {
                    float sum = 0;
                    for (DWORD c = 0; c < info.chans; c++) sum += block[i + c];
                    mono.push_back(sum / info.chans);
                }
            }
        }
        bass.StreamFree(stream);
        if (!mono.empty()) out = Resample(mono, info.freq);
    }
    if (out.size() > kMax) out.resize(kMax);
    return out;
}

Clip MakePunch(const std::vector<float>& in, float cutoff, float seconds) {
    std::vector<float> a = in;
    Biquad(a, cutoff, false);
    Biquad(a, 25, true); // offsets move nothing and only use up range
    Normalize(a);
    a.resize(std::min(a.size(), size_t(seconds * kRate)));
    size_t hold = a.size() * 2 / 5;
    for (size_t i = 0; i < a.size(); i++) {
        float fade = i < hold ? 1 : 0.5f + 0.5f * std::cos(kPi * float(i - hold) / float(a.size() - hold));
        a[i] = std::tanh(a[i] * 2) * fade;
    }
    Normalize(a);
    // Drop the quiet start, up to 1 ms before the level reaches a tenth.
    const size_t kRamp = kRate / 1000;
    size_t start = std::find_if(a.begin(), a.end(), [](float x) { return std::fabs(x) >= 0.1f; }) - a.begin();
    if (start < a.size() && start > kRamp) {
        a.erase(a.begin(), a.begin() + (start - kRamp));
        for (size_t i = 0; i < kRamp; i++) a[i] *= float(i) / kRamp;
    }
    return std::make_shared<const std::vector<float>>(std::move(a));
}

Clip MakeClicks(const std::vector<float>& in, float tone) {
    std::vector<float> a = in;
    const float attack = 1 - std::exp(-1 / (0.002f * kRate)), release = 1 - std::exp(-1 / (0.025f * kRate));
    float level = 0;
    for (float& x : a) {
        float v = std::fabs(x);
        level += (v - level) * (v > level ? attack : release);
        x = level;
    }
    Normalize(a);
    for (size_t i = 0; i < a.size(); i++) a[i] = a[i] * a[i] * std::sin(2 * kPi * tone * i / kRate); // squared: quiet parts drop out
    Normalize(a);
    return std::make_shared<const std::vector<float>>(std::move(a));
}

Clip MakePlain(std::vector<float> in) { return std::make_shared<const std::vector<float>>(std::move(in)); }

void Open() {
    Close();
    g_stop = false;
    g_state = State::Opening;
    g_thread = std::thread(Run);
}

void Close() {
    g_stop = true;
    if (g_thread.joinable()) g_thread.join();
    Report(State::Closed, "");
    std::lock_guard<std::mutex> lock(g_mutex);
    g_voices.clear();
}

State GetState(std::string* status) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (status) *status = g_status;
    if (status && g_state == State::Running && g_late) *status += ", " + std::to_string(g_late) + " late";
    return g_state;
}

uint32_t Play(Clip clip, float gain, float pan, bool speaker) {
    if (!clip || clip->empty() || g_state != State::Running) return 0;
    float left, right;
    Grips(gain, speaker ? 0 : pan, left, right);
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_voices.size() >= 16) g_voices.erase(g_voices.begin());
    if (!++g_lastId) ++g_lastId;
    g_voices.push_back({g_lastId, std::move(clip), 0, left, right, left, right, speaker});
    return g_lastId;
}

bool Adjust(uint32_t id, float gain, float pan) {
    std::lock_guard<std::mutex> lock(g_mutex);
    for (Voice& v : g_voices) {
        if (v.id != id) continue;
        Grips(gain, v.speaker ? 0 : pan, v.toLeft, v.toRight);
        return true;
    }
    return false;
}

} // namespace audio
