// SPDX-License-Identifier: GPL-3.0-or-later
#include "../core_metal_image_mixer.h"
#include <common/diagnostics/graph.h>
#include <core/frame/draw_frame.h>
#include <core/frame/frame_transform.h>
#include <core/mixer/mixer.h>
#include <core/producer/color/color_producer.h>
#include <core/video_format.h>
#include <array>
#include <iostream>
#include <stdexcept>

int main()
{
    using namespace caspar;
    try {
        auto adapter=std::make_shared<macos::core_metal_image_mixer>();
        if(!adapter->available()) return 77;
        auto factory=spl::make_shared_ptr<core::frame_factory>(adapter);
        const core::video_format_desc format(core::video_format::custom,1,8,4,8,4,60000,1000,L"test",{800});
        int blue_tag=0, red_tag=1;
        auto blue=core::create_color_frame(&blue_tag,factory,0xff0000ffu);
        auto red=core::create_color_frame(&red_tag,factory,0xffff0000u);
        red.transform().image_transform.opacity=0.5;
        red.transform().image_transform.fill_translation={0.5,0};
        red.transform().image_transform.fill_scale={0.5,1};
        core::mixer mixer(1,spl::make_shared<diagnostics::graph>(),
                          spl::make_shared_ptr<core::image_mixer>(adapter));
        // Match the upstream mixer's one-frame progressive queue delay.
        if(mixer({blue,red},format,800,true)) return 1;
        auto output=mixer({blue,red},format,800,true);
        if(!output || output.image_data(0).size()!=8*4*4 || output.texture()) return 2;
        const auto* pixels=output.image_data(0).data();
        for(unsigned y=0;y<4;++y) for(unsigned x=0;x<8;++x) {
            const std::array<std::uint8_t,4> expected=x<4?
                std::array<std::uint8_t,4>{255,0,0,255}:std::array<std::uint8_t,4>{127,0,128,255};
            for(unsigned c=0;c<4;++c) if(pixels[(y*8+x)*4+c]!=expected[c]) return 3;
        }
        auto unsupported=blue;
        unsupported.transform().image_transform.brightness=0.25;
        unsupported.accept(*adapter);
        try { (void)adapter->render(format,true).get(); return 4; }
        catch(const std::invalid_argument&) {}
        // Rejected operations must not poison later valid frames.
        blue.accept(*adapter);
        auto result=adapter->render(format,true).get();
        const auto& data=std::get<0>(result);
        if(data.size()!=8*4*4 || data.data()[0]!=255 || data.data()[3]!=255) return 5;
        std::cout<<"Upstream color producer -> draw_frame -> core mixer -> Metal BGRA host output OK\n";
        return 0;
    } catch(const std::exception& e){std::cerr<<e.what()<<'\n'; return 1;}
}
