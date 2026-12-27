// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <core/mixer/image/image_mixer.h>
#include <memory>
#include <tuple>
namespace caspar::macos {
// First master-compatible interface adapter. Only progressive, normal
// premultiplied BGRA8 host frames with flat rectangular transforms are accepted.
class core_metal_image_mixer final : public core::image_mixer {
public:
    core_metal_image_mixer();
    ~core_metal_image_mixer() override;
    bool available() const noexcept;
    void push(const core::frame_transform&) override;
    void visit(const core::const_frame&) override;
    void pop() override;
    void update_aspect_ratio(double) override;
    std::future<std::tuple<array<const std::uint8_t>,std::shared_ptr<core::texture>>>
        render(const core::video_format_desc&,bool need_host_frame) override;
    core::mutable_frame create_frame(const void*,const core::pixel_format_desc&) override;
    core::mutable_frame create_frame(const void*,const core::pixel_format_desc&,common::bit_depth) override;
    common::bit_depth depth() const override;
private:
    struct impl;
    std::unique_ptr<impl> state_;
};
}
