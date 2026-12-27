// SPDX-License-Identifier: GPL-3.0-or-later
#include "include/cef_version.h"
#include "include/cef_app.h"
#include "include/cef_render_handler.h"
#include <type_traits>
// Header/API check only; no browser helper or framework initialization.
static_assert(CEF_VERSION_MAJOR == 150, "Match the upstream CEF major");
static_assert(std::is_class_v<CefApp>);
static_assert(std::is_class_v<CefRenderHandler>);
