// SPDX-License-Identifier: GPL-3.0-or-later
#include "native_media.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <iostream>

namespace caspar::macos {
int metal_probe()
{
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) {
            std::cout << "SKIP: no Metal device\n";
            return 77;
        }
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLBuffer> buffer = [device newBufferWithLength:256 options:MTLResourceStorageModeShared];
        if (!queue || !buffer || !buffer.contents) return 1;
        id<MTLCommandBuffer> command = [queue commandBuffer];
        if (!command) return 1;
        id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
        if (!blit) return 1;
        [blit fillBuffer:buffer range:NSMakeRange(0, 256) value:0xA5];
        [blit endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) return 1;
        const auto* bytes = static_cast<const unsigned char*>(buffer.contents);
        if (!std::all_of(bytes, bytes + 256, [](unsigned char b) { return b == 0xA5; })) return 1;
        std::cout << "Metal command queue and shared-buffer round trip OK\n";
        return 0;
    }
}
}
