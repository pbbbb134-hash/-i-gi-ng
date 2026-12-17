#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include "VoiceDSP.h"
#include "AudioHook.h"
#include "VoiceUI.h"

__attribute__((constructor))
static void VoiceChanger_Entry(void) {
    @autoreleasepool {
        VoiceDSP_LoadSettings();
        VoiceUI_Install();

        // Gắn hook AudioUnit sau khi app đã khởi động xong để tránh xung đột lúc dyld mới nạp
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification * _Nonnull note) {
            AudioHook_Install();
        }];

        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification * _Nonnull note) {
            AudioHook_Install();
        }];
    }
}
