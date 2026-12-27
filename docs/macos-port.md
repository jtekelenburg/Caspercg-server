# Native macOS port — milestone 8

Baseline: upstream CasparCG 2.6 Dev, 31b6ef7. Branch: feature/macos.
This is a development harness, **not** the playout server. The Apple build
selects a separate bootstrap and intentionally fails if
CASPARCG_MACOS_FULL_SERVER=ON. Linux and Windows continue down their existing
build paths. No upstream accelerator or hardware SDK implementation is replaced.

## Build / test (Xcode command line tools and CMake >= 3.28)

    cmake -S src -B build-macos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
    cmake --build build-macos
    ctest --test-dir build-macos -V

On Intel, select x86_64 and use native Intel dependencies. Universal builds
are not yet validated. Optional flags:
- CASPARCG_MACOS_VULKAN=ON: requires Vulkan headers and loader, queries the
  exact upstream feature gate. Install a compatible ICD separately: investigate
  KosmicKrisp on Apple Silicon and MoltenVK where applicable.
- CASPARCG_MACOS_FFMPEG=ON: pkg-config and libavcodec/libavutil; checks registration
  of VideoToolbox hardware context and encoder names, not actual encoding.
- CASPARCG_MACOS_DECKLINK_SDK=/path/to/mac-sdk/include: compile-only header check.
- CASPARCG_MACOS_CEF_SDK=/path/to/CEF: CEF 150 compile-only headers.
- CASPARCG_MACOS_NDI_RUNTIME=/absolute/path/libndi.dylib: runtime ABI symbol probe.
  Only use a trusted runtime. Existing NDI headers already select libndi.dylib
  on Apple; this step does not initialize, advertise, or transmit NDI.

Tests report Metal device absence or lack of suitable Vulkan device as SKIP (77);
GPU/codec performance and hardware availability cannot be inferred from a pass.

## Next milestones to enable the real server

1. Darwin OS library added and exercised by the native probe test target: Unicode
   filesystem lookup, path cleanup, monotonic frame pacing, thread names, best-effort
   QoS, and X11-free CLI hooks. Full server linkage and real-machine timing still
   need validation; Linux COM ABI and other Linux-specific assumptions remain.
2. Separate renderer-independent core from OpenGL 4.5, SFML diagnostics and screen
   code; integrate the Vulkan renderer only after its precise device features pass.
3. A headless Metal compute primitive now performs premultiplied BGRA8 alpha-over.
   Integrate it into a real image_mixer implementation:
   texture/upload ownership, pixel formats, color spaces, blending, synchronization,
   output readback, IOSurface/CVPixelBuffer integration, then parity tests.
4. AVFoundation producer with explicit permission UX; CoreAudio consumer with
   sample clock, bounded FIFO and device changes. Implement VideoToolbox
   frame import/export paths and actual codec integration.
5. DeckLink macOS COM-like interface and CFString ownership; vendor dispatch,
   scheduled capture/playback, genlock, VANC and 8/10-bit pixel paths.
6. NDI runtime loader and actual producer/consumer build after portable core.
   Validate four independent outputs using examples/ndi-four-outputs.config
   on a separate full server (works as a configuration example for Windows/Linux).
7. CEF macOS framework and helper bundle, sandbox, main run loop, off-screen
   rendering and shared-texture strategy; then signed packaging.
8. Full Windows/Linux regression builds and Mac hardware acceptance tests:
   verify frame timing, audio sync, device recovery and format parity.

## Darwin library

The macOS CMake target `casparcg_darwin_os` implements existing declarations in
`common/os/filesystem.h`, `common/os/thread.h`, `common/prec_timer.h` and
`shell/platform_specific.h`. It is linked to `macos_darwin_os_test`, not yet to
the full server. It depends on Foundation and pthreads, not X11, Boost or OpenGL.
The standalone timer test can also run on Linux or other C++20 POSIX hosts.
The timer uses steady_clock and sleeps until each period is reached, then rebases
to the observed time rather than issuing a catch-up burst. The smoke test checks
early-return behavior, not low-jitter/genlock performance. Thread priority is
best-effort QoS, not hard realtime. The CLI activity avoids App Nap but allows
idle system sleep, and never blocks on keypress.
Case-insensitive lookup preserves existing path semantics and declines ambiguous
case-folded matches on case-sensitive volumes. Empty paths are not resolved.

## Validation boundaries

Portable contract tests cover frame layout arithmetic and the Vulkan feature
gate. XML test checks configuration shape only. Native CI targets real
architecture-specific macOS runners and builds probes, not production server.
No vendor SDK is bundled, no hardware is opened by SDK header tests, and no
video is captured or transmitted by the probe executable.

## Metal alpha-over primitive and CI isolation

The CPU reference and Metal compute shader use identical rounded integer
premultiplied BGRA8 alpha-over math, accepting padded source rows and
returning tightly packed output. Inputs must be in the same color space;
there is no transfer-function conversion, HDR, effects, or
straight-alpha conversion. The GPU parity test processes four independent
synthetic frames (not NDI streams). The implementation is synchronous and
reuses a pipeline, command queue and three capacity-growing staging buffers
per compositor instance. Layer placement supports integer crop, clipped
position, nearest-neighbor scaling, clockwise quarter-turns and opacity.
The CPU reference uses the same integer mapping and blend math. Tests check
all four rotations and reuse across dimensions. This buffer-based correctness scaffold remains available beside the native
texture mixer below.
Each instance serializes calls; independent output channels may own separate
instances. The server image_mixer has not been wired to this implementation.

Native CI no longer installs Homebrew dependencies. Optional FFmpeg/Vulkan
probes run separately, with a 90-minute budget per architecture, so dependency
installation failure cannot fail the native workflow. The Vulkan loader alone
does not supply an ICD; absence of a compatible device remains a skip.

## Native VideoToolbox encoding test

The native target now directly exercises VTCompressionSession (no FFmpeg
dependency) with three synthetic 128x96 BGRA IOSurface-backed pixel buffers,
30 fps timestamps and compressed H.264/HEVC sample validation. Default mode
requests hardware acceleration but allows software; hardware-only tests
require and verify the actual hardware encoder property. An unavailable
encoder is a skip, never a pass. These are probes, not a complete file/stream muxer or server FFmpeg consumer integration.

    ./build-macos/macos/casparcg-macos-probe --videotoolbox h264 --hardware-only

Use the actual build output path if generated under a different directory.

## VideoToolbox decode and Metal interoperability

Round-trip mode retains the native compressed CMSampleBuffers, including
codec configuration and presentation timestamps, and feeds them directly
into VTDecompressionSession. It checks three decoded BGRA frames, timestamps,
dimensions and a tolerant synthetic color patch. Hardware-only mode requires
both encoder and decoder hardware. Metal mode imports a decoded pixel buffer
via CVMetalTextureCache and checks a GPU blit against its CPU-visible bytes;
the texture is not populated from a separate CPU upload. Readback is for
validation only. No container demux, audio, live NDI or production image mixer
integration is claimed.

    ./build-macos/macos/casparcg-macos-probe --videotoolbox-roundtrip h264 --hardware-only
    ./build-macos/macos/casparcg-macos-probe --videotoolbox-metal hevc

## IOSurface texture compositor and encoder handoff

A reusable Metal pixel-buffer mixer imports two premultiplied BGRA IOSurface
inputs and a distinct output as textures via CVMetalTextureCache. It uses the
same integer crop, scaling, rotation and alpha-over contract as the CPU reference.
No intermediate host upload or readback is used by compose(); it waits for GPU
completion before returning. Output aliasing and invalid dimensions are rejected.
The standalone texture test performs CPU/GPU pixel parity and alias testing.

The pipeline probe composites two synthetic sources directly into a BGRA buffer
from the VTCompressionSession pool, encodes that buffer, decodes the samples and
imports the decoded frame into Metal. The source generator uses CPU-filled buffers;
the compositor does not map its output before encoding. The codec may internally
convert or copy BGRA; no end-to-end zero-copy or realtime guarantee is implied.

    ./build-macos/macos/casparcg-macos-probe --metal-texture
    ./build-macos/macos/casparcg-macos-probe --videotoolbox-pipeline h264 --hardware-only

This remains a native harness: the existing CasparCG image_mixer and consumers
are not yet connected.

## Experimental upstream headless core build (master parity only)

The native probe build remains the default. Set CASPARCG_MACOS_CORE=ON to
build the actual upstream common, core and protocol CMake targets, with
Boost, TBB and SIMDe installed. The common library links the Darwin platform
implementations already built in the probe harness. The headless build
does not depend on GLEW, OpenGL or SFML; it reuses the existing disabled OSD
branch (diagnostic window unavailable). INFO SERVER preserves the master
timestamp and uptime formats without relying on unavailable libc++ chrono
formatting on the macOS deployment baseline.

    brew install boost tbb simde
    cmake -S src -B build-core -DCASPARCG_MACOS_CORE=ON -DCMAKE_PREFIX_PATH="$(brew --prefix)" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
    cmake --build build-core --target casparcg-macos-core-test
    ctest --test-dir build-core -R '^macos_upstream_core$' -V

The smoke test uses the real master video format repository, AMCP command
registry, tokenizer, VERSION and INFO SERVER handlers and AsyncEventServer
on an ephemeral localhost port. No new AMCP commands or broadcast features
are added. The test intentionally creates no video channels, media modules,
or externally accessible service. The production shell executable and
image mixer integration are still missing; CASPARCG_MACOS_FULL_SERVER
continues to reject configuration. Native compilation and execution are
pending the dedicated CI workflow.

## Master image_mixer interface bring-up

The optional upstream-core configuration now compiles an adapter implementing
the existing core::image_mixer / frame_factory / frame_visitor interfaces and
uses the existing core::mixer and color producer in a native CI test. A normal,
flat, progressive premultiplied BT.709 BGRA8 layer can use integer pixel fill
translation/scale and opacity; the adapter retains producer frame ownership
and returns host memory via the existing future/result contract. Nearest
neighbor sampling and 8-bit opacity quantization are temporary approximations.

The adapter rejects unported formats, interlacing, nonnormal blend modes,
key/mix, grading, cropping, rotation, perspective and fractional pixel
placement rather than silently ignoring them. The output has no native
core::texture object; the master ABI currently expects binding semantics
for OpenGL. This is not a full rendering backend, not zero-copy, and not
selected by the production accelerator or shell. The native test exercises
two existing color frames, their opacity and fill placement through the
real upstream mixer and verifies recovery after an unsupported operation.

    cmake --build build-core --target casparcg-macos-core-mixer-test
    ctest --test-dir build-core -R '^macos_upstream_mixer$' -V
