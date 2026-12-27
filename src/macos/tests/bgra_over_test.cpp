// SPDX-License-Identifier: GPL-3.0-or-later
#include "../bgra_over.h"
#include <array>
#include <iostream>
using namespace caspar::macos;
int main()
{
    // 2x2, padded foreground; transparent, opaque, half-alpha and black.
    const std::array<std::uint8_t,24> fg{0,0,0,0, 5,10,15,255, 99,99,99,99,
                                        20,40,60,128, 0,0,0,255, 99,99,99,99};
    const std::array<std::uint8_t,16> bg{10,20,30,255, 30,40,50,255,
                                        100,80,60,255, 255,255,255,255};
    const std::vector<std::uint8_t> expected{10,20,30,255, 5,10,15,255,
                                             70,80,90,255, 0,0,0,255};
    const bgra_view a{2,2,12,fg}, b{2,2,8,bg};
    if (cpu_over(a,b) != expected) return 1;
    try { (void)cpu_over({2,2,7,fg}, b); return 2; }
    catch (const std::invalid_argument&) {}
    try { (void)cpu_over(a, {2,1,8,bg}); return 3; }
    catch (const std::invalid_argument&) {}
    try { (void)cpu_over(a, {2,2,8,std::span(bg).first(15)}); return 4; }
    catch (const std::invalid_argument&) {}
    if (cpu_layer(a,b,identity_layer(a)) != expected) return 5;
    const std::array<std::uint8_t,8> source{10,0,0,255, 20,0,0,255};
    const std::array<std::uint8_t,16> blank{};
    bgra_view s{2,1,8,source}, canvas{2,2,8,blank};
    auto rotated=cpu_layer(s,canvas,{0,0,2,1,1,0,1,2,255,1});
    if (rotated != std::vector<std::uint8_t>{0,0,0,0,10,0,0,255,0,0,0,0,20,0,0,255}) return 6;
    auto clipped=cpu_layer(s,canvas,{1,0,1,1,-1,0,2,2,128,0});
    if (clipped != std::vector<std::uint8_t>{10,0,0,128,0,0,0,0,10,0,0,128,0,0,0,0}) return 7;
    try { (void)cpu_layer(s,canvas,{0,0,3,1,0,0,2,2,255,0}); return 8; }
    catch (const std::invalid_argument&) {}
    std::cout << "BGRA alpha-over, padded rows and invalid layouts OK\n";
}
