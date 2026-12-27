// SPDX-License-Identifier: GPL-3.0-or-later
#include "bgra_over.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstring>
namespace caspar::macos {
namespace {
constexpr const char* shader = R"METAL(
#include <metal_stdlib>
using namespace metal;
kernel void bgra_over(device const uchar4* fg [[buffer(0)]],
                      device const uchar4* bg [[buffer(1)]],
                      device uchar4* out [[buffer(2)]],
                      constant uint& count [[buffer(3)]],
                      uint i [[thread_position_in_grid]]) {
    if (i >= count) return;
    uint4 s = uint4(fg[i]);
    uint4 d = uint4(bg[i]);
    out[i] = uchar4(min(uint4(255), s + (d * (255u - s.w) + 127u) / 255u));
}
)METAL";
void upload(id<MTLBuffer> buffer, bgra_view view)
{
    auto* dst = static_cast<std::uint8_t*>(buffer.contents);
    if (!dst) throw std::runtime_error("Metal staging buffer unavailable");
    for (std::size_t y = 0; y < view.height; ++y)
        std::memcpy(dst + y * view.width * 4, view.bytes.data() + y * view.stride, view.width * 4);
}
}
std::optional<std::vector<std::uint8_t>> metal_over(bgra_view fg, bgra_view bg)
{
    const auto bytes = checked_over_size(fg, bg);
    const auto count = static_cast<std::uint32_t>(bytes / 4);
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) return std::nullopt;
        if (bytes > device.maxBufferLength) throw std::length_error("Metal buffer limit");
        NSError* error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:[NSString stringWithUTF8String:shader] options:nil error:&error];
        if (!library) throw std::runtime_error(error ? error.localizedDescription.UTF8String : "Metal library failed");
        id<MTLFunction> fn = [library newFunctionWithName:@"bgra_over"];
        if (!fn) throw std::runtime_error("Metal function missing");
        id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:fn error:&error];
        if (!pipeline) throw std::runtime_error(error ? error.localizedDescription.UTF8String : "Metal pipeline failed");
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLBuffer> a = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> b = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> result = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        if (!queue || !a || !b || !result || !result.contents) throw std::runtime_error("Metal allocation failed");
        upload(a, fg);
        upload(b, bg);
        id<MTLCommandBuffer> cmd = [queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [cmd computeCommandEncoder];
        if (!cmd || !encoder) throw std::runtime_error("Metal command creation failed");
        [encoder setComputePipelineState:pipeline];
        [encoder setBuffer:a offset:0 atIndex:0];
        [encoder setBuffer:b offset:0 atIndex:1];
        [encoder setBuffer:result offset:0 atIndex:2];
        [encoder setBytes:&count length:sizeof(count) atIndex:3];
        const auto lanes = pipeline.threadExecutionWidth;
        if (!lanes) throw std::runtime_error("Metal invalid thread width");
        [encoder dispatchThreadgroups:MTLSizeMake((static_cast<NSUInteger>(count) + lanes - 1) / lanes, 1, 1)
                  threadsPerThreadgroup:MTLSizeMake(lanes, 1, 1)];
        [encoder endEncoding];
        [cmd commit];
        [cmd waitUntilCompleted];
        if (cmd.status != MTLCommandBufferStatusCompleted)
            throw std::runtime_error(cmd.error ? cmd.error.localizedDescription.UTF8String : "Metal compute failed");
        const auto* p = static_cast<const std::uint8_t*>(result.contents);
        return std::vector<std::uint8_t>(p, p + bytes);
    }
}
}
