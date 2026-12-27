// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "port_contract.h"
#include <algorithm>
#include <cstdint>
#include <optional>
#include <memory>
#include <span>
#include <stdexcept>
#include <vector>

namespace caspar::macos {
// Premultiplied BGRA8; identical dimensions and color space required.
struct bgra_view {
    std::size_t width, height, stride;
    std::span<const std::uint8_t> bytes;
};
inline std::size_t checked_over_size(bgra_view fg, bgra_view bg)
{
    if (fg.width != bg.width || fg.height != bg.height ||
        !valid_bgra_layout(fg.width, fg.height, fg.stride, fg.bytes.size()) ||
        !valid_bgra_layout(bg.width, bg.height, bg.stride, bg.bytes.size()) ||
        fg.width > std::numeric_limits<std::uint32_t>::max() / fg.height)
        throw std::invalid_argument("invalid BGRA layout or pixel count");
    return fg.width * fg.height * 4;
}
inline std::vector<std::uint8_t> cpu_over(bgra_view fg, bgra_view bg)
{
    std::vector<std::uint8_t> out(checked_over_size(fg, bg));
    for (std::size_t y = 0; y < fg.height; ++y) {
        for (std::size_t x = 0; x < fg.width * 4; x += 4) {
            const auto* s = fg.bytes.data() + y * fg.stride + x;
            const auto* d = bg.bytes.data() + y * bg.stride + x;
            for (unsigned c = 0; c < 4; ++c)
                out[y * fg.width * 4 + x + c] = static_cast<std::uint8_t>(
                    std::min(255u, s[c] + (d[c] * (255u - s[3]) + 127u) / 255u));
        }
    }
    return out;
}
// Pixel-space source crop and destination rectangle. Rotation is clockwise
// in quarter turns; destination may extend beyond the canvas.
struct layer_placement {
    std::uint32_t sx, sy, cw, ch;
    std::int32_t dx, dy;
    std::uint32_t tw, th, opacity = 255, rotation = 0;
};
// Matched 32-bit scalar ABI for C++ and Metal. The 16K cap keeps all
// shader coordinates and products representable without 64-bit GPU math.
struct layer_params {
    std::uint32_t sw, dw, dh, sx, sy, cw, ch;
    std::int32_t dx, dy;
    std::uint32_t tw, th, opacity, rotation;
};
static_assert(sizeof(layer_params) == 52);
inline layer_params checked_layer_dimensions(std::size_t fw,std::size_t fh,std::size_t bw,std::size_t bh,layer_placement p)
{
    constexpr std::size_t limit = 16384;
    if (!fw || !fh || !bw || !bh || fw > limit || fh > limit || bw > limit || bh > limit ||
        !p.cw || !p.ch || p.sx >= fw || p.sy >= fh ||
        p.cw > fw - p.sx || p.ch > fh - p.sy ||
        !p.tw || !p.th || p.tw > limit || p.th > limit ||
        p.dx < -32768 || p.dx > 32768 || p.dy < -32768 || p.dy > 32768 ||
        p.opacity > 255 || p.rotation > 3)
        throw std::invalid_argument("invalid layer parameters");
    return {static_cast<std::uint32_t>(fw), static_cast<std::uint32_t>(bw),
            static_cast<std::uint32_t>(bh), p.sx, p.sy, p.cw, p.ch,
            p.dx, p.dy, p.tw, p.th, p.opacity, p.rotation};
}
inline layer_params checked_layer(bgra_view fg,bgra_view bg,layer_placement p)
{
    if (!valid_bgra_layout(fg.width,fg.height,fg.stride,fg.bytes.size()) ||
        !valid_bgra_layout(bg.width,bg.height,bg.stride,bg.bytes.size()))
        throw std::invalid_argument("invalid BGRA layout");
    return checked_layer_dimensions(fg.width,fg.height,bg.width,bg.height,p);
}
inline layer_placement identity_layer(bgra_view a)
{
    if (a.width > 16384 || a.height > 16384)
        throw std::invalid_argument("layer exceeds dimensions");
    const auto w = static_cast<std::uint32_t>(a.width), h = static_cast<std::uint32_t>(a.height);
    return {0,0,w,h,0,0,w,h,255,0};
}
inline std::vector<std::uint8_t> cpu_layer(bgra_view fg, bgra_view bg, layer_placement placement)
{
    const auto p = checked_layer(fg,bg,placement);
    std::vector<std::uint8_t> out(bg.width * bg.height * 4);
    for (std::uint32_t y=0; y<p.dh; ++y) for (std::uint32_t x=0; x<p.dw; ++x) {
        const auto* d = bg.bytes.data() + y * bg.stride + x * 4;
        auto* o = out.data() + (y * p.dw + x) * 4;
        const auto lx = static_cast<std::int32_t>(x) - p.dx;
        const auto ly = static_cast<std::int32_t>(y) - p.dy;
        if (lx < 0 || ly < 0 || static_cast<std::uint32_t>(lx) >= p.tw ||
            static_cast<std::uint32_t>(ly) >= p.th) {
            std::copy_n(d,4,o); continue;
        }
        const auto u = static_cast<std::uint32_t>(lx) * (p.rotation % 2 ? p.ch : p.cw) / p.tw;
        const auto v = static_cast<std::uint32_t>(ly) * (p.rotation % 2 ? p.cw : p.ch) / p.th;
        auto sx = u, sy = v;
        switch (p.rotation) {
            case 1: sx=v; sy=p.ch-1-u; break;
            case 2: sx=p.cw-1-u; sy=p.ch-1-v; break;
            case 3: sx=p.cw-1-v; sy=u; break;
        }
        const auto* s = fg.bytes.data() + (p.sy+sy)*fg.stride + (p.sx+sx)*4;
        const auto a = (s[3]*p.opacity+127u)/255u;
        for (unsigned c=0;c<4;++c)
            o[c]=static_cast<std::uint8_t>(std::min(255u,(s[c]*p.opacity+127u)/255u+(d[c]*(255u-a)+127u)/255u));
    }
    return out;
}
// Persistent, serialised per instance. Create an instance per output channel
// when independent command queues and buffer ownership are needed.
class metal_compositor {
public:
    metal_compositor();
    ~metal_compositor();
    metal_compositor(const metal_compositor&) = delete;
    metal_compositor& operator=(const metal_compositor&) = delete;
    bool available() const noexcept;
    std::optional<std::vector<std::uint8_t>> composite(bgra_view fg, bgra_view bg, layer_placement p);
private:
    struct impl;
    std::unique_ptr<impl> state_;
};
// nullopt only when there is no Metal device; actual GPU failures throw.
std::optional<std::vector<std::uint8_t>> metal_over(bgra_view fg, bgra_view bg);
}
