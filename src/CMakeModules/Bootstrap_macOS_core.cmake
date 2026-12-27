# SPDX-License-Identifier: GPL-3.0-or-later
# Opt-in bring-up of the existing master core, not a replacement server.
find_package(Boost 1.83 CONFIG REQUIRED COMPONENTS thread filesystem log_setup log locale regex date_time coroutine)
find_package(TBB CONFIG REQUIRED)
find_package(Threads REQUIRED)
find_path(SIMDE_INCLUDE_DIR NAMES simde/x86/ssse3.h REQUIRED)
set(BOOST_INCLUDE_PATH "${Boost_INCLUDE_DIRS}")
include("${CMAKE_CURRENT_LIST_DIR}/CasparCG_Util.cmake")
find_package(Git QUIET)
set(CONFIG_VERSION_GIT_HASH "N/A")
if(DEFINED ENV{GIT_HASH} AND NOT "$ENV{GIT_HASH}" STREQUAL "")
    set(CONFIG_VERSION_GIT_HASH "$ENV{GIT_HASH}")
elseif(GIT_FOUND)
    execute_process(COMMAND "${GIT_EXECUTABLE}" rev-parse --verify --short HEAD
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/.." OUTPUT_VARIABLE CONFIG_VERSION_GIT_HASH
        OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET RESULT_VARIABLE git_status)
    if(NOT git_status EQUAL 0)
        set(CONFIG_VERSION_GIT_HASH "N/A")
    endif()
endif()
configure_file("${CMAKE_CURRENT_SOURCE_DIR}/version.tmpl" "${CMAKE_CURRENT_BINARY_DIR}/generated/version.h")
include_directories("${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/generated")
include_directories(SYSTEM "${SIMDE_INCLUDE_DIR}")
add_compile_definitions(CASPARCG_MACOS_HEADLESS_CORE USE_SIMDE UNICODE _UNICODE BOOST_ALL_DYN_LINK)
# Keep the upstream target names and source lists. No Linux graphics stack.
add_subdirectory(common)
add_subdirectory(core)
add_subdirectory(protocol)
add_executable(casparcg-macos-core-test macos/tests/upstream_core_test.cpp)
set_target_properties(casparcg-macos-core-test PROPERTIES CXX_STANDARD 20 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF)
target_link_libraries(casparcg-macos-core-test PRIVATE protocol core common TBB::tbb TBB::tbbmalloc Threads::Threads)
add_test(NAME macos_upstream_core COMMAND casparcg-macos-core-test)
set_tests_properties(macos_upstream_core PROPERTIES TIMEOUT 30)

# Keep the restricted adapter out of the production accelerator selection
# until the remaining upstream image_mixer operations are implemented.
add_library(casparcg_macos_core_mixer STATIC macos/core_metal_image_mixer.cpp)
set_target_properties(casparcg_macos_core_mixer PROPERTIES CXX_STANDARD 20 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF)
target_link_libraries(casparcg_macos_core_mixer PUBLIC core common casparcg_macos_native)
add_executable(casparcg-macos-core-mixer-test macos/tests/core_metal_mixer_test.cpp)
set_target_properties(casparcg-macos-core-mixer-test PROPERTIES CXX_STANDARD 20 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF)
target_link_libraries(casparcg-macos-core-mixer-test PRIVATE casparcg_macos_core_mixer)
add_test(NAME macos_upstream_mixer COMMAND casparcg-macos-core-mixer-test)
set_tests_properties(macos_upstream_mixer PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 77)
