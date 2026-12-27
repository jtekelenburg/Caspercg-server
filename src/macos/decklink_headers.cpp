// SPDX-License-Identifier: GPL-3.0-or-later
#include <DeckLinkAPI.h>
#include <CoreFoundation/CoreFoundation.h>
#include <type_traits>
// Compile-only check of the vendor's macOS ABI. No card is opened.
static_assert(std::is_pointer_v<decltype(&CreateDeckLinkIteratorInstance)>);
static_assert(std::is_class_v<IDeckLinkInput>);
static_assert(std::is_class_v<IDeckLinkOutput>);
