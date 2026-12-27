# SPDX-License-Identifier: GPL-3.0-or-later
from pathlib import Path
import xml.etree.ElementTree as ET
config = Path(__file__).resolve().parents[3] / "examples" / "ndi-four-outputs.config"
root = ET.parse(config).getroot()
channels = root.findall("./channels/channel")
assert len(channels) == 4
assert all(c.findtext("color-depth") == "8" and c.findtext("video-mode") == "1080p5994" for c in channels)
assert [c.findtext("./consumers/ndi/name") for c in channels] == [f"Program {i}" for i in range(1, 5)]
assert root.findtext("./controllers/tcp/protocol") == "AMCP"
print("Four independent eight-bit NDI channel configurations validated")
