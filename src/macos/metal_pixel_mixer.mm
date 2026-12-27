// SPDX-License-Identifier: GPL-3.0-or-later
#include "metal_pixel_mixer.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <CoreVideo/CVPixelBufferIOSurface.h>
#include <mutex>
#include <string>
#include <iostream>
#include <cstring>
namespace caspar::macos {
namespace {
constexpr auto shader=R"METAL(
#include <metal_stdlib>
using namespace metal;
struct Params { uint sw,dw,dh,sx,sy,cw,ch; int dx,dy; uint tw,th,opacity,rotation; };
kernel void texture_layer(texture2d<float,access::read> fg [[texture(0)]],
                          texture2d<float,access::read> bg [[texture(1)]],
                          texture2d<float,access::write> out [[texture(2)]],
                          constant Params& p [[buffer(0)]],
                          uint2 i [[thread_position_in_grid]]) {
    if(i.x>=p.dw || i.y>=p.dh) return;
    int lx=int(i.x)-p.dx, ly=int(i.y)-p.dy;
    float4 original=bg.read(i);
    if(lx<0 || ly<0 || uint(lx)>=p.tw || uint(ly)>=p.th) { out.write(original,i); return; }
    uint u=uint(lx)*(p.rotation%2?p.ch:p.cw)/p.tw;
    uint v=uint(ly)*(p.rotation%2?p.cw:p.ch)/p.th;
    uint sx=u,sy=v;
    switch(p.rotation) {
        case 1: sx=v; sy=p.ch-1-u; break;
        case 2: sx=p.cw-1-u; sy=p.ch-1-v; break;
        case 3: sx=p.cw-1-v; sy=u; break;
    }
    uint4 s=(uint4(round(fg.read(uint2(p.sx+sx,p.sy+sy))*255.0f))*p.opacity+127u)/255u;
    uint4 d=uint4(round(original*255.0f));
    uint4 r=min(uint4(255),s+(d*(255u-s.w)+127u)/255u);
    out.write(float4(r)/255.0f,i);
}
)METAL";
struct cv_texture {
    CVMetalTextureRef value=nullptr;
    ~cv_texture(){if(value) CFRelease(value);}
};
struct cv_buffer {
    CVPixelBufferRef value=nullptr;
    ~cv_buffer(){if(value) CVPixelBufferRelease(value);}
};
void require_bgra(CVPixelBufferRef buffer)
{
    if(!buffer || CVPixelBufferGetPixelFormatType(buffer)!=kCVPixelFormatType_32BGRA ||
       CVPixelBufferIsPlanar(buffer) || !CVPixelBufferGetIOSurface(buffer))
        throw std::invalid_argument("Metal texture mixer requires IOSurface BGRA8");
}
id<MTLTexture> wrap(CVMetalTextureCacheRef cache,CVPixelBufferRef buffer,cv_texture& holder,MTLTextureUsage usage)
{
    NSDictionary* attrs=@{(__bridge NSString*)kCVMetalTextureUsage:@(usage)};
    auto rc=CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,cache,buffer,
        (__bridge CFDictionaryRef)attrs,MTLPixelFormatBGRA8Unorm,CVPixelBufferGetWidth(buffer),
        CVPixelBufferGetHeight(buffer),0,&holder.value);
    if(rc!=kCVReturnSuccess || !holder.value)
        throw std::runtime_error("CVMetalTextureCache import failed: "+std::to_string(rc));
    id<MTLTexture> texture=CVMetalTextureGetTexture(holder.value);
    if(!texture) throw std::runtime_error("Metal texture missing");
    return texture;
}
void make_source(cv_buffer& b,std::size_t w,std::size_t h)
{
    NSDictionary* attrs=@{(__bridge NSString*)kCVPixelBufferMetalCompatibilityKey:@YES,
                          (__bridge NSString*)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    if(CVPixelBufferCreate(kCFAllocatorDefault,w,h,kCVPixelFormatType_32BGRA,
        (__bridge CFDictionaryRef)attrs,&b.value)!=kCVReturnSuccess || !b.value)
        throw std::runtime_error("source pixel buffer allocation failed");
}
void fill_source(CVPixelBufferRef buf,unsigned n,bool foreground)
{
    if(CVPixelBufferLockBaseAddress(buf,0)!=kCVReturnSuccess) throw std::runtime_error("source lock failed");
    auto* data=static_cast<std::uint8_t*>(CVPixelBufferGetBaseAddress(buf));
    const auto stride=CVPixelBufferGetBytesPerRow(buf), w=CVPixelBufferGetWidth(buf), h=CVPixelBufferGetHeight(buf);
    if(!data || stride<w*4) { CVPixelBufferUnlockBaseAddress(buf,0); throw std::runtime_error("invalid source buffer"); }
    for(std::size_t y=0;y<h;++y) for(std::size_t x=0;x<w;++x) {
        auto* p=data+y*stride+x*4;
        p[0]=foreground?static_cast<std::uint8_t>(x%80):static_cast<std::uint8_t>(x+n*16);
        p[1]=foreground?static_cast<std::uint8_t>(y%80):static_cast<std::uint8_t>(y*2);
        p[2]=foreground?static_cast<std::uint8_t>(n*80):0;
        p[3]=foreground?192:255;
    }
    CVPixelBufferUnlockBaseAddress(buf,0);
}
}
struct metal_pixel_mixer::impl {
    id<MTLDevice> device=nil;
    id<MTLCommandQueue> queue=nil;
    id<MTLComputePipelineState> pipeline=nil;
    CVMetalTextureCacheRef cache=nullptr;
    std::mutex mutex;
    ~impl(){if(cache) CFRelease(cache);}
};
metal_pixel_mixer::metal_pixel_mixer():state_(std::make_unique<impl>())
{
    @autoreleasepool {
        auto& s=*state_;
        s.device=MTLCreateSystemDefaultDevice();
        if(!s.device) return;
        NSError* error=nil;
        id<MTLLibrary> library=[s.device newLibraryWithSource:[NSString stringWithUTF8String:shader] options:nil error:&error];
        if(!library) throw std::runtime_error(error?error.localizedDescription.UTF8String:"Metal texture shader failed");
        id<MTLFunction> fn=[library newFunctionWithName:@"texture_layer"];
        if(!fn) throw std::runtime_error("Metal texture function missing");
        s.pipeline=[s.device newComputePipelineStateWithFunction:fn error:&error];
        s.queue=[s.device newCommandQueue];
        if(!s.pipeline || !s.queue || CVMetalTextureCacheCreate(kCFAllocatorDefault,nullptr,s.device,nullptr,&s.cache)!=kCVReturnSuccess || !s.cache)
            throw std::runtime_error("Metal texture pipeline/context failed");
    }
}
metal_pixel_mixer::~metal_pixel_mixer()=default;
bool metal_pixel_mixer::available() const noexcept {return state_->device!=nil;}
void metal_pixel_mixer::compose(CVPixelBufferRef fg,CVPixelBufferRef bg,CVPixelBufferRef out,layer_placement placement)
{
    require_bgra(fg); require_bgra(bg); require_bgra(out);
    if(CVPixelBufferGetIOSurface(out)==CVPixelBufferGetIOSurface(fg) ||
       CVPixelBufferGetIOSurface(out)==CVPixelBufferGetIOSurface(bg) ||
       CVPixelBufferGetWidth(out)!=CVPixelBufferGetWidth(bg) || CVPixelBufferGetHeight(out)!=CVPixelBufferGetHeight(bg))
        throw std::invalid_argument("Metal output aliases input or dimensions differ");
    const auto p=checked_layer_dimensions(CVPixelBufferGetWidth(fg),CVPixelBufferGetHeight(fg),
        CVPixelBufferGetWidth(bg),CVPixelBufferGetHeight(bg),placement);
    auto& s=*state_;
    if(!available()) throw std::runtime_error("no Metal device");
    std::lock_guard lock(s.mutex);
    @autoreleasepool {
        cv_texture a,b,c;
        id<MTLTexture> at=wrap(s.cache,fg,a,MTLTextureUsageShaderRead);
        id<MTLTexture> bt=wrap(s.cache,bg,b,MTLTextureUsageShaderRead);
        id<MTLTexture> ct=wrap(s.cache,out,c,MTLTextureUsageShaderWrite);
        id<MTLCommandBuffer> cmd=[s.queue commandBuffer];
        id<MTLComputeCommandEncoder> enc=[cmd computeCommandEncoder];
        if(!cmd || !enc) throw std::runtime_error("Metal texture command failed");
        [enc setComputePipelineState:s.pipeline];
        [enc setTexture:at atIndex:0]; [enc setTexture:bt atIndex:1]; [enc setTexture:ct atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:0];
        const auto lanes=s.pipeline.threadExecutionWidth;
        if(!lanes) throw std::runtime_error("Metal thread width missing");
        [enc dispatchThreadgroups:MTLSizeMake((p.dw+lanes-1)/lanes,p.dh,1)
            threadsPerThreadgroup:MTLSizeMake(lanes,1,1)];
        [enc endEncoding]; [cmd commit]; [cmd waitUntilCompleted];
        if(cmd.status!=MTLCommandBufferStatusCompleted)
            throw std::runtime_error(cmd.error?cmd.error.localizedDescription.UTF8String:"Metal texture dispatch failed");
    }
}
std::vector<std::uint8_t> read_test_buffer(CVPixelBufferRef buf)
{
    const auto w=CVPixelBufferGetWidth(buf), h=CVPixelBufferGetHeight(buf);
    std::vector<std::uint8_t> out(w*h*4);
    if(CVPixelBufferLockBaseAddress(buf,kCVPixelBufferLock_ReadOnly)!=kCVReturnSuccess)
        throw std::runtime_error("readback lock failed");
    const auto* data=static_cast<const std::uint8_t*>(CVPixelBufferGetBaseAddress(buf));
    const auto stride=CVPixelBufferGetBytesPerRow(buf);
    if(!data || stride<w*4) {
        CVPixelBufferUnlockBaseAddress(buf,kCVPixelBufferLock_ReadOnly);
        throw std::runtime_error("readback layout invalid");
    }
    for(std::size_t y=0;y<h;++y) std::memcpy(out.data()+y*w*4,data+y*stride,w*4);
    CVPixelBufferUnlockBaseAddress(buf,kCVPixelBufferLock_ReadOnly);
    return out;
}
int metal_texture_probe()
{
    @autoreleasepool {
        try {
            metal_pixel_mixer mixer;
            if(!mixer.available()) return 77;
            cv_buffer fg,bg,out;
            make_source(fg,32,16); make_source(bg,64,32); make_source(out,64,32);
            fill_source(fg.value,2,true); fill_source(bg.value,1,false);
            auto a=read_test_buffer(fg.value), b=read_test_buffer(bg.value);
            bgra_view av{32,16,128,a}, bv{64,32,256,b};
            for(unsigned rot=0;rot<4;++rot) {
                layer_placement p{2,1,21,13,-3,4,29,20,173,rot};
                mixer.compose(fg.value,bg.value,out.value,p);
                if(read_test_buffer(out.value)!=cpu_layer(av,bv,p)) return 1;
            }
            try {
                mixer.compose(fg.value,bg.value,bg.value,{0,0,32,16,0,0,32,16,255,0});
                return 1;
            } catch(const std::invalid_argument&) {}
            std::cout<<"IOSurface texture compositor CPU/GPU parity and alias rejection OK\n";
            return 0;
        } catch(const std::exception& e) { std::cerr<<e.what()<<'\n'; return 1; }
    }
}
void render_encoder_test_frame(metal_pixel_mixer& mixer,CVPixelBufferRef out,unsigned n)
{
    if(n>2) throw std::invalid_argument("invalid synthetic frame number");
    require_bgra(out);
    const auto w=CVPixelBufferGetWidth(out), h=CVPixelBufferGetHeight(out);
    cv_buffer fg,bg;
    make_source(fg,w,h); make_source(bg,w,h);
    fill_source(fg.value,n,true); fill_source(bg.value,n,false);
    mixer.compose(fg.value,bg.value,out,{0,0,static_cast<std::uint32_t>(w),static_cast<std::uint32_t>(h),
        0,0,static_cast<std::uint32_t>(w),static_cast<std::uint32_t>(h),255,0});
}
}
