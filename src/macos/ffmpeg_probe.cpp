// SPDX-License-Identifier: GPL-3.0-or-later
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
}
#include <iostream>
int main()
{
    bool device = av_hwdevice_find_type_by_name("videotoolbox") != AV_HWDEVICE_TYPE_NONE;
    bool h264 = avcodec_find_encoder_by_name("h264_videotoolbox") != nullptr;
    bool hevc = avcodec_find_encoder_by_name("hevc_videotoolbox") != nullptr;
    std::cout << "FFmpeg VideoToolbox device=" << device << " H264=" << h264 << " HEVC=" << hevc << '\n';
    return device && h264 ? 0 : 77; // Registration only; not a successful encode.
}
