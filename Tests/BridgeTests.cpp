#include "../Sources/Audio/Bridge.h"
#include "../Sources/Audio/Transport.hpp"
#include <memory>
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>

namespace {
constexpr unsigned FRAMES = 480;
constexpr double RATE = 48000;
using Block = std::array<float, FRAMES * 2>;

/** Present a stereo block to the same callback that receives Core Audio input. */
void capture(Bridge *bridge, Block &samples) {
    AudioBufferList list{1, {{2, sizeof(samples), samples.data()}}};
    bridgeCapture(0, nullptr, &list, nullptr, nullptr, nullptr, bridge);
}

/** Render a complete block with a nonzero sentinel to catch unwritten output. */
Block render(Bridge *bridge) {
    Block samples;
    samples.fill(42);
    AudioBufferList list{1, {{2, sizeof(samples), samples.data()}}};
    bridgeRender(bridge, nullptr, nullptr, 0, FRAMES, &list);
    return samples;
}
}

int main() {
    auto bridge = bridgeCreate();
    Block beforeConnection{};
    beforeConnection.fill(0.75f);
    capture(bridge, beforeConnection);
    auto waiting = bridgeRead(bridge);
    assert(!waiting.captured && !waiting.rendered && !waiting.overruns);
    puts("PASS discard tap input before the first output connects");

    bridgeConfigure(bridge, RATE, RATE, FRAMES);
    constexpr unsigned WINDOW_FRAMES = RATE * 700 / 1000;
    bridgeSetWindow(bridge, WINDOW_FRAMES);
    Block tone{};
    Block silence{};
    for (unsigned i = 0; i < FRAMES; ++i) {
        tone[2 * i] = 0.5 * sin(2 * M_PI * i / 48);
        tone[2 * i + 1] = -tone[2 * i] / 2;
    }

    assert(render(bridge) == silence);
    for (unsigned i = 0; i < 3; ++i) {
        capture(bridge, tone);
    }

    for (int i = 0; i < 1000; ++i) {
        capture(bridge, tone);
        assert(render(bridge) == tone);
    }

    bridgeStats(bridge); // Watchdog polling must preserve peaks until the next display frame.
    auto levels = bridgeRead(bridge);
    assert(levels.rendered == 1000 * FRAMES && !levels.underruns && !levels.overruns);
    assert(fabs(20 * log10(levels.peak[0]) + 6.0206) < 0.001);
    assert(fabs(20 * log10(levels.rms[0]) + 9.0309) < 0.001);
    assert(levels.peak[1] == 0.25 && bridgeRead(bridge).peak[0] == 0);
    puts("PASS stereo, 1000 blocks, wraparound, peak -6.02, RMS -9.03 dBFS");

    bridgeVolume(bridge, 0.25f);
    capture(bridge, tone);
    auto reduced = render(bridge);
    assert(reduced[24] > tone[24] * 0.9f);
    assert(reduced[600] == tone[600] * 0.25f);
    bridgeVolume(bridge, 0);
    capture(bridge, tone);
    render(bridge);
    capture(bridge, tone);
    assert(render(bridge) == silence);
    levels = bridgeRead(bridge);
    assert(levels.peak[0] == 0.5 && fabs(20 * log10(levels.rms[0]) + 9.0309) < 0.001);
    bridgeVolume(bridge, 2);
    capture(bridge, tone);
    render(bridge);
    levels = bridgeRead(bridge);
    puts("PASS smooth software attenuation, mute, pre-volume meters and unity ceiling");

    // Render the last three queued tones while queuing silence for the first block after reset.
    for (int i = 0; i < 3; ++i) {
        capture(bridge, silence);
        assert(render(bridge) == tone);
    }

    bridgeResetMeters(bridge);
    auto pending = bridgeRead(bridge);
    assert(pending.peak[0] == 0 && pending.rms[0] == 0 && pending.rms[1] == 0);
    assert(pending.rendered == levels.rendered + 3 * FRAMES);
    capture(bridge, silence);
    assert(render(bridge) == silence);
    auto reset = bridgeRead(bridge);
    assert(!reset.underruns && reset.rendered == pending.rendered + FRAMES);
    assert(reset.rms[0] == 0 && reset.rms[1] == 0 && reset.peak[0] == 0 && reset.peak[1] == 0);
    puts("PASS meter reset discards prior samples without interrupting playback");

    Block transient{};
    transient[1] = 1;
    capture(bridge, transient);
    for (unsigned i = 0; i < 3; ++i) {
        assert(render(bridge) == silence);
        capture(bridge, silence);
    }

    assert(render(bridge) == transient);
    for (unsigned i = 1; i < WINDOW_FRAMES / FRAMES; ++i) {
        capture(bridge, silence);
        assert(render(bridge) == silence);
    }

    assert(fabs(bridgeRead(bridge).rms[1] - sqrt(1.0 / WINDOW_FRAMES)) < 0.000001);
    capture(bridge, silence);
    assert(render(bridge) == silence && bridgeRead(bridge).rms[1] == 0);
    puts("PASS transient expires after 700 ms at 48 kHz");

    bridgeSuspend(bridge);
    auto before = bridgeRead(bridge);
    for (int i = 0; i < 200; ++i) {
        capture(bridge, tone);
    }
    assert(bridgeRead(bridge).captured == before.captured);
    bridgeConfigure(bridge, RATE, RATE, FRAMES);
    for (int i = 0; i < 6; ++i) {
        capture(bridge, silence);
        assert(render(bridge) == silence);
    }

    for (int i = 0; i < 6; ++i) {
        assert(render(bridge) == silence);
    }
    assert(bridgeRead(bridge).underruns == 1);
    puts("PASS disconnect, discard, reconnect to silence, underrun");

    bridgeConfigure(bridge, RATE, RATE, FRAMES);
    bridgeSetWindow(bridge, FRAMES);
    Block impulse{};
    impulse[0] = 1;
    capture(bridge, impulse);
    for (int i = 0; i < 4; ++i) {
        capture(bridge, silence);
    }
    assert(render(bridge) == impulse);
    auto pulse = bridgeRead(bridge);
    assert(pulse.rms[1] == 0 && fabs(pulse.rms[0] - sqrt(1.0 / FRAMES)) < 0.00001);
    assert(render(bridge) == silence && bridgeRead(bridge).rms[0] == 0);
    for (int i = 0; i < 200; ++i) {
        capture(bridge, tone);
    }
    assert(bridgeRead(bridge).overruns > 0);
    auto recovered = render(bridge);
    assert(*std::max_element(recovered.begin(), recovered.end()) == 0.5);
    for (unsigned i = 0; i < FRAMES; ++i) {
        assert(recovered[2 * i + 1] == -recovered[2 * i] / 2);
    }
    puts("PASS left impulse, RMS window, overflow recovery");
    auto link = std::make_unique<mymacrack::Transport>();
    bridgeConnect(bridge, link.get());
    bridgeDevice(bridge, 41);
    bridgeConfigure(bridge, RATE, RATE, FRAMES);
    for (int i = 0; i < 5; ++i) {
        capture(bridge, tone);
    }

    link->approvedOutput = 41;
    auto stale = link->output.reserve();
    stale->route = link->route.load();
    stale->number = 0;
    stale->rate = RATE;
    stale->frames = FRAMES;
    std::fill_n(stale->samples, FRAMES * 2, 1.f);
    link->output.publish();
    link->route.fetch_add(1);
    assert(render(bridge) == silence);
    assert(render(bridge) == silence);
    auto fresh = link->output.reserve();
    fresh->route = link->route.load();
    fresh->number = 0;
    fresh->rate = RATE;
    fresh->frames = FRAMES;
    std::fill_n(fresh->samples, FRAMES * 2, 0.5f);
    link->output.publish();
    auto fade = render(bridge);
    assert(fade[0] > 0 && fade[0] < 0.01 && std::abs(fade[238] - 0.25f) < 0.001);
    assert(fade.back() == 0.5f);
    puts("PASS stale output rejected, fade begins on first fresh block and reaches unity at 5 ms");
    bridgeDestroy(bridge);

    bridge = bridgeCreate();
    bridgeConfigure(bridge, RATE, RATE, FRAMES);
    Block quiet{};
    quiet.fill(0.0009f);
    capture(bridge, quiet);
    assert(!bridgeStats(bridge).inputActivity);
    Block activity{};
    activity[1] = -0.001f;
    capture(bridge, activity);
    assert(bridgeStats(bridge).inputActivity == 1);
    capture(bridge, silence);
    assert(bridgeStats(bridge).inputActivity == 1);
    puts("PASS pre-effect stereo input activity threshold");
    bridgeDestroy(bridge);
}
