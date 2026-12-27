// SPDX-License-Identifier: GPL-3.0-or-later
#include "native_media.h"
#include <dlfcn.h>
#include <iostream>
#include <string_view>

int main(int argc, char** argv)
{
    if (argc == 2 && std::string_view(argv[1]) == "--media") return caspar::macos::media_probe();
    if (argc == 2 && std::string_view(argv[1]) == "--metal") return caspar::macos::metal_probe();
    if (argc == 2 && std::string_view(argv[1]) == "--metal-texture") return caspar::macos::metal_texture_probe();
    if (argc == 3 || argc == 4) {
        const std::string_view mode=argv[1];
        if (mode == "--videotoolbox" || mode == "--videotoolbox-roundtrip" || mode == "--videotoolbox-metal" || mode == "--videotoolbox-pipeline") {
            const std::string_view codec=argv[2];
            if ((codec!="h264" && codec!="hevc") ||
                (argc==4 && std::string_view(argv[3])!="--hardware-only")) return 2;
            return caspar::macos::videotoolbox_encode_probe(codec=="hevc",argc==4,mode!="--videotoolbox",mode=="--videotoolbox-metal" || mode=="--videotoolbox-pipeline",mode=="--videotoolbox-pipeline");
        }
    }
    if (argc == 3 && std::string_view(argv[1]) == "--ndi") {
        if (argv[2][0] != '/') {
            std::cerr << "Supply an absolute path to the trusted NDI runtime\n";
            return 2;
        }
        void* handle = dlopen(argv[2], RTLD_LOCAL | RTLD_NOW);
        if (!handle) { std::cerr << dlerror() << '\n'; return 1; }
        bool found = dlsym(handle, "NDIlib_v6_load") != nullptr;
        dlclose(handle);
        std::cout << "NDI v6 entry point present=" << found << '\n';
        return found ? 0 : 1;
    }
    std::cerr << "Usage: casparcg-macos-probe --media | --metal | --metal-texture | --videotoolbox|--videotoolbox-roundtrip|--videotoolbox-metal|--videotoolbox-pipeline h264|hevc [--hardware-only] | --ndi /path/libndi.dylib\n";
    return 2;
}
