// SPDX-License-Identifier: GPL-3.0-or-later
#include "../../common/prec_timer.h"
#include "../../common/os/macos/utf8_prefix.h"
#include <chrono>
#include <iostream>
#include <string_view>

using caspar::macos::utf8_prefix;
static_assert(utf8_prefix("abc", 2) == "ab");
static_assert(utf8_prefix("abc", 0).empty());
static_assert(utf8_prefix("abc", 9) == "abc");
static_assert(utf8_prefix("a\xC3\xA9z", 2) == "a");
static_assert(utf8_prefix("a\xC3\xA9z", 3) == "a\xC3\xA9");
static_assert(utf8_prefix("\xF0\x9F\x8E\xAC", 3).empty());
int main()
{
    using namespace std::chrono;
    caspar::prec_timer timer;
    timer.tick_nanos(0);
    auto start = steady_clock::now();
    for (int i = 0; i < 4; ++i) timer.tick_nanos(10000000);
    auto elapsed = duration_cast<microseconds>(steady_clock::now() - start);
    std::cout << "Four 10ms intervals elapsed (us): " << elapsed.count() << '\n';
    // Wall-clock scheduling jitter is expected; test early returns, not real-time QoS.
    if (elapsed < milliseconds(35)) return 1;
    timer.tick_nanos(-1);
    timer.tick_nanos(0);
    return 0;
}
