// SPDX-License-Identifier: GPL-3.0-or-later
#include "native_media.h"
#include "metal_pixel_mixer.h"
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#include <array>
#include <atomic>
#include <cstring>
#include <mutex>
#include <cmath>
#include <cstdint>
#include <iostream>

namespace caspar::macos {
namespace {
struct encode_result {
    CMVideoCodecType codec;
    bool retain_samples;
    std::mutex mutex;
    std::array<CMSampleBufferRef,3> samples{};
    ~encode_result() { for(auto sample:samples) if(sample) CFRelease(sample); }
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
    if (r.retain_samples) {
        std::lock_guard lock(r.mutex);
        auto& slot=r.samples[static_cast<std::size_t>(index.value)];
        if (slot) { r.failed=true; return; }
        CFRetain(sample);
        slot=sample;
    }
    r.pts_mask.fetch_or(1u<<index.value);
    r.bytes.fetch_add(CMBlockBufferGetDataLength(block));
    ++r.frames;
}
bool unavailable(OSStatus status)
{
    return status==kVTCouldNotFindVideoEncoderErr || status==kVTVideoEncoderNotAvailableNowErr;
}
struct decode_result {
    std::atomic<unsigned> frames{0}, pts_mask{0};
    std::atomic<bool> failed{false};
    std::mutex mutex;
    CVPixelBufferRef middle=nullptr;
    ~decode_result() { if(middle) CVPixelBufferRelease(middle); }
};
void decoded(void* ref,void*,OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef image,
             CMTime pts,CMTime)
{
    auto& r=*static_cast<decode_result*>(ref);
    auto index=CMTimeConvertScale(pts,30,kCMTimeRoundingMethod_Default);
    if (status!=noErr || (flags&kVTDecodeInfo_FrameDropped) || !image ||
        !CMTIME_IS_NUMERIC(index) || index.value<0 || index.value>=3 ||
        CVPixelBufferGetWidth(image)!=128 || CVPixelBufferGetHeight(image)!=96 ||
        CVPixelBufferGetPixelFormatType(image)!=kCVPixelFormatType_32BGRA ||
        CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly)!=kCVReturnSuccess) {
        r.failed=true; return;
    }
    const auto* data=static_cast<const std::uint8_t*>(CVPixelBufferGetBaseAddress(image));
    auto stride=CVPixelBufferGetBytesPerRow(image);
    // Lossy codec: verify the central red patch tracks the frame's synthetic color,
    // not byte identity. This also checks that the decoded pixels are accessible.
    if (!data || stride<128*4) r.failed=true;
    else {
        unsigned red=0;
        for(unsigned y=40;y<56;++y) for(unsigned x=56;x<72;++x)
            red+=data[y*stride+x*4+2];
        if(std::abs(static_cast<int>(red/256)-static_cast<int>(index.value)*80)>35)
            r.failed=true;
    }
    CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    if(index.value==1) {
        std::lock_guard lock(r.mutex);
        if(r.middle) r.failed=true;
        else r.middle=CVPixelBufferRetain(image);
    }
    r.pts_mask.fetch_or(1u<<index.value);
    ++r.frames;
}
bool decoder_unavailable(OSStatus status)
{
    return status==kVTCouldNotFindVideoDecoderErr || status==kVTVideoDecoderNotAvailableNowErr;
}
// Import the decoder's actual BGRA output as a Metal texture and verify a GPU
// blit matches its CPU-visible bytes. No intermediate CPU texture upload.
int metal_import(CVPixelBufferRef image)
{
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if(!device) return 77;
    CVMetalTextureCacheRef cache=nullptr;
    if(CVMetalTextureCacheCreate(kCFAllocatorDefault,nullptr,device,nullptr,&cache)!=kCVReturnSuccess || !cache)
        return 1;
    CVMetalTextureRef wrapped=nullptr;
    const auto w=CVPixelBufferGetWidth(image), h=CVPixelBufferGetHeight(image);
    auto status=CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,cache,image,nullptr,
        MTLPixelFormatBGRA8Unorm,w,h,0,&wrapped);
    auto finish=[&](int rc) { if(wrapped) CFRelease(wrapped); CFRelease(cache); return rc; };
    if(status!=kCVReturnSuccess || !wrapped) return finish(1);
    id<MTLTexture> texture=CVMetalTextureGetTexture(wrapped);
    id<MTLCommandQueue> queue=[device newCommandQueue];
    const auto pitch=(w*4+255)&~std::size_t(255);
    id<MTLBuffer> buffer=[device newBufferWithLength:pitch*h options:MTLResourceStorageModeShared];
    if(!texture || !queue || !buffer || !buffer.contents) return finish(1);
    id<MTLCommandBuffer> cmd=[queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[cmd blitCommandEncoder];
    if(!cmd || !blit) return finish(1);
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(w,h,1) toBuffer:buffer destinationOffset:0
                destinationBytesPerRow:pitch destinationBytesPerImage:pitch*h];
    [blit endEncoding];
    [cmd commit]; [cmd waitUntilCompleted];
    if(cmd.status!=MTLCommandBufferStatusCompleted) return finish(1);
    if(CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly)!=kCVReturnSuccess) return finish(1);
    const auto* cpu=static_cast<const std::uint8_t*>(CVPixelBufferGetBaseAddress(image));
    const auto* gpu=static_cast<const std::uint8_t*>(buffer.contents);
    const auto stride=CVPixelBufferGetBytesPerRow(image);
    bool match=cpu && stride>=w*4;
    for(std::size_t y=0;match && y<h;++y) match=std::memcmp(cpu+y*stride,gpu+y*pitch,w*4)==0;
    CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    std::cout<<"Decoded CoreVideo -> Metal texture pixel parity="<<match<<'\n';
    return finish(match?0:1);
}
int decode_samples(const encode_result& source,bool hardware_only,bool metal_interop)
{
    decode_result result;
    for(auto sample:source.samples) if(!sample) return 1;
    auto format=CMSampleBufferGetFormatDescription(source.samples[0]);
    if(!format) return 1;
    NSDictionary* spec=hardware_only
        ? @{(__bridge NSString*)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:@YES}
        : @{(__bridge NSString*)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder:@YES};
    NSDictionary* attrs=@{(__bridge NSString*)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
                           (__bridge NSString*)kCVPixelBufferMetalCompatibilityKey:@YES,
                           (__bridge NSString*)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    VTDecompressionOutputCallbackRecord callback{decoded,&result};
    VTDecompressionSessionRef session=nullptr;
    OSStatus status=VTDecompressionSessionCreate(kCFAllocatorDefault,format,(__bridge CFDictionaryRef)spec,
        (__bridge CFDictionaryRef)attrs,&callback,&session);
    if(status!=noErr || !session) {
        if(session) { VTDecompressionSessionInvalidate(session); CFRelease(session); }
        std::cout<<"VideoToolbox decode session status="<<status<<'\n';
        return decoder_unavailable(status)?77:1;
    }
    auto finish=[&](int rc) {
        // Do not destroy callback state while asynchronous work is outstanding.
        (void)VTDecompressionSessionWaitForAsynchronousFrames(session);
        VTDecompressionSessionInvalidate(session); CFRelease(session); return rc;
    };
    for(auto sample:source.samples) {
        status=VTDecompressionSessionDecodeFrame(session,sample,kVTDecodeFrame_EnableAsynchronousDecompression,nullptr,nullptr);
        if(status!=noErr) { std::cerr<<"Decode status="<<status<<'\n'; return finish(1); }
    }
    status=VTDecompressionSessionFinishDelayedFrames(session);
    if(status!=noErr) return finish(1);
    status=VTDecompressionSessionWaitForAsynchronousFrames(session);
    CFTypeRef property=nullptr;
    auto hw_status=VTSessionCopyProperty(session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,kCFAllocatorDefault,&property);
    bool hardware=hw_status==noErr && property && CFEqual(property,kCFBooleanTrue);
    if(property) CFRelease(property);
    std::cout<<"VideoToolbox decoded frames="<<result.frames.load()<<" hardware="
             <<(hw_status==noErr?(hardware?"yes":"no"):"unknown")<<'\n';
    if(status!=noErr || result.failed || result.frames!=3 || result.pts_mask!=7 ||
        (hardware_only && !hardware) || !result.middle) return finish(1);
    return finish(metal_interop?metal_import(result.middle):0);
}
}
int videotoolbox_encode_probe(bool hevc,bool hardware_only,bool roundtrip,bool metal_interop,bool gpu_input)
{
    @autoreleasepool {
        constexpr int width=128, height=96;
        std::unique_ptr<metal_pixel_mixer> mixer;
        if(gpu_input) {
            try { mixer=std::make_unique<metal_pixel_mixer>(); }
            catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
            if(!mixer->available()) return 77;
        }
        encode_result result{hevc?kCMVideoCodecType_HEVC:kCMVideoCodecType_H264,roundtrip};
        NSDictionary* spec=hardware_only
            ? @{(__bridge NSString*)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:@YES}
            : @{(__bridge NSString*)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder:@YES};
        NSDictionary* attrs=@{(__bridge NSString*)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
                              (__bridge NSString*)kCVPixelBufferWidthKey:@(width),
                              (__bridge NSString*)kCVPixelBufferHeightKey:@(height),
                              (__bridge NSString*)kCVPixelBufferMetalCompatibilityKey:@YES,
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
            if(gpu_input) {
                try { render_encoder_test_frame(*mixer,frame,n); }
                catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; CVPixelBufferRelease(frame); return finish(1); }
            } else {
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
            }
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
                  <<" bytes="<<result.bytes.load()<<" gpu_input="<<gpu_input<<" hardware="<<(hw_status==noErr?(hardware?"yes":"no"):"unknown")<<'\n';
        if (status!=noErr || result.failed || result.frames!=3 || result.pts_mask!=7 || !result.bytes ||
            (hardware_only && !hardware)) return finish(1);
        finish(0);
        return roundtrip?decode_samples(result,hardware_only,metal_interop):0;
    }
}
}
