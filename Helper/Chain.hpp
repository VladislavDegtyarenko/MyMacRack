#pragma once
#include "Processor.hpp"
#include "Mix.hpp"
#include <thread>

struct Slot {
    NSString *id;
    Instance plugin;
    NSWindow *window = nil;
    Mix mix;

    ~Slot() {
        [window close];
        window.contentView = nil;
    }

    /** Keep a single native editor per instance, independent of the menu panel. */
    bool open(NSString *name) {
        if (!window) {
            NSView *view = plugin->editor();
            if (!view) {
                return false;
            }

            window = [[NSWindow alloc] initWithContentRect:view.frame
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                backing:NSBackingStoreBuffered defer:NO];
            window.title = name;
            window.releasedWhenClosed = NO;
            window.contentView = view;
            [window center];
            static NSPoint cascade = NSZeroPoint;
            cascade = [window cascadeTopLeftFromPoint:cascade];
        }
        [NSApp activateIgnoringOtherApps:YES];
        [window makeKeyAndOrderFront:nil];
        return true;
    }
};

class Chain {
    tonebar::Transport *link;
    std::thread worker;
    std::atomic<bool> running{false};
    std::atomic<bool> processing{false};
    std::atomic<bool> renderFailed{false};
    std::vector<std::shared_ptr<Slot>> slots;
    StereoBuffer dry, wet;
    double rate = 0;
    uint64_t revision = 0;
    NSArray *configuration = @[];

    /** Keep the command thread responsible for lifecycle, never block the device thread. */
    void stop() {
        running.store(false);
        if (worker.joinable()) {
            for (int i = 0; processing.load() && i < 1000; ++i) {
                usleep(1000);
            }
            if (processing.load()) {
                // A stuck third-party render cannot be safely detached from its buffers.
                _exit(70);
            }
            worker.join();
        }
    }

    /** Use one worker for the whole chain. Ignore retired routes and full reply queues. */
    void work() {
        processing = true;
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        unsigned idle = 0;
        while (running.load()) {
            auto request = link->input.front();
            if (!request) {
                usleep(++idle > 1000 ? 1500 : 100);
                continue;
            }

            idle = 0;
            auto reply = link->output.reserve();
            if (reply && request->route == link->route.load() && request->frames <= MAX_FRAMES &&
                request->rate == rate && link->revision.load() == revision) {
                reply->number = request->number;
                reply->route = request->route;
                reply->frames = request->frames;
                reply->rate = rate;
                for (unsigned i = 0; i < request->frames; ++i) {
                    dry.left[i] = request->samples[2 * i];
                    dry.right[i] = request->samples[2 * i + 1];
                }

                for (auto &slot : slots) {
                    if (!slot->plugin->render(dry, wet, request->frames)) {
                        renderFailed.store(true);
                        break;
                    }
                    slot->mix.blend(dry.channels, wet.channels, request->frames);
                }

                if (!renderFailed.load()) {
                    for (unsigned i = 0; i < request->frames; ++i) {
                        reply->samples[2 * i] = dry.left[i];
                        reply->samples[2 * i + 1] = dry.right[i];
                    }
                    link->output.publish();
                }
            }

            link->input.pop();
        }
        processing = false;
    }

    static float wetAmount(NSDictionary *item) {
        return [item[@"bypass"] boolValue] ? 0 : std::clamp([item[@"wet"] floatValue], 0.f, 1.f);
    }

public:
    explicit Chain(tonebar::Transport *transport) : link(transport) {}
    ~Chain() { stop(); }

    /** Preserve live instances and editor windows through reordering. */
    NSString *configure(NSDictionary *command) {
        NSArray *items = command[@"effects"];
        double hz = [command[@"rate"] doubleValue];
        uint64_t nextRevision = [command[@"revision"] unsignedLongLongValue];
        if (nextRevision == revision && running && items.count == slots.size()) {
            for (unsigned i = 0; i < items.count; ++i) {
                slots[i]->mix.target.store(wetAmount(items[i]));
            }
            configuration = items;
            return nil;
        }

        stop();
        std::vector<std::shared_ptr<Slot>> next;
        std::vector<unsigned> latencies;
        for (NSDictionary *item in items) {
            std::shared_ptr<Slot> slot;
            NSData *state = nil;
            for (auto &old : slots) {
                if (old && [old->id isEqual:item[@"id"]]) {
                    if (rate == hz) {
                        slot = old;
                    } else {
                        state = old->plugin->save();
                    }
                    break;
                }
            }

            if (!slot) {
                slot = std::make_shared<Slot>();
                slot->id = item[@"id"];
                slot->plugin = instantiate(item[@"plugin"], hz);
                if (!slot->plugin || (state && !slot->plugin->restore(state))) {
                    return [NSString stringWithFormat:@"Cannot load %@. Remove it to resume audio.", item[@"plugin"][@"name"]];
                }
            }

            unsigned latency = slot->plugin->latency();
            if (latency > hz * 4) {
                return @"Unsupported plug-in latency.";
            }
            latencies.push_back(latency);
            next.push_back(std::move(slot));
        }

        for (unsigned i = 0; i < next.size(); ++i) {
            next[i]->mix.prepare(latencies[i], hz, wetAmount(items[i]));
        }

        configuration = items;
        slots = std::move(next);
        rate = hz;
        revision = nextRevision;
        renderFailed = false;
        running = true;
        worker = std::thread([this] { work(); });
        return nil;
    }

    NSString *open(NSDictionary *command) {
        for (auto &slot : slots) {
            if (slot && [slot->id isEqual:command[@"open"]]) {
                return slot->open(command[@"name"]) ? nil : @"This plug-in has no compatible editor.";
            }
        }
        return @"The effect is unavailable.";
    }

    NSString *idle() {
        if (!running) {
            return nil;
        }
        if (renderFailed.load()) {
            stop();
            return @"Plug-in processing stopped. Remove the failing effect.";
        }

        for (auto &slot : slots) {
            slot->plugin->idle();
            unsigned latency = slot->plugin->latency();
            if (latency != slot->mix.latency()) {
                stop();
                return configure(@{@"rate":@(rate), @"revision":@(revision), @"effects":configuration});
            }
        }
        return nil;
    }
};
