// SPDX-License-Identifier: GPL-3.0-or-later
#include "../port_contract.h"
using namespace caspar::macos;
static_assert(valid_bgra_layout(1920,1080,7680,8294400));
static_assert(valid_bgra_layout(2,2,16,32));
static_assert(!valid_bgra_layout(2,2,7,32));
static_assert(!valid_bgra_layout(2,2,16,31));
static_assert(!valid_bgra_layout(0,2,0,0));
static_assert(!valid_bgra_layout(std::numeric_limits<std::size_t>::max(),1,16,16));
static_assert(vulkan_requirements{true,true,true,true,true,true,true,true,true,true}.supported());
static_assert(!vulkan_requirements{true,true,true,true,true,true,true,true,false,true}.supported());
static_assert(!vulkan_requirements{true,true,true,true,true,true,true,true,true,false}.supported());
static_assert(!vulkan_requirements{true,true,true,true,true,true,false,true,true,true}.supported());
int main() { return 0; }
