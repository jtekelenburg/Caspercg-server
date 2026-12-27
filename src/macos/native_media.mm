// SPDX-License-Identifier: GPL-3.0-or-later
#include "native_media.h"
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreVideo/CoreVideo.h>
#import <VideoToolbox/VideoToolbox.h>
#include <iostream>
#include <vector>

namespace caspar::macos {
int media_probe()
{
    @autoreleasepool {
        AudioObjectPropertyAddress address{kAudioHardwarePropertyDevices,
            kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        UInt32 size = 0;
        OSStatus status = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, nullptr, &size);
        std::vector<AudioObjectID> devices;
        if (status == noErr && size % sizeof(AudioObjectID) == 0) {
            devices.resize(size / sizeof(AudioObjectID));
            if (size) status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, &size, devices.data());
        }
        std::cout << "CoreAudio enumeration status=" << status << " count="
                  << (status == noErr ? size / sizeof(AudioObjectID) : 0) << '\n';
        // Enumeration only: no capture session, microphone access or permission request.
        NSArray<AVCaptureDevice*>* cameras = [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo];
        std::cout << "AVFoundation video devices=" << cameras.count << '\n';
        std::cout << "VideoToolbox hardware H264 decode=" << VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
                  << " HEVC decode=" << VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) << '\n';
        CVPixelBufferRef buffer = nullptr;
        CVReturn result = CVPixelBufferCreate(kCFAllocatorDefault, 64, 64,
            kCVPixelFormatType_32BGRA, nullptr, &buffer);
        if (result != kCVReturnSuccess || !buffer) {
            std::cerr << "CoreVideo buffer creation failed: " << result << '\n';
            return 1;
        }
        CVPixelBufferRelease(buffer);
        return 0; // Availability informational; camera/audio hardware not required on CI VMs.
    }
}
}
