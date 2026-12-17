#pragma once

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    VoicePresetOff = 0,
    VoicePresetGentle = 1,      // Nữ dịu dàng
    VoicePresetSweet = 2,       // Nữ ngọt ngào
    VoicePresetLoli = 3,        // Loli / Bé gái
    VoicePresetMature = 4,      // Chị gái (trầm ấm)
    VoicePresetAnime = 5,       // Anime / Streamer
    VoicePresetCute = 6,        // Nữ dễ thương (Kawaii)
    VoicePresetCustom = 7       // Tùy chỉnh
} VoicePreset;

typedef struct {
    VoicePreset preset;
    const char *name;
    const char *subtitle;
    float pitchSemitones;
    float lowCutHz;
    float brightnessDb;
} VoicePresetInfo;

// Danh sách preset
size_t VoiceDSP_GetPresetCount(void);
const VoicePresetInfo *VoiceDSP_GetPresetInfo(size_t index);

// Cài đặt & trạng thái (thread-safe)
void VoiceDSP_LoadSettings(void);
void VoiceDSP_SaveSettings(void);

void VoiceDSP_SetEnabled(bool enabled);
bool VoiceDSP_IsEnabled(void);

void VoiceDSP_SetPreset(VoicePreset preset);
VoicePreset VoiceDSP_GetPreset(void);

void VoiceDSP_SetPitchSemitones(float semitones);
float VoiceDSP_GetPitchSemitones(void);

void VoiceDSP_SetLowCutHz(float hz);
float VoiceDSP_GetLowCutHz(void);

void VoiceDSP_SetBrightnessDb(float db);
float VoiceDSP_GetBrightnessDb(void);

// Thống kê hoạt động micro cho UI
double VoiceDSP_GetLastSampleRate(void);
uint64_t VoiceDSP_GetProcessedCallbacks(void);
void VoiceDSP_ResetState(void);

// Xử lý âm thanh real-time (gọi trong audio thread)
void VoiceDSP_ProcessFloat32(float *samples, uint32_t frameCount, uint32_t channels, bool interleaved, double sampleRate, uint32_t channelIndex);
void VoiceDSP_ProcessInt16(int16_t *samples, uint32_t frameCount, uint32_t channels, bool interleaved, double sampleRate, uint32_t channelIndex);

#ifdef __cplusplus
}
#endif
