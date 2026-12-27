// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "port_contract.h"
#include <algorithm>
#include <cstdint>
#include <optional>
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
// nullopt only when there is no Metal device; actual GPU failures throw.
std::optional<std::vector<std::uint8_t>> metal_over(bgra_view fg, bgra_view bg);
}
