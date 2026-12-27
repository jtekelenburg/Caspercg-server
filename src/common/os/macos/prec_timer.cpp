// SPDX-License-Identifier: GPL-3.0-or-later
#include "../../prec_timer.h"
#include <chrono>
#include <limits>
#include <thread>

namespace caspar {
namespace {
using clock = std::chrono::steady_clock;
int64_t monotonic_ns()
{
    return std::chrono::duration_cast<std::chrono::nanoseconds>(clock::now().time_since_epoch()).count();
}
}

prec_timer::prec_timer() : time_(0) {}

void prec_timer::tick_nanos(int64_t interval)
{
    const auto now = monotonic_ns();
    // Match upstream semantics: the first call primes the timer, late frames
    // rebase to actual time; never try to catch up by bursting frames.
    if (time_ != 0 && now >= time_ && interval > 0) {
        auto elapsed = now - time_;
        if (elapsed < interval) {
            // Chunk long waits so converting an extreme input to a clock time
            // point cannot overflow. Ordinary media periods are ~17–42 ms.
            constexpr int64_t max_wait = 1000000000;
            while (elapsed < interval) {
                auto remaining = interval - elapsed;
                auto wait = remaining > max_wait ? max_wait : remaining;
                std::this_thread::sleep_for(std::chrono::nanoseconds(wait));
                auto t = monotonic_ns();
                if (t < time_) break;
                elapsed = t - time_;
            }
        }
    }
    time_ = monotonic_ns();
}
}
