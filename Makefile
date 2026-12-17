SDK := $(shell xcrun --sdk iphoneos --show-sdk-path)
CC := xcrun --sdk iphoneos clang
CXX := xcrun --sdk iphoneos clang++

TARGET := VoiceChanger.dylib
ARCH := arm64
MIN_IOS := 13.0

COMMON_FLAGS := -arch $(ARCH) -isysroot $(SDK) -miphoneos-version-min=$(MIN_IOS) -O2 -Wall
CFLAGS := $(COMMON_FLAGS) -std=gnu11
OBJCXXFLAGS := $(COMMON_FLAGS) -std=c++17 -fobjc-arc
LDFLAGS := -arch $(ARCH) -isysroot $(SDK) -miphoneos-version-min=$(MIN_IOS) \
           -dynamiclib \
           -install_name @executable_path/Frameworks/$(TARGET) \
           -framework Foundation \
           -framework UIKit \
           -framework CoreGraphics \
           -framework QuartzCore \
           -framework AudioToolbox \
           -lc++

BUILD_DIR := build

OBJS := $(BUILD_DIR)/fishhook.o \
        $(BUILD_DIR)/VoiceDSP.o \
        $(BUILD_DIR)/AudioHook.o \
        $(BUILD_DIR)/VoiceUI.o \
        $(BUILD_DIR)/Entry.o

.PHONY: all clean

all: $(BUILD_DIR)/$(TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/fishhook.o: src/fishhook.c src/fishhook.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/VoiceDSP.o: src/VoiceDSP.mm src/VoiceDSP.h | $(BUILD_DIR)
	$(CXX) $(OBJCXXFLAGS) -c $< -o $@

$(BUILD_DIR)/AudioHook.o: src/AudioHook.mm src/AudioHook.h src/VoiceDSP.h src/fishhook.h | $(BUILD_DIR)
	$(CXX) $(OBJCXXFLAGS) -c $< -o $@

$(BUILD_DIR)/VoiceUI.o: src/VoiceUI.mm src/VoiceUI.h src/VoiceDSP.h | $(BUILD_DIR)
	$(CXX) $(OBJCXXFLAGS) -c $< -o $@

$(BUILD_DIR)/Entry.o: src/Entry.mm src/VoiceDSP.h src/AudioHook.h src/VoiceUI.h | $(BUILD_DIR)
	$(CXX) $(OBJCXXFLAGS) -c $< -o $@

$(BUILD_DIR)/$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $@
	codesign --force --sign - $@ || true
	@echo "Build thanh cong: $(BUILD_DIR)/$(TARGET)"

clean:
	rm -rf $(BUILD_DIR)
