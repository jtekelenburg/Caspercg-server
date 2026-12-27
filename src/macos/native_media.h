// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
namespace caspar::macos {
int media_probe(); // Enumerates only; does not start streams or request camera access.
int videotoolbox_encode_probe(bool hevc, bool hardware_only, bool roundtrip=false, bool metal_interop=false, bool gpu_input=false);
int metal_texture_probe();
int metal_probe(); // 77 = no GPU, 1 = command failed, 0 = buffer round trip verified.
}
