# SPDX-License-Identifier: GPL-3.0-or-later
cmake_minimum_required(VERSION 3.28)
option(CASPARCG_MACOS_FULL_SERVER "Build complete native server (not yet available)" OFF)
if(CASPARCG_MACOS_FULL_SERVER)
    message(FATAL_ERROR "Full macOS server is not ported yet; see docs/macos-port.md")
endif()
enable_testing()
message(STATUS "macOS milestone: API probes only, not a CasparCG playout server")
add_subdirectory(macos)
