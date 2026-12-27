// SPDX-License-Identifier: GPL-3.0-or-later
#include "platform_specific.h"
#include <common/os/thread.h>
#import <Foundation/Foundation.h>
#include <iostream>
#include <locale>
#include <stdexcept>

namespace caspar {
namespace {
struct activity_guard {
    id activity;
    activity_guard()
    {
        @autoreleasepool {
            activity = [[NSProcessInfo processInfo]
                beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                reason:@"CasparCG media processing"];
        }
    }
    ~activity_guard()
    {
        @autoreleasepool {
            if (activity) [[NSProcessInfo processInfo] endActivity:activity];
        }
    }
};
}
void setup_process_scheduling()
{
    // Retain the activity for the server process lifetime. Allow system sleep.
    static activity_guard guard;
    (void)guard;
}
void setup_prerequisites()
{
    // No XInitThreads dependency. If the environment locale is invalid,
    // keep standard classic locale instead of aborting startup.
    std::wcout.sync_with_stdio(false);
    try {
        auto locale = std::locale("");
        std::wcout.imbue(locale);
        std::wcin.imbue(locale);
    } catch (const std::runtime_error&) {
        std::wcout.imbue(std::locale::classic());
        std::wcin.imbue(std::locale::classic());
    }
}
void setup_console_window() {} // CLI process; no GUI console created.
void increase_process_priority() { set_thread_realtime_priority(); }
void wait_for_keypress() {} // Avoid blocking unattended deployments.
std::shared_ptr<void> setup_debugging_environment() { return nullptr; }
void wait_for_remote_debugging() {}
}
