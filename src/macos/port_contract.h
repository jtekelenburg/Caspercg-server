// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <cstddef>
#include <limits>
namespace caspar::macos {
// BGRA8 staging buffer layout; no assumptions about ownership or GPU import.
constexpr bool valid_bgra_layout(std::size_t width, std::size_t height,
                                 std::size_t stride, std::size_t bytes) noexcept
{
    return width && height && width <= std::numeric_limits<std::size_t>::max() / 4
        && stride >= width * 4 && height <= bytes / stride;
}
struct vulkan_requirements {
    bool api13, descriptor_indexing, partially_bound, runtime_array,
         nonuniform_sampled_image, timeline, dynamic_rendering, sync2,
         local_read_extension, local_read;
    constexpr bool supported() const noexcept {
        return api13 && descriptor_indexing && partially_bound && runtime_array
            && nonuniform_sampled_image && timeline && dynamic_rendering && sync2
            && local_read_extension && local_read;
    }
};
}
