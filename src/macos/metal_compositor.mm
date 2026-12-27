// SPDX-License-Identifier: GPL-3.0-or-later
#include "bgra_over.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstring>
#include <mutex>
namespace caspar::macos {
namespace {
constexpr const char* shader = R"METAL(
#include <metal_stdlib>
using namespace metal;
struct Params {
    uint sw,dw,dh,sx,sy,cw,ch;
    int dx,dy;
    uint tw,th,opacity,rotation;
};
kernel void bgra_layer(device const uchar4* fg [[buffer(0)]],
                       device const uchar4* bg [[buffer(1)]],
                       device uchar4* out [[buffer(2)]],
                       constant Params& p [[buffer(3)]],
                       uint i [[thread_position_in_grid]]) {
    if (i >= p.dw*p.dh) return;
    int lx=int(i%p.dw)-p.dx, ly=int(i/p.dw)-p.dy;
    if (lx<0 || ly<0 || uint(lx)>=p.tw || uint(ly)>=p.th) {
        out[i]=bg[i]; return;
    }
    uint u=uint(lx)*(p.rotation%2 ? p.ch:p.cw)/p.tw;
    uint v=uint(ly)*(p.rotation%2 ? p.cw:p.ch)/p.th;
    uint sx=u, sy=v;
    switch(p.rotation) {
        case 1: sx=v; sy=p.ch-1-u; break;
        case 2: sx=p.cw-1-u; sy=p.ch-1-v; break;
        case 3: sx=p.cw-1-v; sy=u; break;
    }
    uint4 s=(uint4(fg[(p.sy+sy)*p.sw+p.sx+sx])*p.opacity+127u)/255u;
    uint4 d=uint4(bg[i]);
    out[i]=uchar4(min(uint4(255),s+(d*(255u-s.w)+127u)/255u));
}
)METAL";
void upload(id<MTLBuffer> buffer, bgra_view view)
{
    auto* dst = static_cast<std::uint8_t*>(buffer.contents);
    if (!dst) throw std::runtime_error("Metal staging buffer unavailable");
    for (std::size_t y=0;y<view.height;++y)
        std::memcpy(dst+y*view.width*4,view.bytes.data()+y*view.stride,view.width*4);
}
id<MTLBuffer> ensure_buffer(id<MTLDevice> device, id<MTLBuffer> existing, std::size_t bytes)
{
    if (bytes>device.maxBufferLength) throw std::length_error("Metal buffer limit");
    if (existing && existing.length>=bytes) return existing;
    id<MTLBuffer> b=[device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (!b || !b.contents) throw std::runtime_error("Metal allocation failed");
    return b;
}
}
struct metal_compositor::impl {
    id<MTLDevice> device=nil;
    id<MTLCommandQueue> queue=nil;
    id<MTLComputePipelineState> pipeline=nil;
    id<MTLBuffer> fg=nil, bg=nil, out=nil;
    std::mutex mutex;
};
metal_compositor::metal_compositor():state_(std::make_unique<impl>())
{
    @autoreleasepool {
        auto& s=*state_;
        s.device=MTLCreateSystemDefaultDevice();
        if (!s.device) return;
        NSError* error=nil;
        id<MTLLibrary> library=[s.device newLibraryWithSource:[NSString stringWithUTF8String:shader] options:nil error:&error];
        if (!library) throw std::runtime_error(error ? error.localizedDescription.UTF8String : "Metal library failed");
        id<MTLFunction> fn=[library newFunctionWithName:@"bgra_layer"];
        if (!fn) throw std::runtime_error("Metal function missing");
        s.pipeline=[s.device newComputePipelineStateWithFunction:fn error:&error];
        if (!s.pipeline) throw std::runtime_error(error ? error.localizedDescription.UTF8String : "Metal pipeline failed");
        s.queue=[s.device newCommandQueue];
        if (!s.queue) throw std::runtime_error("Metal queue failed");
    }
}
metal_compositor::~metal_compositor()=default;
bool metal_compositor::available() const noexcept { return state_->device != nil; }
std::optional<std::vector<std::uint8_t>> metal_compositor::composite(bgra_view fg,bgra_view bg,layer_placement placement)
{
    const auto p=checked_layer(fg,bg,placement);
    const auto bytes=bg.width*bg.height*4;
    const auto count=p.dw*p.dh;
    auto& s=*state_;
    if (!available()) return std::nullopt;
    std::lock_guard lock(s.mutex);
    @autoreleasepool {
        s.fg=ensure_buffer(s.device,s.fg,fg.width*fg.height*4);
        s.bg=ensure_buffer(s.device,s.bg,bytes);
        s.out=ensure_buffer(s.device,s.out,bytes);
        upload(s.fg,fg); upload(s.bg,bg);
        id<MTLCommandBuffer> cmd=[s.queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder=[cmd computeCommandEncoder];
        if (!cmd || !encoder) throw std::runtime_error("Metal command creation failed");
        [encoder setComputePipelineState:s.pipeline];
        [encoder setBuffer:s.fg offset:0 atIndex:0];
        [encoder setBuffer:s.bg offset:0 atIndex:1];
        [encoder setBuffer:s.out offset:0 atIndex:2];
        [encoder setBytes:&p length:sizeof(p) atIndex:3];
        const auto lanes=s.pipeline.threadExecutionWidth;
        if (!lanes) throw std::runtime_error("Metal invalid thread width");
        [encoder dispatchThreadgroups:MTLSizeMake((static_cast<NSUInteger>(count)+lanes-1)/lanes,1,1)
                  threadsPerThreadgroup:MTLSizeMake(lanes,1,1)];
        [encoder endEncoding];
        [cmd commit];
        [cmd waitUntilCompleted];
        if (cmd.status!=MTLCommandBufferStatusCompleted)
            throw std::runtime_error(cmd.error ? cmd.error.localizedDescription.UTF8String : "Metal compute failed");
        const auto* data=static_cast<const std::uint8_t*>(s.out.contents);
        return std::vector<std::uint8_t>(data,data+bytes);
    }
}
std::optional<std::vector<std::uint8_t>> metal_over(bgra_view fg,bgra_view bg)
{
    (void)checked_over_size(fg,bg);
    static metal_compositor compositor;
    return compositor.composite(fg,bg,identity_layer(fg));
}
}
