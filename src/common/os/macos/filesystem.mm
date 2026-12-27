// SPDX-License-Identifier: GPL-3.0-or-later
#include "../filesystem.h"
#include "unicode.h"
#include <filesystem>
#include <system_error>

namespace caspar {
namespace fs = std::filesystem;
std::optional<std::wstring> find_case_insensitive(const std::wstring& requested)
{
    @autoreleasepool {
        auto bytes = macos::to_utf8(macos::from_wide(requested));
        if (!bytes || bytes->empty() || bytes->find('\0') != std::string::npos) return {};
        std::error_code ec;
        fs::path p(*bytes);
        if (fs::exists(p, ec) && !ec) return requested;
        ec.clear();
        p = fs::absolute(p, ec);
        if (ec) return {};
        fs::path result = p.root_path();
        // Preserve symlink and '..' semantics, rather than lexically normalizing.
        for (const auto& part : p.relative_path()) {
            auto exact = result / part;
            if (fs::exists(exact, ec) && !ec) { result = exact; continue; }
            ec.clear();
            NSString* needle = macos::from_utf8(part.native());
            if (!needle) return {};
            std::optional<fs::path> match;
            fs::directory_iterator it(result, ec), end;
            while (!ec && it != end) {
                auto leaf = it->path().filename();
                NSString* candidate = macos::from_utf8(leaf.native());
                if (candidate && [candidate caseInsensitiveCompare:needle] == NSOrderedSame) {
                    // On case-sensitive volumes, don't silently select one of
                    // multiple equally matching assets.
                    if (match) return {};
                    match = leaf;
                }
                it.increment(ec);
            }
            if (ec || !match) return {};
            result /= *match;
        }
        if (!fs::exists(result, ec) || ec) return {};
        return macos::to_wide(macos::from_utf8(result.native()));
    }
}
std::wstring clean_path(std::wstring path)
{
    std::wstring result;
    result.reserve(path.size());
    for (std::size_t i = 0; i < path.size(); ++i) {
        if (path[i] == L'\\') {
            result.push_back(L'/');
            if (i + 1 < path.size() && path[i+1] == L'\\') ++i;
        } else result.push_back(path[i]);
    }
    return result;
}
std::wstring ensure_trailing_slash(std::wstring folder)
{
    if (!folder.empty() && folder.back() != L'/') folder.push_back(L'/');
    return folder;
}
}
