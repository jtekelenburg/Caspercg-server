// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <cstddef>
#include <string_view>

namespace caspar::macos {
// Input is valid UTF-8 from Foundation. The result excludes any partially cut codepoint.
constexpr std::string_view utf8_prefix(std::string_view input, std::size_t bytes) noexcept
{
    if (input.size() <= bytes) return input;
    auto n = bytes;
    while (n && (static_cast<unsigned char>(input[n]) & 0xc0) == 0x80) --n;
    return input.substr(0, n);
}
}
