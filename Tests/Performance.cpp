#include "Performance.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <libproc.h>
#include <mach/mach_time.h>
#include <thread>
#include <unistd.h>

namespace {
using Clock = std::chrono::steady_clock;
constexpr unsigned RATE = 44100;
constexpr unsigned FRAMES = 512;
constexpr double SECONDS_PER_BLOCK = double(FRAMES) / RATE;
constexpr unsigned MARK_INTERVAL = RATE * 2;
constexpr double MIB = 1024 * 1024;

struct Usage {
    double seconds;
    double resident;
};

/** Read cumulative CPU time and current resident memory for one test process. */
Usage usage(int pid) {
    rusage_info_v2 info{};
    int result = proc_pid_rusage(pid, RUSAGE_INFO_V2, reinterpret_cast<rusage_info_t *>(&info));
    assert(result == 0);
    // A 0.5 CPU-second calibration on this Mac yielded 12 million ticks (125/3 ns each).
    mach_timebase_info_data_t timebase{};
    mach_timebase_info(&timebase);
    double ticks = double(info.ri_user_time + info.ri_system_time);
    return {ticks * timebase.numer / timebase.denom / 1e9, info.ri_resident_size / MIB};
}
}

/** Drive the same stereo callbacks as the output device, without opening the real audio path. */
void measureChain(void *memory, uint32_t device, int pid, int seconds, int phase) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    auto bridge = bridgeCreate();
    bridgeConnect(bridge, memory);
    bridgeDevice(bridge, device);
    bridgeConfigure(bridge, RATE, RATE, FRAMES);
    bridgeSetWindow(bridge, RATE * 7 / 10);
    std::array<float, FRAMES * 2> samples{};
    AudioBufferList list{1, {{2, sizeof(samples), samples.data()}}};
    auto baseline = bridgeRead(bridge);
    auto parent = usage(getpid());
    auto child = usage(pid);
    auto start = Clock::now();
    auto report = start;
    // STAT columns: phase, total seconds, interval seconds, app and helper CPU (% of one core),
    // app and helper RSS (MiB), marker count, first/last/min/max delay (frames), missed replies,
    // underruns, overruns, late test timer, silent blocks, total blocks and repeated transients.
    unsigned repeats = 0;
    unsigned lastTransient = 0;
    unsigned markers = 0;
    unsigned first = 0;
    unsigned last = 0;
    unsigned minimum = MARK_INTERVAL;
    unsigned maximum = 0;
    unsigned late = 0;
    unsigned silent = 0;
    unsigned previous = MARK_INTERVAL;
    double delay = 0;
    const unsigned BLOCKS = unsigned(seconds / SECONDS_PER_BLOCK);
    for (unsigned block = 0; block < BLOCKS; ++block) {
        auto due = start + std::chrono::duration<double>(block * SECONDS_PER_BLOCK + delay);
        std::this_thread::sleep_until(due);
        double slip = std::chrono::duration<double>(Clock::now() - due).count();
        if (slip > SECONDS_PER_BLOCK) {
            ++late;
            delay += slip;
        }

        for (unsigned i = 0; i < FRAMES; ++i) {
            unsigned frame = block * FRAMES + i;
            float input = frame % MARK_INTERVAL == RATE / 2 ? 0.6f : 0.003f * std::sin(frame * 0.09);
            samples[2 * i] = samples[2 * i + 1] = input;
        }

        bridgeCapture(0, nullptr, &list, nullptr, nullptr, nullptr, bridge);
        bridgeRender(bridge, nullptr, nullptr, 0, FRAMES, &list);
        bool hasSignal = false;
        for (unsigned i = 0; i < FRAMES; ++i) {
            float sample = std::abs(samples[i * 2]);
            assert(std::isfinite(sample));
            hasSignal |= sample > 1e-7f;
            unsigned frame = block * FRAMES + i;
            unsigned offset = (frame + MARK_INTERVAL - RATE / 2) % MARK_INTERVAL;
            if (sample > 0.3f) {
                if (previous == frame / MARK_INTERVAL && offset > last + FRAMES && frame > lastTransient + FRAMES) {
                    ++repeats;
                }

                lastTransient = frame;
            }

            if (sample > 0.055f && offset < RATE / 3 && previous != frame / MARK_INTERVAL) {
                previous = frame / MARK_INTERVAL;
                if (!markers) {
                    first = offset;
                }

                last = offset;
                minimum = std::min(minimum, offset);
                maximum = std::max(maximum, offset);
                ++markers;
            }
        }

        if (!hasSignal && block > 10) {
            ++silent;
        }

        auto now = Clock::now();
        double elapsed = std::chrono::duration<double>(now - report).count();
        if (elapsed >= 10 || block + 1 == BLOCKS) {
            auto app = usage(getpid());
            auto host = usage(pid);
            auto levels = bridgeRead(bridge);
            printf("STAT %d %.3f %.3f %.3f %.3f %.2f %.2f %u %u %u %u %u %llu %llu %llu %u %u %u %u\n",
                   phase, std::chrono::duration<double>(now - start).count(), elapsed,
                   100 * (app.seconds - parent.seconds) / elapsed, 100 * (host.seconds - child.seconds) / elapsed,
                   app.resident, host.resident, markers, first, last, minimum, maximum, levels.misses - baseline.misses,
                   levels.underruns, levels.overruns, late, silent, block + 1, repeats);
            parent = app;
            child = host;
            report = now;
        }
    }

    bridgeDestroy(bridge);
    unsigned expected = (seconds + 1) / 2;
    if (markers != expected) {
        printf("INVALID latency sample: %u of %u markers\n", markers, expected);
    }
}
