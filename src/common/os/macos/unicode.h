// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import <Foundation/Foundation.h>
#include <bit>
#include <cstring>
#include <optional>
#include <string>

namespace caspar::macos {
// Darwin wchar_t is native UTF-32; both supported architectures are little-endian.
static_assert(sizeof(wchar_t) == 4 && std::endian::native == std::endian::little);
inline NSString* from_wide(const std::wstring& value)
{
    if (value.empty()) return @"";
    return [[NSString alloc] initWithBytes:value.data()
        length:value.size() * sizeof(wchar_t) encoding:NSUTF32LittleEndianStringEncoding];
}
inline NSString* from_utf8(const std::string& value)
{
    if (value.empty()) return @"";
    return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding];
}
inline std::optional<std::string> to_utf8(NSString* value)
{
    if (!value) return {};
    NSData* data = [value dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:NO];
    if (!data) return {};
    if (!data.length) return std::string{};
    return std::string(static_cast<const char*>(data.bytes), data.length);
}
inline std::optional<std::wstring> to_wide(NSString* value)
{
    if (!value) return {};
    NSData* data = [value dataUsingEncoding:NSUTF32LittleEndianStringEncoding allowLossyConversion:NO];
    if (!data || data.length % sizeof(wchar_t)) return {};
    std::wstring result(data.length / sizeof(wchar_t), L'\0');
    if (data.length) std::memcpy(result.data(), data.bytes, data.length);
    return result;
}
}
