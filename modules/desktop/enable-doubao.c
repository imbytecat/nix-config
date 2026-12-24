#include <Carbon/Carbon.h>
#include <stdio.h>
#include <unistd.h>

// 通过系统接口增量启用，避免覆盖 HIToolbox 里已有的键盘和当前选择。
static bool enable(CFStringRef id) {
    const void *key = kTISPropertyInputSourceID;
    const void *value = id;
    CFDictionaryRef filter = CFDictionaryCreate(NULL, &key, &value, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFArrayRef sources = TISCreateInputSourceList(filter, true);
    CFRelease(filter);
    if (!sources) return false;

    bool enabled = false;
    if (CFArrayGetCount(sources)) {
        TISInputSourceRef source = (TISInputSourceRef)CFArrayGetValueAtIndex(sources, 0);
        enabled = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled) == kCFBooleanTrue
            || TISEnableInputSource(source) == noErr;
    }
    CFRelease(sources);
    return enabled;
}

int main(void) {
    if (!enable(CFSTR("com.apple.keylayout.ABC"))) {
        fprintf(stderr, "无法启用 ABC 键盘。\n");
    }

    CFStringRef mode = CFSTR("com.bytedance.inputmethod.doubaoime.pinyin");
    if (enable(mode)) return 0;

    CFURLRef app = CFURLCreateWithFileSystemPath(NULL,
        CFSTR("/Library/Input Methods/DoubaoIme.app"), kCFURLPOSIXPathStyle, true);
    OSStatus status = TISRegisterInputSource(app);
    CFRelease(app);

    // 新登记的输入源可能延迟出现。先启用父输入法，再启用拼音模式。
    for (int i = 0; i < 5; i++) {
        if (i) sleep(1);
        enable(CFSTR("com.bytedance.inputmethod.doubaoime"));
        if (enable(mode)) return 0;
    }
    fprintf(stderr, "未能启用豆包拼音，登记返回值为 %d。\n", (int)status);
    return 1;
}
