// SPDX-License-Identifier: GPL-3.0-or-later
#include "core_metal_image_mixer.h"
#include "bgra_over.h"
#include <core/frame/frame_transform.h>
#include <core/frame/geometry.h>
#include <core/video_format.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <exception>
#include <stdexcept>
#include <utility>

namespace caspar::macos {
namespace {
using namespace core;
using result_type=std::tuple<array<const std::uint8_t>,std::shared_ptr<texture>>;
struct transform_state {
    double opacity=1.0;
    std::array<double,2> offset{0,0}, scale{1,1};
    int depth=0;
    bool supported=true;
};
// Deliberately explicit: the upstream image_transform equality is not used
// as a capability check. Do not silently discard unported grades or effects.
bool supported(const image_transform& t)
{
    const image_transform d;
    return std::isfinite(t.opacity) && t.opacity>=0 && t.opacity<=1 &&
        t.contrast==d.contrast && t.brightness==d.brightness && t.saturation==d.saturation &&
        t.anchor==d.anchor && t.angle==0 &&
        t.clip_translation==d.clip_translation && t.clip_scale==d.clip_scale &&
        t.crop.ul==d.crop.ul && t.crop.lr==d.crop.lr &&
        t.perspective.ul==d.perspective.ul && t.perspective.ur==d.perspective.ur &&
        t.perspective.ll==d.perspective.ll && t.perspective.lr==d.perspective.lr &&
        t.levels.min_input==d.levels.min_input && t.levels.max_input==d.levels.max_input &&
        t.levels.min_output==d.levels.min_output && t.levels.max_output==d.levels.max_output &&
        t.levels.gamma==d.levels.gamma && !t.chroma.enable && !t.chroma.show_mask &&
        !t.is_key && !t.invert && !t.is_mix && t.blend_mode==blend_mode::normal &&
        t.temperature==d.temperature && t.tint==d.tint && t.lift==d.lift &&
        t.midtone==d.midtone && t.gain==d.gain && t.hue_shift==d.hue_shift &&
        t.shadows==d.shadows && t.highlights==d.highlights &&
        t.split_shadow_color==d.split_shadow_color && t.split_highlight_color==d.split_highlight_color &&
        t.split_balance==d.split_balance && t.cdl_slope==d.cdl_slope &&
        t.cdl_offset==d.cdl_offset && t.cdl_power==d.cdl_power && t.cdl_saturation==d.cdl_saturation &&
        t.layer_depth>=0 && t.layer_depth<=1 &&
        std::isfinite(t.fill_translation[0]) && std::isfinite(t.fill_translation[1]) &&
        std::isfinite(t.fill_scale[0]) && std::isfinite(t.fill_scale[1]) &&
        t.fill_scale[0]>0 && t.fill_scale[1]>0;
}
bool is_bgra(const pixel_format_desc& desc)
{
    if(desc.format!=pixel_format::bgra || desc.is_straight_alpha || desc.planes.size()!=1 ||
        decode_color_space(desc)!=color_space::bt709) return false;
    const auto& p=desc.planes.front();
    return p.width>0 && p.height>0 && p.width<=16384 && p.height<=16384 &&
        p.depth==common::bit_depth::bit8 && p.stride==4 && p.linesize==p.width*4 &&
        p.size>=0 && static_cast<std::size_t>(p.size)==static_cast<std::size_t>(p.linesize)*p.height;
}
int pixel_coordinate(double value,int min,int max)
{
    if(!std::isfinite(value) || value<min || value>max ||
        std::abs(value-std::round(value))>1e-6)
        throw std::invalid_argument("Metal core adapter requires integer pixel placement");
    return static_cast<int>(std::round(value));
}
struct item { const_frame frame; transform_state state; };
}
struct core_metal_image_mixer::impl {
    metal_compositor gpu;
    std::vector<transform_state> stack{transform_state{}};
    std::vector<item> pending;
    bool invalid=false;
    double aspect=1.0;
};
core_metal_image_mixer::core_metal_image_mixer():state_(std::make_unique<impl>()) {}
core_metal_image_mixer::~core_metal_image_mixer()=default;
bool core_metal_image_mixer::available() const noexcept {return state_->gpu.available();}
void core_metal_image_mixer::push(const core::frame_transform& frame)
{
    auto& s=*state_;
    auto next=s.stack.back();
    const auto& t=frame.image_transform;
    next.supported=next.supported && supported(t);
    if(next.supported) {
        next.depth+=t.layer_depth;
        next.supported=next.depth<=1;
        next.opacity*=t.opacity;
        for(unsigned i=0;i<2;++i) {
            next.offset[i]+=next.scale[i]*t.fill_translation[i];
            next.scale[i]*=t.fill_scale[i];
        }
    }
    s.stack.push_back(next);
}
void core_metal_image_mixer::visit(const core::const_frame& frame)
{
    if(!frame) return;
    auto& s=*state_;
    // Owned const_frame copies retain the producer's host allocation.
    s.pending.push_back({frame,s.stack.back()});
}
void core_metal_image_mixer::pop()
{
    auto& s=*state_;
    if(s.stack.size()<=1){s.invalid=true;return;}
    s.stack.pop_back();
}
void core_metal_image_mixer::update_aspect_ratio(double ratio) {state_->aspect=ratio;}
std::future<result_type> core_metal_image_mixer::render(const core::video_format_desc& format,bool)
{
    auto& s=*state_;
    auto items=std::exchange(s.pending,std::vector<item>{});
    const bool invalid=std::exchange(s.invalid,false)||s.stack.size()!=1;
    s.stack.assign(1,transform_state{});
    std::promise<result_type> promise;
    auto future=promise.get_future();
    try {
        if(invalid) throw std::logic_error("unbalanced frame visitor");
        if(format.width<=0 || format.height<=0 || format.width>16384 || format.height>16384 ||
           format.field_count!=1 || !std::isfinite(s.aspect) || s.aspect<=0)
            throw std::invalid_argument("Metal core adapter requires progressive video");
        const auto w=static_cast<std::size_t>(format.width), h=static_cast<std::size_t>(format.height);
        auto canvas=std::vector<std::uint8_t>(w*h*4,0);
        for(const auto& item:items) {
            const auto& t=item.state;
            const auto& frame=item.frame;
            const auto& desc=frame.pixel_format_desc();
            const auto geometry=core::frame_geometry::get_default();
            if(!t.supported || !is_bgra(desc) || frame.geometry().mode()!=geometry.mode() ||
               frame.geometry().type()!=geometry.type() || frame.geometry().data()!=geometry.data())
                throw std::invalid_argument("unsupported master mixer operation in macOS bring-up");
            const auto& p=desc.planes.front();
            const auto& source=frame.image_data(0);
            if(!source.data() || source.size()<static_cast<std::size_t>(p.size))
                throw std::invalid_argument("host BGRA frame unavailable");
            const auto dx=pixel_coordinate(t.offset[0]*w,-32768,32768);
            const auto dy=pixel_coordinate(t.offset[1]*h,-32768,32768);
            const auto tw=pixel_coordinate(t.scale[0]*w,1,16384);
            const auto th=pixel_coordinate(t.scale[1]*h,1,16384);
            const auto opacity=static_cast<std::uint32_t>(std::lround(t.opacity*255));
            bgra_view fg{static_cast<std::size_t>(p.width),static_cast<std::size_t>(p.height),
                         static_cast<std::size_t>(p.linesize),{source.data(),source.size()}};
            bgra_view bg{w,h,w*4,canvas};
            auto out=s.gpu.composite(fg,bg,{0,0,static_cast<std::uint32_t>(p.width),
                static_cast<std::uint32_t>(p.height),dx,dy,static_cast<std::uint32_t>(tw),
                static_cast<std::uint32_t>(th),opacity,0});
            if(!out) throw std::runtime_error("Metal device unavailable");
            canvas=std::move(*out);
        }
        auto owner=std::make_shared<std::vector<std::uint8_t>>(std::move(canvas));
        // Host output only. The upstream core texture ABI is OpenGL-oriented.
        promise.set_value(result_type{array<const std::uint8_t>(owner->data(),owner->size(),owner),nullptr});
    } catch (...) {promise.set_exception(std::current_exception());}
    return future;
}
core::mutable_frame core_metal_image_mixer::create_frame(const void* tag,const core::pixel_format_desc& desc)
{
    return create_frame(tag,desc,common::bit_depth::bit8);
}
core::mutable_frame core_metal_image_mixer::create_frame(const void* tag,const core::pixel_format_desc& desc,common::bit_depth depth)
{
    if(depth!=common::bit_depth::bit8 || !is_bgra(desc))
        throw std::invalid_argument("Metal core adapter supports premultiplied BT.709 BGRA8 only");
    std::vector<array<std::uint8_t>> planes;
    planes.emplace_back(static_cast<std::size_t>(desc.planes.front().size));
    return core::mutable_frame(tag,std::move(planes),array<std::int32_t>{},desc);
}
common::bit_depth core_metal_image_mixer::depth() const {return common::bit_depth::bit8;}
}
