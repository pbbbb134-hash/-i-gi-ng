#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#include "AudioHook.h"
#include "VoiceDSP.h"
#include "fishhook.h"

#include <atomic>
#include <cstring>
#include <dlfcn.h>
#include <pthread.h>

// Lưu format của tối đa 8 AudioUnit để tránh gọi AudioUnitGetProperty trên mỗi callback
struct UnitFormatEntry {
    AudioUnit unit;
    AudioStreamBasicDescription asbd;
    bool valid;
};

static constexpr int kMaxUnits = 8;
static UnitFormatEntry gUnitFormats[kMaxUnits];
static pthread_mutex_t gFormatLock = PTHREAD_MUTEX_INITIALIZER;

static OSStatus (*orig_AudioUnitRender)(
    AudioUnit inUnit,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inOutputBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData
) = NULL;

static OSStatus (*orig_AudioUnitSetProperty)(
    AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    const void *inData,
    UInt32 inDataSize
) = NULL;

static void cacheFormatForUnit(AudioUnit unit, const AudioStreamBasicDescription *asbd) {
    if (!unit || !asbd) return;
    pthread_mutex_lock(&gFormatLock);
    int emptySlot = -1;
    for (int i = 0; i < kMaxUnits; i++) {
        if (gUnitFormats[i].valid && gUnitFormats[i].unit == unit) {
            gUnitFormats[i].asbd = *asbd;
            pthread_mutex_unlock(&gFormatLock);
            return;
        }
        if (!gUnitFormats[i].valid && emptySlot < 0) {
            emptySlot = i;
        }
    }
    int slot = (emptySlot >= 0) ? emptySlot : 0;
    gUnitFormats[slot].unit = unit;
    gUnitFormats[slot].asbd = *asbd;
    gUnitFormats[slot].valid = true;
    pthread_mutex_unlock(&gFormatLock);
}

static bool getCachedFormatForUnit(AudioUnit unit, AudioStreamBasicDescription *outAsbd) {
    if (!unit || !outAsbd) return false;
    if (pthread_mutex_trylock(&gFormatLock) == 0) {
        for (int i = 0; i < kMaxUnits; i++) {
            if (gUnitFormats[i].valid && gUnitFormats[i].unit == unit) {
                *outAsbd = gUnitFormats[i].asbd;
                pthread_mutex_unlock(&gFormatLock);
                return true;
            }
        }
        pthread_mutex_unlock(&gFormatLock);
    }
    // Fallback: truy vấn trực tiếp từ AudioUnit nếu chưa được cache
    UInt32 size = sizeof(AudioStreamBasicDescription);
    OSStatus st = AudioUnitGetProperty(
        unit,
        kAudioUnitProperty_StreamFormat,
        kAudioUnitScope_Output,
        1, // bus 1 = microphone input
        outAsbd,
        &size
    );
    if (st == noErr && outAsbd->mSampleRate > 0) {
        cacheFormatForUnit(unit, outAsbd);
        return true;
    }
    return false;
}

static OSStatus hooked_AudioUnitSetProperty(
    AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    const void *inData,
    UInt32 inDataSize
) {
    OSStatus status = orig_AudioUnitSetProperty(inUnit, inID, inScope, inElement, inData, inDataSize);
    if (status == noErr &&
        inID == kAudioUnitProperty_StreamFormat &&
        inScope == kAudioUnitScope_Output &&
        inElement == 1 &&
        inData != NULL &&
        inDataSize >= sizeof(AudioStreamBasicDescription)) {
        const AudioStreamBasicDescription *asbd = (const AudioStreamBasicDescription *)inData;
        if (asbd->mFormatID == kAudioFormatLinearPCM && asbd->mSampleRate > 0) {
            cacheFormatForUnit(inUnit, asbd);
            VoiceDSP_ResetState();
        }
    }
    return status;
}

static OSStatus hooked_AudioUnitRender(
    AudioUnit inUnit,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inOutputBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData
) {
    OSStatus status = orig_AudioUnitRender(
        inUnit,
        ioActionFlags,
        inTimeStamp,
        inOutputBusNumber,
        inNumberFrames,
        ioData
    );

    // Chỉ xử lý bus 1 (Micro đầu vào của RemoteIO / VoiceProcessingIO)
    // Không đụng vào bus 0 (loa phát ra) để âm thanh game & đồng đội luôn nguyên vẹn
    if (status == noErr && inOutputBusNumber == 1 && ioData != NULL && inNumberFrames > 0) {
        AudioStreamBasicDescription asbd;
        memset(&asbd, 0, sizeof(asbd));
        bool hasFormat = getCachedFormatForUnit(inUnit, &asbd);

        double sampleRate = (hasFormat && asbd.mSampleRate >= 8000.0) ? asbd.mSampleRate : 48000.0;
        bool isFloat = hasFormat && ((asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0);
        bool isSignedInt = !hasFormat || ((asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0);
        bool isNonInterleaved = hasFormat && ((asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0);
        UInt32 bitsPerChannel = hasFormat ? asbd.mBitsPerChannel : 16;

        for (UInt32 b = 0; b < ioData->mNumberBuffers; b++) {
            AudioBuffer &buf = ioData->mBuffers[b];
            if (!buf.mData || buf.mDataByteSize == 0) continue;

            UInt32 channels = buf.mNumberChannels > 0 ? buf.mNumberChannels : 1;
            bool interleaved = (!isNonInterleaved && channels > 1);

            if (isFloat && bitsPerChannel == 32) {
                UInt32 frames = buf.mDataByteSize / (sizeof(float) * channels);
                if (frames > inNumberFrames) frames = inNumberFrames;
                VoiceDSP_ProcessFloat32((float *)buf.mData, frames, channels, interleaved, sampleRate, b);
            } else if (isSignedInt && bitsPerChannel == 16) {
                UInt32 frames = buf.mDataByteSize / (sizeof(int16_t) * channels);
                if (frames > inNumberFrames) frames = inNumberFrames;
                VoiceDSP_ProcessInt16((int16_t *)buf.mData, frames, channels, interleaved, sampleRate, b);
            }
        }
    }

    return status;
}

void AudioHook_Install(void) {
    static std::atomic<bool> installed(false);
    if (installed.exchange(true)) return;

    memset(gUnitFormats, 0, sizeof(gUnitFormats));

    // Lấy sẵn địa chỉ hàm gốc từ AudioToolbox để tránh NULL/PAC issue trên iOS mới
    orig_AudioUnitRender = (OSStatus (*)(AudioUnit, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *))dlsym(RTLD_DEFAULT, "AudioUnitRender");
    orig_AudioUnitSetProperty = (OSStatus (*)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32))dlsym(RTLD_DEFAULT, "AudioUnitSetProperty");

    if (!orig_AudioUnitRender || !orig_AudioUnitSetProperty) return;

    struct rebinding rebindings[2] = {
        { "AudioUnitRender", (void *)hooked_AudioUnitRender, NULL },
        { "AudioUnitSetProperty", (void *)hooked_AudioUnitSetProperty, NULL }
    };
    rebind_symbols(rebindings, 2);
}
