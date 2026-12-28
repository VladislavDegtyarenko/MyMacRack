#include "../Helper/Chain.hpp"
#include <cassert>
#include <chrono>

namespace {
constexpr unsigned FRAMES = 128;
constexpr unsigned LATENCY = 37;
std::atomic<unsigned> renders{0};
unsigned instances = 0;
unsigned restores = 0;
unsigned nextLatency = LATENCY;
bool refusesSnapshot = false;

struct TestEffect : Processor {
    Mix delay;

    TestEffect() {
        ++instances;
        delay.prepare(nextLatency, 48000, 0);
    }

    ~TestEffect() override { --instances; }
    std::vector<Control> controls() override { return {}; }
    double readValue(uint32_t) override { return 0; }
    bool writeValue(uint32_t, double) override { return false; }
    NSView *editor() override { return nil; }
    bool changeParameter() override { return false; }
    unsigned latency() override { return delay.latency(); }
    NSData *save() override {
        return refusesSnapshot ? nil : [@"effect settings" dataUsingEncoding:NSUTF8StringEncoding];
    }
    bool restore(NSData *state) override {
        ++restores;
        return [state isEqual:save()];
    }

    bool render(StereoBuffer &input, StereoBuffer &output, unsigned frames) override {
        ++renders;
        for (unsigned i = 0; i < frames; ++i) {
            output.left[i] = input.left[i] / 2;
            output.right[i] = input.right[i] / 2;
        }

        delay.blend(output.channels, input.channels, frames);
        return true;
    }
};

/** Drive the worker one block at a time without routing audio through macOS. */
void renderBlocks(mymacrack::Transport &link, float expected) {
    for (unsigned block = 0; block < 10; ++block) {
        auto *input = link.input.reserve();
        assert(input);
        input->number = block;
        input->route = link.route.load();
        input->frames = FRAMES;
        input->rate = 48000;
        for (unsigned i = 0; i < FRAMES; ++i) {
            input->samples[2 * i] = 0.5;
            input->samples[2 * i + 1] = -0.5;
        }

        link.publishInput();
        const auto DEADLINE = std::chrono::steady_clock::now() + std::chrono::seconds(1);
        while (!link.output.front() && std::chrono::steady_clock::now() < DEADLINE) {
            usleep(100);
        }

        auto *output = link.output.front();
        assert(output && output->number == block);
        if (block == 9) {
            for (unsigned i = 0; i < FRAMES; ++i) {
                assert(output->samples[2 * i] == expected);
                assert(output->samples[2 * i + 1] == -expected);
            }
        }

        link.output.pop();
    }
}
}

Instance createAU(NSString *, double) { return std::make_unique<TestEffect>(); }
Instance createCLAP(NSString *, NSString *, double) { return nullptr; }
Instance createVST(NSString *, NSString *, double) { return nullptr; }

int main() {
    @autoreleasepool {
        auto link = std::make_unique<mymacrack::Transport>();
        assert(semaphore_create(mach_task_self(), &link->producerSignal, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS);
        Chain chain(link.get(), link->producerSignal);
        auto configure = [&](bool row, int wholeChain, bool audio, unsigned revision) {
            link->revision.store(revision);
            assert(!chain.configure(@{
                @"rate": @48000, @"revision": @(revision), @"globalBypass": @(wholeChain), @"audioEnabled": @(audio),
                @"effects": @[@{@"id": @"effect", @"plugin": @{@"format": @"AU"}, @"wet": @1, @"bypass": @(row)}]
            }));
        };
        auto checkParked = [&] {
            assert(!chain.idle() && instances == 0 && chain.unavailable().count == 0);
            auto state = chain.snapshot([NSMutableDictionary dictionary], [NSMutableArray array]);
            assert([state[@"effect"] isEqualToString:@"ZWZmZWN0IHNldHRpbmdz"]);
            unsigned before = renders.load();
            renderBlocks(*link, 0.5);
            assert(renders.load() == before);
        };

        configure(false, 0, false, 1);
        NSMutableArray *deferred = [NSMutableArray array];
        assert(chain.snapshot([NSMutableDictionary dictionary], deferred).count == 0);
        assert(instances == 0 && [deferred containsObject:@"effect"]);
        configure(false, 0, true, 1);
        renderBlocks(*link, 0.25);
        configure(true, 0, true, 1);
        renderBlocks(*link, 0.5);
        checkParked();
        for (int mode : {1, 2}) {
            configure(false, 0, true, 1);
            renderBlocks(*link, 0.25);
            configure(false, mode, true, 1);
            renderBlocks(*link, 0.5);
            checkParked();
        }

        configure(false, 0, true, 1);
        renderBlocks(*link, 0.25);
        configure(false, 0, false, 2);
        assert(instances == 0 && restores == 3);
        configure(false, 0, true, 3);
        renderBlocks(*link, 0.25);
        assert(instances == 1 && restores == 4);

        auto parked = dispatch_semaphore_create(0);
        auto events = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_OR, 0, 0, dispatch_get_global_queue(0, 0));
        dispatch_source_set_event_handler(events, ^{
            dispatch_semaphore_signal(parked);
        });
        dispatch_activate(events);
        helperEvents = events;
        configure(false, 1, true, 3);
        assert(!dispatch_semaphore_wait(parked, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)));
        assert(!chain.idle());
        assert(instances == 0);
        nextLatency = 2 * LATENCY;
        configure(false, 0, true, 3);
        renderBlocks(*link, 0.25);
        assert(instances == 1 && restores == 5);
        puts("PASS row, both chain modes and Audio Off release instances and restore their settings");

        refusesSnapshot = true;
        configure(true, 0, true, 3);
        renderBlocks(*link, 0.5);
        assert(!chain.idle() && instances == 1);
        unsigned before = renders.load();
        renderBlocks(*link, 0.5);
        assert(renders.load() == before);
        configure(false, 0, true, 3);
        renderBlocks(*link, 0.25);
        assert(instances == 1 && restores == 5);
        puts("PASS an effect that cannot save stops rendering and retains its live settings");
    }
}
