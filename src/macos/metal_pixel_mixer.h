// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "bgra_over.h"
#include <CoreVideo/CoreVideo.h>
namespace caspar::macos {
// Caller owns the buffers, must not mutate them while compose() is executing.
// BGRA8 premultiplied, matching color space; output must not alias either input.
class metal_pixel_mixer {
public:
    metal_pixel_mixer();
    ~metal_pixel_mixer();
    metal_pixel_mixer(const metal_pixel_mixer&)=delete;
    metal_pixel_mixer& operator=(const metal_pixel_mixer&)=delete;
    bool available() const noexcept;
    void compose(CVPixelBufferRef fg,CVPixelBufferRef bg,CVPixelBufferRef out,layer_placement p);
private:
    struct impl;
    std::unique_ptr<impl> state_;
};
// Test source generation only; output is written on the GPU, not CPU mapped.
void render_encoder_test_frame(metal_pixel_mixer& mixer,CVPixelBufferRef out,unsigned n);
}
