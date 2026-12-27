// SPDX-License-Identifier: GPL-3.0-or-later
#include "../thread.h"
#include "unicode.h"
#include "utf8_prefix.h"
#include <pthread.h>
#include <pthread/qos.h>

namespace caspar {
void set_thread_name(const std::wstring& name)
{
    @autoreleasepool {
        auto utf8 = macos::to_utf8(macos::from_wide(name));
        if (!utf8 || utf8->find('\0') != std::string::npos) return;
        // Darwin allows 63 bytes plus the terminator, with a different
        // pthread_setname_np signature from Linux.
        std::string label(macos::utf8_prefix(*utf8, 63));
        (void)pthread_setname_np(label.c_str());
    }
}
void set_thread_realtime_priority()
{
    // Best-effort high QoS is not a hard real-time scheduling guarantee.
    // Do not request privileged SCHED_FIFO or Mach deadline policy.
    (void)pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
}
}
