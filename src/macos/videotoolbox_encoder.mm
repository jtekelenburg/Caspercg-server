// SPDX-License-Identifier: GPL-3.0-or-later
#include "native_media.h"
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreVideo/CoreVideo.h>
#include <atomic>
#include <cstdint>
#include <iostream>

namespace caspar::macos {
namespace {
struct encode_result {
    CMVideoCodecType codec;
    std::atomic<unsigned> frames{0}, pts_mask{0};
    std::atomic<std::size_t> bytes{0};
    std::atomic<bool> failed{false};
};
void encoded(void* ref, void*, OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sample)
{
    auto& r=*static_cast<encode_result*>(ref);
    if (status!=noErr || (flags&kVTEncodeInfo_FrameDropped) || !sample ||
        !CMSampleBufferDataIsReady(sample)) { r.failed=true; return; }
    auto description=CMSampleBufferGetFormatDescription(sample);
    auto block=CMSampleBufferGetDataBuffer(sample);
    auto pts=CMSampleBufferGetPresentationTimeStamp(sample);
    auto index=CMTimeConvertScale(pts,30,kCMTimeRoundingMethod_Default);
    if (!description || CMFormatDescriptionGetMediaSubType(description)!=r.codec ||
        !block || !CMBlockBufferGetDataLength(block) || !CMTIME_IS_NUMERIC(index) ||
        index.value<0 || index.value>=3) { r.failed=true; return; }
    r.pts_mask.fetch_or(1u<<index.value);
    r.bytes.fetch_add(CMBlockBufferGetDataLength(block));
    ++r.frames;
}
bool unavailable(OSStatus status)
{
    return status==kVTCouldNotFindVideoEncoderErr || status==kVTVideoEncoderNotAvailableNowErr;
}
}
int videotoolbox_encode_probe(bool hevc,bool hardware_only)
{
    @autoreleasepool {
        constexpr int width=128, height=96;
        encode_result result{hevc?kCMVideoCodecType_HEVC:kCMVideoCodecType_H264};
        NSDictionary* spec=hardware_only
            ? @{(__bridge NSString*)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:@YES}
            : @{(__bridge NSString*)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder:@YES};
        NSDictionary* attrs=@{(__bridge NSString*)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
                              (__bridge NSString*)kCVPixelBufferWidthKey:@(width),
                              (__bridge NSString*)kCVPixelBufferHeightKey:@(height),
                              (__bridge NSString*)kCVPixelBufferIOSurfacePropertiesKey:@{}};
        VTCompressionSessionRef session=nullptr;
        OSStatus status=VTCompressionSessionCreate(kCFAllocatorDefault,width,height,result.codec,
            (__bridge CFDictionaryRef)spec,(__bridge CFDictionaryRef)attrs,nullptr,encoded,&result,&session);
        if (status!=noErr || !session) {
            if (session) { VTCompressionSessionInvalidate(session); CFRelease(session); }
            std::cout << "VideoToolbox session status="<<status<<" hardware_only="<<hardware_only<<'\n';
            return unavailable(status)?77:1;
        }
        auto finish=[&](int rc) {
            VTCompressionSessionInvalidate(session);
            CFRelease(session);
            return rc;
        };
        status=VTSessionSetProperty(session,kVTCompressionPropertyKey_AllowFrameReordering,kCFBooleanFalse);
        if (status!=noErr) return finish(1);
        status=VTCompressionSessionPrepareToEncodeFrames(session);
        if (status!=noErr) { std::cerr<<"Prepare status="<<status<<'\n'; return finish(unavailable(status)?77:1); }
        CVPixelBufferPoolRef pool=VTCompressionSessionGetPixelBufferPool(session);
        if (!pool) return finish(1);
        for (int n=0;n<3;++n) {
            CVPixelBufferRef frame=nullptr;
            if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,pool,&frame)!=kCVReturnSuccess || !frame)
                return finish(1);
            if (CVPixelBufferLockBaseAddress(frame,0)!=kCVReturnSuccess) {
                CVPixelBufferRelease(frame); return finish(1);
            }
            auto* data=static_cast<std::uint8_t*>(CVPixelBufferGetBaseAddress(frame));
            auto stride=CVPixelBufferGetBytesPerRow(frame);
            if (!data || stride<width*4 || CVPixelBufferGetPixelFormatType(frame)!=kCVPixelFormatType_32BGRA) {
                CVPixelBufferUnlockBaseAddress(frame,0); CVPixelBufferRelease(frame); return finish(1);
            }
            for (int y=0;y<height;++y) for (int x=0;x<width;++x) {
                auto* p=data+y*stride+x*4;
                p[0]=static_cast<std::uint8_t>(x+n*16);
                p[1]=static_cast<std::uint8_t>(y*2);
                p[2]=static_cast<std::uint8_t>(n*80); p[3]=255;
            }
            CVPixelBufferUnlockBaseAddress(frame,0);
            status=VTCompressionSessionEncodeFrame(session,frame,CMTimeMake(n,30),CMTimeMake(1,30),
                                                   nullptr,nullptr,nullptr);
            CVPixelBufferRelease(frame);
            if (status!=noErr) { std::cerr<<"Encode status="<<status<<'\n'; return finish(unavailable(status)?77:1); }
        }
        status=VTCompressionSessionCompleteFrames(session,kCMTimeInvalid);
        CFTypeRef property=nullptr;
        OSStatus hw_status=VTSessionCopyProperty(session,kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                                                 kCFAllocatorDefault,&property);
        bool hardware=hw_status==noErr && property && CFEqual(property,kCFBooleanTrue);
        if (property) CFRelease(property);
        std::cout << "VideoToolbox "<<(hevc?"HEVC":"H264")<<" frames="<<result.frames.load()
                  <<" bytes="<<result.bytes.load()<<" hardware="<<(hw_status==noErr?(hardware?"yes":"no"):"unknown")<<'\n';
        if (status!=noErr || result.failed || result.frames!=3 || result.pts_mask!=7 || !result.bytes ||
            (hardware_only && !hardware)) return finish(1);
        return finish(0);
    }
}
}
