// SPDX-License-Identifier: GPL-3.0-or-later
#include "../../common/os/filesystem.h"
#include "../../common/os/thread.h"
#include "../../common/os/macos/unicode.h"
#include "../../shell/platform_specific.h"
#import <Foundation/Foundation.h>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <pthread.h>
#include <stdexcept>
#include <unistd.h>

namespace fs = std::filesystem;
int main()
{
    @autoreleasepool {
        // Exercise path conversion and lookup under a unique temporary folder.
        char pattern[] = "/tmp/caspar-darwin-XXXXXX";
        auto* temp = mkdtemp(pattern);
        if (!temp) return 1;
        struct cleanup { fs::path path; ~cleanup() { std::error_code ec; fs::remove_all(path, ec); } } guard{temp};
        fs::create_directory(guard.path / "Media");
        std::ofstream(guard.path / "Media" / "Clip.mov") << "test";
        auto path = caspar::macos::to_wide(caspar::macos::from_utf8((guard.path / "media" / "clip.mov").native()));
        if (!path) return 1;
        auto found = caspar::find_case_insensitive(*path);
        if (!found) return 1;
        auto bytes = caspar::macos::to_utf8(caspar::macos::from_wide(*found));
        if (!bytes || !fs::equivalent(fs::path(*bytes), guard.path / "Media" / "Clip.mov")) return 1;
        if (caspar::find_case_insensitive(*path + L".missing")) return 1;
        if (caspar::find_case_insensitive(L"") || caspar::find_case_insensitive(std::wstring(1, L'\0'))) return 1;
        if (caspar::clean_path(L"Media\\Clip.mov") != L"Media/Clip.mov") return 1;
        if (caspar::ensure_trailing_slash(L"Media") != L"Media/" || !caspar::ensure_trailing_slash(L"").empty()) return 1;
        auto unicode = caspar::macos::to_wide(caspar::macos::from_wide(L"caf\u00e9 \U0001f3ac"));
        if (!unicode || *unicode != L"caf\u00e9 \U0001f3ac") return 1;
        caspar::set_thread_name(L"caspar-mac-test");
        char name[64]{};
        if (pthread_getname_np(pthread_self(), name, sizeof(name)) != 0 || std::string(name) != "caspar-mac-test") return 1;
        caspar::setup_prerequisites();
        caspar::setup_console_window();
        caspar::wait_for_keypress();
        std::cout << "Darwin paths, Unicode, thread naming and CLI smoke passed\n";
        return 0;
    }
}
