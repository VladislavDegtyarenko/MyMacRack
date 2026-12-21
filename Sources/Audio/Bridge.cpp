#include "Bridge.h"
#include "Transport.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>

namespace {
constexpr unsigned CAPACITY = 65536;
constexpr uint64_t PAUSED = uint64_t{1} << 63;
constexpr unsigned MAX_WINDOW = 960000;
constexpr float ACTIVE_INPUT_PEAK = 0.001f; // -60 dBFS before effects or volume.
static_assert(std::atomic<uint64_t>::is_always_lock_free && std::atomic<float>::is_always_lock_free);

struct Stereo {
    float samples[2];
};

/** The renderer keeps the latest window. The control queue owns a published copy until it finishes reading. */
struct SpectrumCapture {
    Stereo history[SPECTRUM_FRAMES]{}, snapshot[SPECTRUM_FRAMES]{};
    std::atomic<uint64_t> request{0};
    std::atomic<bool> ready{false};
    uint64_t activeRequest = 0, snapshotRequest = 0;
    unsigned cursor = 0, filled = 0;

    void clearHistory() {
        cursor = filled = 0;
    }

    void write(const float *samples, unsigned frames) {
        uint64_t current = request.load(std::memory_order_relaxed);
        unsigned size = uint32_t(current);
        if (!size) {
            return;
        }

        if (activeRequest != current) {
            activeRequest = current;
            clearHistory();
        }

        unsigned count = std::min(frames, size);
        unsigned first = std::min(count, size - cursor);
        samples += 2 * (frames - count);
        memcpy(history + cursor, samples, first * sizeof(Stereo));
        memcpy(history, samples + first * 2, (count - first) * sizeof(Stereo));
        cursor = (cursor + count) % size;
        filled = std::min(filled + count, size);

        if (filled == size && !ready.load(std::memory_order_acquire)) {
            memcpy(snapshot, history + cursor, (size - cursor) * sizeof(Stereo));
            memcpy(snapshot + size - cursor, history, cursor * sizeof(Stereo));
            snapshotRequest = current;
            ready.store(true, std::memory_order_release);
        }
    }

    bool read(float *samples, unsigned frames) {
        if (!ready.load(std::memory_order_acquire)) {
            return false;
        }

        uint64_t current = request.load(std::memory_order_relaxed);
        bool matches = snapshotRequest == current && frames == uint32_t(current);
        if (matches && samples) {
            memcpy(samples, snapshot, frames * sizeof(Stereo));
            for (unsigned index = 0; index < frames * 2; ++index) {
                float value = samples[index];
                samples[index] = std::isfinite(value) ? std::clamp(value, -32.f, 32.f) : 0;
            }
        }

        ready.store(false, std::memory_order_release);
        return matches;
    }
};

struct Channel {
    float squares[MAX_WINDOW]{};
    unsigned cursor = 0;
    unsigned filled = 0;
    double sum = 0;
    std::atomic<float> peak{0};
    std::atomic<float> rms{0};

    /** Updates an exact rolling RMS in constant time without touching the UI. */
    void measure(float sample, unsigned window) {
        float square = sample * sample;
        sum += double(square) - (filled < window ? 0 : squares[cursor]);
        squares[cursor] = square;
        cursor = (cursor + 1) % window;
        filled = std::min(filled + 1, window);
    }

    /** Publishes a peak that the UI can consume once per refresh. */
    void publish(float blockPeak) {
        float previous = peak.load();
        while (previous < blockPeak && !peak.compare_exchange_weak(previous, blockPeak)) {}
        rms.store(std::sqrt(std::max(0.0, sum) / filled));
    }
};
}

struct Bridge {
    Stereo audio[CAPACITY]{};
    std::atomic<uint64_t> written{PAUSED}, consumed{0}, rendered{0}, underruns{0}, overruns{0};
    std::atomic<uint64_t> captured{0};
    std::atomic<uint64_t> inputActivity{0};
    std::atomic<bool> invalidLayout{false};
    std::atomic<uint64_t> requestedWindow{1};
    std::atomic<bool> resetPending{false};
    std::atomic<bool> meterEnabled{true};
    Channel channels[2];
    SpectrumCapture spectrum;
    unsigned window = 0;
    unsigned headroom = 0;
    double ratio = 1;
    double phase = 0;
    bool primed = false;
    mymacrack::Transport *link = nullptr;
    uint64_t sequence = 0;
    uint64_t audibleRoute = 0;
    uint32_t device = 0;
    double rate = 0;
    float gain = 1;
    float volume = 1;
    std::atomic<float> targetVolume{1};
    std::atomic<bool> fading{false};

    /** Invalidate the history in constant time. The next block starts a fresh window. */
    void clearMeters() {
        window = 0;
        for (auto &channel : channels) {
            channel.peak.store(0);
            channel.rms.store(0);
        }

        resetPending.store(false);
    }
};

/** Set the physical destination while its callback is stopped. */
void bridgeDevice(Bridge *bridge, uint32_t device) {
    bridge->device = device;
}

void bridgeConnect(Bridge *bridge, void *memory) {
    bridge->link = static_cast<mymacrack::Transport *>(memory);
}

/** Publish a bounded post-meter gain without blocking the render thread. */
void bridgeVolume(Bridge *bridge, float value) {
    bridge->targetVolume.store(std::isfinite(value) ? std::clamp(value, 0.f, 1.f) : 0.f);
}

void bridgeFadeOut(Bridge *bridge) {
    bridge->fading.store(true);
}

Bridge *bridgeCreate() { return new Bridge(); }
void bridgeDestroy(Bridge *bridge) { delete bridge; }

/** Invalidate in-flight writes and stop accepting blocks while the output is missing. */
void bridgeSuspend(Bridge *bridge) {
    bridge->written.fetch_or(PAUSED);
}

/** Called only with the output stopped. Discard everything from the previous route. */
void bridgeConfigure(Bridge *bridge, double inputRate, double outputRate, unsigned blockSize) {
    bridge->invalidLayout.store(false);
    bridge->rate = outputRate;
    bridge->volume = bridge->targetVolume.load();
    bridge->sequence = 0;
    bridge->fading.store(false);
    if (bridge->link) {
        bridge->link->route.fetch_add(1);
        bridge->gain = 0;
    }
    // Advance a full ring so an old producer cannot publish across a reconnect.
    uint64_t start = (bridge->written.load() & ~PAUSED) + CAPACITY;
    bridge->consumed.store(start);
    bridge->written.store(start);
    bridge->ratio = inputRate / outputRate;
    bridge->headroom = std::clamp(blockSize * 2, 256u, CAPACITY / 4);
    bridge->phase = 0;
    bridge->primed = false;
    bridge->clearMeters();
    bridge->spectrum.clearHistory();
    bridge->spectrum.ready.store(false, std::memory_order_relaxed);
}

void bridgeSetMeterEnabled(Bridge *bridge, bool enabled) {
    bridge->meterEnabled.store(enabled);
    bridgeResetMeters(bridge);
}

/** Publish generation and window length together. Reject stale windows even after a quick off/on. */
void bridgeSetSpectrumFrames(Bridge *bridge, unsigned frames) {
    auto &request = bridge->spectrum.request;
    uint64_t current = request.load(std::memory_order_relaxed);
    if (frames > SPECTRUM_FRAMES) {
        frames = 0;
    }

    if (uint32_t(current) != frames) {
        uint64_t generation = (current >> 32) + 1;
        request.store((generation << 32) | frames, std::memory_order_relaxed);
    }
}

bool bridgeReadSpectrum(Bridge *bridge, float *interleaved, unsigned frames) {
    return bridge->spectrum.read(interleaved, frames);
}

void bridgeSetWindow(Bridge *bridge, unsigned frames) {
    bridge->requestedWindow.store(std::clamp(frames, 1u, MAX_WINDOW));
}

/** Only the render thread may discard an active rolling window. */
void bridgeResetMeters(Bridge *bridge) {
    bridge->resetPending.store(true);
}

Levels bridgeRead(Bridge *bridge) {
    Levels levels = bridgeStats(bridge);
    // Reads and reset requests share one control queue. Wait for the renderer to clear both channels.
    if (!bridge->resetPending.load()) {
        for (int i = 0; i < 2; ++i) {
            levels.peak[i] = bridge->channels[i].peak.exchange(0);
            levels.rms[i] = bridge->channels[i].rms.load();
        }
    }

    return levels;
}

/** Check stream health without consuming the peaks accumulated between display frames. */
Levels bridgeStats(Bridge *bridge) {
    Levels levels{};
    levels.captured = bridge->captured.load();
    levels.inputActivity = bridge->inputActivity.load(std::memory_order_relaxed);
    levels.rendered = bridge->rendered.load();
    levels.underruns = bridge->underruns.load();
    levels.overruns = bridge->overruns.load();
    levels.misses = bridge->link ? bridge->link->misses.load() : 0;
    levels.invalidLayout = bridge->invalidLayout.load();
    return levels;
}

/** The tap is the sole producer. Only accept stereo Float32 packed or split across two buffers. */
OSStatus bridgeCapture(AudioObjectID, const AudioTimeStamp *, const AudioBufferList *input, const AudioTimeStamp *,
                       AudioBufferList *, const AudioTimeStamp *, void *context) {
    auto &bridge = *static_cast<Bridge *>(context);
    uint64_t position = bridge.written.load(std::memory_order_acquire);
    if ((position & PAUSED) || !input || input->mNumberBuffers == 0) {
        return noErr;
    }

    auto &left = input->mBuffers[0];
    bool split = input->mNumberBuffers == 2;
    auto &right = input->mBuffers[split ? 1 : 0];
    if (input->mNumberBuffers > 2 || left.mNumberChannels != (split ? 1 : 2) ||
        (split && right.mNumberChannels != 1) || left.mDataByteSize != right.mDataByteSize) {
        bridge.invalidLayout.store(true);
        return noErr;
    }

    unsigned stride = left.mNumberChannels;
    unsigned count = left.mDataByteSize / (sizeof(float) * stride);
    auto l = static_cast<const float *>(left.mData);
    auto r = static_cast<const float *>(right.mData);
    if (position + count - bridge.consumed.load(std::memory_order_acquire) > CAPACITY) {
        bridge.overruns.fetch_add(1);
        return noErr;
    }

    bool active = false;
    for (unsigned i = 0; i < count; ++i) {
        float leftSample = l ? l[stride * i] : 0;
        float rightSample = r ? r[stride * i + stride - 1] : 0;
        bridge.audio[(position + i) % CAPACITY] = {{leftSample, rightSample}};
        active = active || std::abs(leftSample) >= ACTIVE_INPUT_PEAK || std::abs(rightSample) >= ACTIVE_INPUT_PEAK;
    }
    if (bridge.written.compare_exchange_strong(position, position + count, std::memory_order_release)) {
        bridge.captured.fetch_add(count);
        if (active) {
            bridge.inputActivity.fetch_add(1, std::memory_order_relaxed);
        }
    }
    return noErr;
}

/** The output never waits for the tap. A missing block yields silence and fresh priming. */
OSStatus bridgeRender(void *context, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32 frames,
                      AudioBufferList *output) {
    auto &bridge = *static_cast<Bridge *>(context);
    if (!output || !frames) {
        return noErr;
    }

    for (unsigned i = 0; i < output->mNumberBuffers; ++i) {
        auto &buffer = output->mBuffers[i];
        if (buffer.mData) {
            memset(buffer.mData, 0, buffer.mDataByteSize);
        }
    }

    if (output->mNumberBuffers != 1) {
        bridge.invalidLayout.store(true);
        return noErr;
    }

    auto &buffer = output->mBuffers[0];
    if (buffer.mNumberChannels != 2 || !buffer.mData ||
        buffer.mDataByteSize < frames * sizeof(Stereo)) {
        bridge.invalidLayout.store(true);
        return noErr;
    }

    if (bridge.resetPending.load()) {
        bridge.clearMeters();
    }

    auto destination = static_cast<float *>(buffer.mData);
    uint64_t position = bridge.consumed.load(std::memory_order_relaxed);
    uint64_t end = bridge.written.load(std::memory_order_acquire);
    if (end & PAUSED) {
        return noErr;
    }

    uint64_t available = end - position;
    double step = bridge.ratio;
    unsigned required = unsigned(std::ceil(frames * step)) + 2;
    if (!bridge.primed && available < bridge.headroom + required) {
        return noErr;
    }

    // Leave equal clocks bit-transparent. Only correct persistent queue drift near its limits.
    if (available > bridge.headroom * 3 + required) {
        position = end - bridge.headroom - required;
        available = end - position;
        bridge.phase = 0;
        bridge.spectrum.clearHistory();
        bridge.overruns.fetch_add(1);
    }

    if (available > bridge.headroom * 2 + required) {
        step *= 1.0005;
    } else if (available < bridge.headroom / 2 + required) {
        step *= 0.9995;
    }

    if (available < std::ceil(frames * step + bridge.phase) + 1) {
        if (bridge.link) {
            bridge.link->route.fetch_add(1);
            bridge.sequence = 0;
        }

        bridge.underruns.fetch_add(1);
        bridge.primed = false;
        bridge.consumed.store(end);
        bridge.phase = 0;
        bridge.window = 0;
        bridge.spectrum.clearHistory();
        for (auto &channel : bridge.channels) {
            channel.rms.store(0);
        }
        return noErr;
    }

    bridge.primed = true;
    unsigned window = bridge.requestedWindow.load();
    if (bridge.window != window) {
        bridge.window = window;
        for (auto &channel : bridge.channels) {
            channel.cursor = channel.filled = 0;
            channel.sum = 0;
        }
    }

    float peaks[2]{};
    double phase = bridge.phase;
    for (unsigned i = 0; i < frames; ++i) {
        uint64_t index = position + uint64_t(phase);
        auto &first = bridge.audio[index % CAPACITY];
        auto &next = bridge.audio[(index + 1) % CAPACITY];
        float fraction = phase - std::floor(phase);
        for (int c = 0; c < 2; ++c) {
            float sample = first.samples[c] + fraction * (next.samples[c] - first.samples[c]);
            if (!std::isfinite(sample)) {
                sample = 0;
            }

            destination[i * 2 + c] = sample;
        }
        phase += step;
    }

    if (bridge.link) {
        auto route = bridge.link->route.load();
        if (!bridge.device || bridge.link->approvedOutput.load() != bridge.device) {
            memset(destination, 0, frames * sizeof(Stereo));
            bridge.gain = 0;
        } else {
            bool fresh = bridge.link->exchange(destination, frames, bridge.rate, bridge.sequence++);
            if (bridge.audibleRoute != route) {
                bridge.gain = 0;
                if (fresh) {
                    bridge.audibleRoute = route;
                }
            }
        }
    }

    bool waiting = bridge.link && bridge.audibleRoute != bridge.link->route.load();
    bool meterEnabled = bridge.meterEnabled.load(std::memory_order_relaxed);
    bridge.spectrum.write(destination, frames);
    constexpr double RAMP_SECONDS = 0.005;
    const float TARGET = bridge.targetVolume.load();
    const float STEP = 1 / (bridge.rate * RAMP_SECONDS);
    float gainStep = waiting ? 0 : (bridge.fading.load() ? -1 : 1) / (bridge.rate * 0.005);
    for (unsigned i = 0; i < frames; ++i) {
        bridge.volume += std::clamp(TARGET - bridge.volume, -STEP, STEP);
        bridge.gain = std::clamp(bridge.gain + gainStep, 0.f, 1.f);
        for (int c = 0; c < 2; ++c) {
            float &sample = destination[i * 2 + c];
            if (!std::isfinite(sample)) {
                sample = 0;
            }

            if (meterEnabled) {
                peaks[c] = std::max(peaks[c], std::abs(sample));
                bridge.channels[c].measure(sample, window);
            }

            sample *= bridge.gain * bridge.volume;
        }
    }

    if (meterEnabled) {
        for (int c = 0; c < 2; ++c) {
            bridge.channels[c].publish(peaks[c]);
        }
    }

    bridge.phase = phase - std::floor(phase);
    bridge.consumed.store(position + uint64_t(phase), std::memory_order_release);
    bridge.rendered.fetch_add(frames);
    return noErr;
}

OSStatus bridgeAttach(Bridge *bridge, AudioObjectID device, AudioDeviceIOProcID *callback) {
    return AudioDeviceCreateIOProcID(device, bridgeCapture, bridge, callback);
}

AURenderCallbackStruct bridgeCallback(Bridge *bridge) {
    return {bridgeRender, bridge};
}
