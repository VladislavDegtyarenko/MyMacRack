#pragma once
#include <mach/mach.h>
#include <atomic>
#include <cstdint>
#include <cstring>

namespace mymacrack {
constexpr unsigned MAX_FRAMES = 8192;
constexpr unsigned SLOT_COUNT = 16;
constexpr unsigned PIPELINE = 2;

struct Block {
    uint64_t route;
    uint64_t number;
    unsigned frames;
    double rate;
    float samples[2 * MAX_FRAMES];
};

/** One producer and one consumer per queue. The producer never overwrites an unread slot. */
struct Queue {
    alignas(64) std::atomic<uint64_t> head{0};
    alignas(64) std::atomic<uint64_t> tail{0};
    Block slots[SLOT_COUNT]{};

    Block *reserve() {
        auto write = tail.load(std::memory_order_relaxed);
        return write - head.load(std::memory_order_acquire) < SLOT_COUNT ? &slots[write % SLOT_COUNT] : nullptr;
    }
    void publish() { tail.fetch_add(1, std::memory_order_release); }

    Block *front() {
        auto read = head.load(std::memory_order_relaxed);
        return read == tail.load(std::memory_order_acquire) ? nullptr : &slots[read % SLOT_COUNT];
    }
    void pop() { head.fetch_add(1, std::memory_order_release); }
};

struct Transport {
    Queue input;
    Queue output;
    std::atomic<uint64_t> route{1};
    std::atomic<uint64_t> revision{0};
    std::atomic<uint64_t> misses{0};
    std::atomic<uint32_t> approvedOutput{0};

    // Port names are task-local. Only the producer uses this name.
    semaphore_t producerSignal = MACH_PORT_NULL;

    /** Publish the complete block before waking the helper. */
    void publishInput() {
        input.publish();
        if (producerSignal != MACH_PORT_NULL) {
            semaphore_signal(producerSignal);
        }
    }

    /** Submit this block and consume only the reply due on this exact device deadline. */
    bool exchange(float *samples, unsigned frames, double rate, uint64_t number) {
        auto current = route.load();
        size_t bytes = frames * 2 * sizeof(float);
        if (frames <= MAX_FRAMES) {
            if (auto request = input.reserve()) {
                request->route = current;
                request->number = number;
                request->frames = frames;
                request->rate = rate;
                memcpy(request->samples, samples, bytes);
                publishInput();
            }
        }

        for (unsigned i = 0; i < SLOT_COUNT; ++i) {
            auto result = output.front();
            if (!result) {
                break;
            }

            if (result->route == current && result->number + PIPELINE > number) {
                break;
            }

            bool match = result->route == current && result->number + PIPELINE == number &&
                         result->rate == rate && result->frames == frames && frames <= MAX_FRAMES;
            if (match) {
                memcpy(samples, result->samples, bytes);
            }

            output.pop();
            if (match) {
                if (route.load() != current) {
                    memset(samples, 0, bytes);
                    return false;
                }
                return true;
            }
        }

        memset(samples, 0, bytes);
        if (number >= PIPELINE) {
            misses.fetch_add(1);
        }
        return false;
    }
};
}
