// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
namespace caspar::macos {
int media_probe(); // Enumerates only; does not start streams or request camera access.
int metal_probe(); // 77 = no GPU, 1 = command failed, 0 = buffer round trip verified.
}
