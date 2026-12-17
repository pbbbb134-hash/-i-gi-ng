#import <Foundation/Foundation.h>
#include "VoiceDSP.h"
#include "AudioHook.h"
#include "VoiceUI.h"

__attribute__((constructor))
static void VoiceChanger_Entry(void) {
    @autoreleasepool {
        VoiceDSP_LoadSettings();
        AudioHook_Install();
        VoiceUI_Install();
    }
}
