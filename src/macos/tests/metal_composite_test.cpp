// SPDX-License-Identifier: GPL-3.0-or-later
#include "../bgra_over.h"
#include <iostream>
using namespace caspar::macos;
int main()
{
    metal_compositor compositor;
    if (!compositor.available()) { std::cout << "SKIP: no Metal device\n"; return 77; }
    // Four independent synthetic frames with nonmultiple thread-group widths.
    for (unsigned channel = 0; channel < 4; ++channel) {
        constexpr std::size_t w = 137, h = 5, stride = w * 4 + 16;
        std::vector<std::uint8_t> fg(h * stride, 99), bg(h * w * 4);
        for (std::size_t y = 0; y < h; ++y)
            for (std::size_t x = 0; x < w; ++x) {
                auto a = (x * 7 + y * 13 + channel * 31) % 256;
                auto* s = fg.data() + y * stride + x * 4;
                auto* d = bg.data() + (y * w + x) * 4;
                for (unsigned c = 0; c < 3; ++c) {
                    s[c] = static_cast<std::uint8_t>(a * ((x + c * 61) % 256) / 255);
                    d[c] = static_cast<std::uint8_t>((x * 5 + c * 47 + channel) % 256);
                }
                s[3] = static_cast<std::uint8_t>(a); d[3] = 255;
            }
        bgra_view a{w,h,stride,fg}, b{w,h,w*4,bg};
        auto actual = compositor.composite(a,b,identity_layer(a));
        if (!actual) { std::cout << "SKIP: no Metal device\n"; return 77; }
        if (*actual != cpu_over(a,b)) return 1;
        for (unsigned rotation=0;rotation<4;++rotation) {
            layer_placement p{3,1,19,3,-2,1,31,4,127,rotation};
            if (compositor.composite(a,b,p) != cpu_layer(a,b,p)) return 2;
        }
    }
    // Smaller canvas after larger allocation checks capacity reuse.
    std::vector<std::uint8_t> tiny(4,0);
    bgra_view t{1,1,4,tiny};
    if (compositor.composite(t,t,identity_layer(t)) != cpu_over(t,t)) return 3;
    std::cout << "Metal / CPU pixel parity for four independent synthetic frames OK\n";
}
