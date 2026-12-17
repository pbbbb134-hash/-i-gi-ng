#import <Foundation/Foundation.h>
#include "VoiceDSP.h"
#include <atomic>
#include <cmath>
#include <cstring>
#include <algorithm>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static const VoicePresetInfo kPresets[] = {
    { VoicePresetOff,    "Tắt (Giọng gốc)",     "Không chỉnh sửa",          0.0f,  80.0f, 0.0f },
    { VoicePresetGentle, "Nữ dịu dàng",         "Tự nhiên, nhẹ nhàng",      4.5f, 175.0f, 2.5f },
    { VoicePresetSweet,  "Nữ ngọt ngào",        "Trong trẻo, mềm mại",      6.0f, 205.0f, 3.5f },
    { VoicePresetLoli,   "Loli / Bé gái",       "Cao, nhí nhảnh",           8.5f, 255.0f, 4.5f },
    { VoicePresetMature, "Chị gái",             "Trầm ấm, trưởng thành",    3.2f, 145.0f, 1.8f },
    { VoicePresetAnime,  "Anime / Streamer",    "Sáng, sắc nét",            7.2f, 230.0f, 5.0f },
    { VoicePresetCute,   "Nữ dễ thương",        "Dễ thương, thanh thoát",   6.8f, 220.0f, 4.0f },
    { VoicePresetCustom, "Tùy chỉnh",           "Tự kéo thanh trượt",       5.5f, 190.0f, 3.0f },
};

static std::atomic<bool> gEnabled(false);
static std::atomic<int> gPreset(VoicePresetSweet);
static std::atomic<float> gPitchSemitones(6.0f);
static std::atomic<float> gLowCutHz(205.0f);
static std::atomic<float> gBrightnessDb(3.5f);
static std::atomic<double> gLastSampleRate(0.0);
static std::atomic<uint64_t> gProcessedCallbacks(0);

// 2nd-order Biquad Filter (High-Pass & High-Shelf)
struct Biquad {
    float b0 = 1.0f, b1 = 0.0f, b2 = 0.0f;
    float a1 = 0.0f, a2 = 0.0f;
    float z1 = 0.0f, z2 = 0.0f;

    void reset() {
        z1 = 0.0f;
        z2 = 0.0f;
    }

    void setHighPass(double sampleRate, float cutoffHz, float q = 0.7071f) {
        if (sampleRate < 4000.0) sampleRate = 48000.0;
        float clamped = std::max(40.0f, std::min(cutoffHz, (float)(sampleRate * 0.42)));
        double w0 = 2.0 * M_PI * clamped / sampleRate;
        double cosW0 = std::cos(w0);
        double alpha = std::sin(w0) / (2.0 * q);
        double a0 = 1.0 + alpha;
        b0 = (float)(((1.0 + cosW0) * 0.5) / a0);
        b1 = (float)(-(1.0 + cosW0) / a0);
        b2 = (float)(((1.0 + cosW0) * 0.5) / a0);
        a1 = (float)((-2.0 * cosW0) / a0);
        a2 = (float)((1.0 - alpha) / a0);
    }

    void setHighShelf(double sampleRate, float freqHz, float gainDb) {
        if (sampleRate < 4000.0) sampleRate = 48000.0;
        if (std::fabs(gainDb) < 0.05f) {
            b0 = 1.0f; b1 = 0.0f; b2 = 0.0f; a1 = 0.0f; a2 = 0.0f;
            return;
        }
        float clamped = std::max(500.0f, std::min(freqHz, (float)(sampleRate * 0.42)));
        double A = std::pow(10.0, gainDb / 40.0);
        double w0 = 2.0 * M_PI * clamped / sampleRate;
        double cosW0 = std::cos(w0);
        double sinW0 = std::sin(w0);
        double alpha = sinW0 * 0.5 * std::sqrt(2.0);
        double twoSqrtAAlpha = 2.0 * std::sqrt(A) * alpha;

        double a0 = (A + 1.0) - (A - 1.0) * cosW0 + twoSqrtAAlpha;
        b0 = (float)((A * ((A + 1.0) + (A - 1.0) * cosW0 + twoSqrtAAlpha)) / a0);
        b1 = (float)((-2.0 * A * ((A - 1.0) + (A + 1.0) * cosW0)) / a0);
        b2 = (float)((A * ((A + 1.0) + (A - 1.0) * cosW0 - twoSqrtAAlpha)) / a0);
        a1 = (float)((2.0 * ((A - 1.0) - (A + 1.0) * cosW0)) / a0);
        a2 = (float)(((A + 1.0) - (A - 1.0) * cosW0 - twoSqrtAAlpha) / a0);
    }

    inline float process(float x) {
        float y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
};

// Dual-head overlapping Hann-window real-time pitch shifter
struct ChannelDSP {
    static constexpr uint32_t kBufSize = 8192;
    static constexpr uint32_t kBufMask = kBufSize - 1;

    float ring[kBufSize];
    uint32_t writePos = 0;
    double phase = 0.0;
    double sampleRate = 48000.0;
    float cachedLowCut = -1.0f;
    float cachedBright = -99.0f;

    Biquad hpFilter;
    Biquad brightFilter;

    ChannelDSP() {
        reset();
    }

    void reset() {
        std::memset(ring, 0, sizeof(ring));
        writePos = 0;
        phase = 0.0;
        hpFilter.reset();
        brightFilter.reset();
        cachedLowCut = -1.0f;
        cachedBright = -99.0f;
    }

    inline float readLinear(double delaySamples) const {
        double readPos = (double)writePos - delaySamples;
        while (readPos < 0.0) readPos += (double)kBufSize;
        uint32_t idx0 = ((uint32_t)readPos) & kBufMask;
        uint32_t idx1 = (idx0 + 1) & kBufMask;
        float frac = (float)(readPos - std::floor(readPos));
        return ring[idx0] + (ring[idx1] - ring[idx0]) * frac;
    }

    void updateFiltersIfNeeded(double sr, float lowCutHz, float brightDb) {
        if (std::fabs(sr - sampleRate) > 1.0 ||
            std::fabs(lowCutHz - cachedLowCut) > 0.5f ||
            std::fabs(brightDb - cachedBright) > 0.05f) {
            sampleRate = (sr >= 8000.0 && sr <= 96000.0) ? sr : 48000.0;
            cachedLowCut = lowCutHz;
            cachedBright = brightDb;
            hpFilter.setHighPass(sampleRate, lowCutHz, 0.75f);
            brightFilter.setHighShelf(sampleRate, 2600.0f, brightDb);
        }
    }

    inline float processSample(float inSample, float pitchSemitones) {
        // 1. Lọc trầm trước khi đổi cao độ để tránh âm ồm
        float filtered = hpFilter.process(inSample);

        // Ghi vào ring buffer
        ring[writePos] = filtered;
        writePos = (writePos + 1) & kBufMask;

        float outSample = filtered;

        if (std::fabs(pitchSemitones) > 0.05f) {
            // Tỉ lệ pitch: 2^(semitones / 12)
            double ratio = std::pow(2.0, (double)pitchSemitones / 12.0);
            // Cửa sổ ~24ms (đủ mượt cho giọng nói, độ trễ thấp)
            double windowSamples = std::max(128.0, std::min(sampleRate * 0.024, 2048.0));

            // Tốc độ thay đổi delay trên mỗi sample
            double delta = (1.0 - ratio) / windowSamples;
            phase += delta;
            phase -= std::floor(phase); // giữ trong [0, 1)

            double phase2 = phase + 0.5;
            if (phase2 >= 1.0) phase2 -= 1.0;

            // Độ trễ đọc cho 2 đầu đọc lệch pha 180 độ
            double delay1 = phase * windowSamples + 2.0;
            double delay2 = phase2 * windowSamples + 2.0;

            // Cửa sổ Hann giúp crossfade không có tiếng tách (click)
            float w1 = 0.5f * (1.0f - std::cos((float)(2.0 * M_PI * phase)));
            float w2 = 0.5f * (1.0f - std::cos((float)(2.0 * M_PI * phase2)));

            float s1 = readLinear(delay1);
            float s2 = readLinear(delay2);

            outSample = s1 * w1 + s2 * w2;
        }

        // 2. Làm sáng và trong giọng nữ
        outSample = brightFilter.process(outSample);

        // 3. Soft limiter chống vỡ tiếng / rè mic
        if (outSample > 0.92f || outSample < -0.92f) {
            outSample = std::tanh(outSample);
        }
        return outSample;
    }
};

static constexpr uint32_t kMaxChannels = 2;
static ChannelDSP gChannels[kMaxChannels];

static NSString *const kPrefEnabled = @"VC_Female_Enabled";
static NSString *const kPrefPreset  = @"VC_Female_Preset";
static NSString *const kPrefPitch   = @"VC_Female_Pitch";
static NSString *const kPrefLowCut  = @"VC_Female_LowCut";
static NSString *const kPrefBright  = @"VC_Female_Bright";

size_t VoiceDSP_GetPresetCount(void) {
    return sizeof(kPresets) / sizeof(kPresets[0]);
}

const VoicePresetInfo *VoiceDSP_GetPresetInfo(size_t index) {
    if (index >= VoiceDSP_GetPresetCount()) return &kPresets[0];
    return &kPresets[index];
}

void VoiceDSP_LoadSettings(void) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kPrefPreset] != nil) {
        gEnabled.store([ud boolForKey:kPrefEnabled], std::memory_order_relaxed);
        int preset = (int)[ud integerForKey:kPrefPreset];
        if (preset < 0 || preset >= (int)VoiceDSP_GetPresetCount()) {
            preset = VoicePresetSweet;
        }
        gPreset.store(preset, std::memory_order_relaxed);
        gPitchSemitones.store([ud floatForKey:kPrefPitch], std::memory_order_relaxed);
        gLowCutHz.store([ud floatForKey:kPrefLowCut], std::memory_order_relaxed);
        gBrightnessDb.store([ud floatForKey:kPrefBright], std::memory_order_relaxed);
    } else {
        // Mặc định chọn sẵn "Nữ ngọt ngào", đang tắt để người dùng chủ động bật
        VoiceDSP_SetPreset(VoicePresetSweet);
        gEnabled.store(false, std::memory_order_relaxed);
    }
}

void VoiceDSP_SaveSettings(void) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:gEnabled.load(std::memory_order_relaxed) forKey:kPrefEnabled];
    [ud setInteger:gPreset.load(std::memory_order_relaxed) forKey:kPrefPreset];
    [ud setFloat:gPitchSemitones.load(std::memory_order_relaxed) forKey:kPrefPitch];
    [ud setFloat:gLowCutHz.load(std::memory_order_relaxed) forKey:kPrefLowCut];
    [ud setFloat:gBrightnessDb.load(std::memory_order_relaxed) forKey:kPrefBright];
    [ud synchronize];
}

void VoiceDSP_SetEnabled(bool enabled) {
    gEnabled.store(enabled, std::memory_order_relaxed);
    VoiceDSP_SaveSettings();
}

bool VoiceDSP_IsEnabled(void) {
    return gEnabled.load(std::memory_order_relaxed) &&
           gPreset.load(std::memory_order_relaxed) != VoicePresetOff;
}

void VoiceDSP_SetPreset(VoicePreset preset) {
    if ((size_t)preset >= VoiceDSP_GetPresetCount()) return;
    gPreset.store(preset, std::memory_order_relaxed);
    if (preset == VoicePresetOff) {
        gEnabled.store(false, std::memory_order_relaxed);
    } else {
        gEnabled.store(true, std::memory_order_relaxed);
        if (preset != VoicePresetCustom) {
            const VoicePresetInfo &info = kPresets[preset];
            gPitchSemitones.store(info.pitchSemitones, std::memory_order_relaxed);
            gLowCutHz.store(info.lowCutHz, std::memory_order_relaxed);
            gBrightnessDb.store(info.brightnessDb, std::memory_order_relaxed);
        }
    }
    VoiceDSP_SaveSettings();
}

VoicePreset VoiceDSP_GetPreset(void) {
    return (VoicePreset)gPreset.load(std::memory_order_relaxed);
}

void VoiceDSP_SetPitchSemitones(float semitones) {
    float v = std::max(-6.0f, std::min(12.0f, semitones));
    gPitchSemitones.store(v, std::memory_order_relaxed);
    gPreset.store(VoicePresetCustom, std::memory_order_relaxed);
    gEnabled.store(true, std::memory_order_relaxed);
    VoiceDSP_SaveSettings();
}

float VoiceDSP_GetPitchSemitones(void) {
    return gPitchSemitones.load(std::memory_order_relaxed);
}

void VoiceDSP_SetLowCutHz(float hz) {
    float v = std::max(60.0f, std::min(350.0f, hz));
    gLowCutHz.store(v, std::memory_order_relaxed);
    gPreset.store(VoicePresetCustom, std::memory_order_relaxed);
    gEnabled.store(true, std::memory_order_relaxed);
    VoiceDSP_SaveSettings();
}

float VoiceDSP_GetLowCutHz(void) {
    return gLowCutHz.load(std::memory_order_relaxed);
}

void VoiceDSP_SetBrightnessDb(float db) {
    float v = std::max(0.0f, std::min(6.0f, db));
    gBrightnessDb.store(v, std::memory_order_relaxed);
    gPreset.store(VoicePresetCustom, std::memory_order_relaxed);
    gEnabled.store(true, std::memory_order_relaxed);
    VoiceDSP_SaveSettings();
}

float VoiceDSP_GetBrightnessDb(void) {
    return gBrightnessDb.load(std::memory_order_relaxed);
}

double VoiceDSP_GetLastSampleRate(void) {
    return gLastSampleRate.load(std::memory_order_relaxed);
}

uint64_t VoiceDSP_GetProcessedCallbacks(void) {
    return gProcessedCallbacks.load(std::memory_order_relaxed);
}

void VoiceDSP_ResetState(void) {
    for (uint32_t c = 0; c < kMaxChannels; c++) {
        gChannels[c].reset();
    }
}

void VoiceDSP_ProcessFloat32(float *samples, uint32_t frameCount, uint32_t channels, bool interleaved, double sampleRate, uint32_t channelIndex) {
    if (!samples || frameCount == 0) return;
    gLastSampleRate.store(sampleRate, std::memory_order_relaxed);
    gProcessedCallbacks.fetch_add(1, std::memory_order_relaxed);

    if (!VoiceDSP_IsEnabled()) return;

    float pitch = gPitchSemitones.load(std::memory_order_relaxed);
    float lowCut = gLowCutHz.load(std::memory_order_relaxed);
    float bright = gBrightnessDb.load(std::memory_order_relaxed);

    if (!interleaved || channels <= 1) {
        uint32_t ch = (channelIndex < kMaxChannels) ? channelIndex : 0;
        gChannels[ch].updateFiltersIfNeeded(sampleRate, lowCut, bright);
        for (uint32_t i = 0; i < frameCount; i++) {
            samples[i] = gChannels[ch].processSample(samples[i], pitch);
        }
    } else {
        uint32_t activeCh = std::min(channels, kMaxChannels);
        for (uint32_t c = 0; c < activeCh; c++) {
            gChannels[c].updateFiltersIfNeeded(sampleRate, lowCut, bright);
        }
        for (uint32_t i = 0; i < frameCount; i++) {
            for (uint32_t c = 0; c < channels; c++) {
                uint32_t idx = i * channels + c;
                if (c < activeCh) {
                    samples[idx] = gChannels[c].processSample(samples[idx], pitch);
                }
            }
        }
    }
}

void VoiceDSP_ProcessInt16(int16_t *samples, uint32_t frameCount, uint32_t channels, bool interleaved, double sampleRate, uint32_t channelIndex) {
    if (!samples || frameCount == 0) return;
    gLastSampleRate.store(sampleRate, std::memory_order_relaxed);
    gProcessedCallbacks.fetch_add(1, std::memory_order_relaxed);

    if (!VoiceDSP_IsEnabled()) return;

    float pitch = gPitchSemitones.load(std::memory_order_relaxed);
    float lowCut = gLowCutHz.load(std::memory_order_relaxed);
    float bright = gBrightnessDb.load(std::memory_order_relaxed);

    constexpr float kInv32768 = 1.0f / 32768.0f;

    if (!interleaved || channels <= 1) {
        uint32_t ch = (channelIndex < kMaxChannels) ? channelIndex : 0;
        gChannels[ch].updateFiltersIfNeeded(sampleRate, lowCut, bright);
        for (uint32_t i = 0; i < frameCount; i++) {
            float x = (float)samples[i] * kInv32768;
            float y = gChannels[ch].processSample(x, pitch);
            float scaled = y * 32767.0f;
            if (scaled > 32767.0f) scaled = 32767.0f;
            if (scaled < -32768.0f) scaled = -32768.0f;
            samples[i] = (int16_t)scaled;
        }
    } else {
        uint32_t activeCh = std::min(channels, kMaxChannels);
        for (uint32_t c = 0; c < activeCh; c++) {
            gChannels[c].updateFiltersIfNeeded(sampleRate, lowCut, bright);
        }
        for (uint32_t i = 0; i < frameCount; i++) {
            for (uint32_t c = 0; c < channels; c++) {
                uint32_t idx = i * channels + c;
                if (c < activeCh) {
                    float x = (float)samples[idx] * kInv32768;
                    float y = gChannels[c].processSample(x, pitch);
                    float scaled = y * 32767.0f;
                    if (scaled > 32767.0f) scaled = 32767.0f;
                    if (scaled < -32768.0f) scaled = -32768.0f;
                    samples[idx] = (int16_t)scaled;
                }
            }
        }
    }
}
