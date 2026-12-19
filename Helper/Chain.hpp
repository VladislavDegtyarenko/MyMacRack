#pragma once
#include "EditorWindow.hpp"
#include "GlobalBypass.hpp"
#include <numeric>
#include <thread>

struct Slot {
    NSString *id;
    Instance plugin;
    MMREditorWindow *window = nil;
    Mix mix;

    ~Slot() { [window detach]; }

    /** Keep one window per instance. Only native views receive plugin GUI callbacks. */
    bool open(NSString *name, NSArray *position = nil) {
        if (window && [window present]) {
            return true;
        }

        auto present = [&](Processor *owner, NSView *view) {
            window = [[MMREditorWindow alloc] initWithProcessor:owner view:view title:name];
            if (position.count == 2) {
                [window restoreTopLeft:NSMakePoint([position[0] doubleValue], [position[1] doubleValue])];
            }
            return bool([window present]);
        };

        if (!window) {
            NSView *view = plugin->editor();
            if (view && view.frame.size.width >= 2 && view.frame.size.height >= 2 && present(plugin.get(), view)) {
                return true;
            }
        }

        [window detach];
        return present(nullptr, parameterEditor(plugin.get()));
    }
};

class Chain {
    mymacrack::Transport *link;
    std::thread worker;
    std::atomic<bool> running{false};
    std::atomic<bool> processing{false};
    std::atomic<bool> renderFailed{false};
    std::vector<std::shared_ptr<Slot>> slots;
    StereoBuffer input, dry, wet;
    GlobalBypass bypass;
    std::atomic<BypassMode> bypassMode{BypassMode::active};
    double rate = 0;
    uint64_t revision = 0;
    NSArray *configuration = @[];
    bool automatic = false;

    /** Render the loaded slots into a copy of the input for the global mix. */
    bool render(unsigned frames) {
        std::copy_n(input.left, frames, dry.left);
        std::copy_n(input.right, frames, dry.right);
        for (auto &slot : slots) {
            if (!slot->plugin) {
                continue;
            }

            if (!slot->plugin->render(dry, wet, frames)) {
                return false;
            }

            slot->mix.blend(dry.channels, wet.channels, frames);
        }
        return true;
    }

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
                    input.left[i] = request->samples[2 * i];
                    input.right[i] = request->samples[2 * i + 1];
                }

                if (!renderFailed.load() && !bypass.process(bypassMode.load(), input.channels, dry.channels,
                                                           request->frames, [&] { return render(request->frames); })) {
                    renderFailed.store(true);
                }

                if (!renderFailed.load()) {
                    if (bypass.usesUndelayedInput()) {
                        std::copy_n(request->samples, 2 * request->frames, reply->samples);
                    } else {
                        for (unsigned i = 0; i < request->frames; ++i) {
                            reply->samples[2 * i] = input.left[i];
                            reply->samples[2 * i + 1] = input.right[i];
                        }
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
    explicit Chain(mymacrack::Transport *transport) : link(transport) {}
    ~Chain() { stop(); }

    /** Report unavailable slots by instance, even when two effects share a name. */
    NSArray *unavailable() {
        NSMutableArray *ids = [NSMutableArray array];
        for (auto &slot : slots) {
            if (!slot->plugin) {
                [ids addObject:slot->id];
            }
        }
        return ids;
    }

    /** Capture native state on the plug-in main thread, never the render worker. */
    NSDictionary *snapshot(NSMutableDictionary *positions) {
        NSMutableDictionary *states = [NSMutableDictionary dictionary];
        for (auto &slot : slots) {
            if (!slot->plugin) {
                continue;
            }

            if (slot->window) {
                NSRect frame = slot->window.frame;
                positions[slot->id] = @[@(NSMinX(frame)), @(NSMaxY(frame))];
            }

            NSData *data = slot->plugin->save();
            if (data) {
                states[slot->id] = [data base64EncodedStringWithOptions:0];
            }
        }
        return states;
    }

    /** Preserve live instances and editor windows through reordering. */
    NSString *configure(NSDictionary *command) {
        NSArray *items = command[@"effects"];
        double hz = [command[@"rate"] doubleValue];
        uint64_t nextRevision = [command[@"revision"] unsignedLongLongValue];
        const auto MODE = BypassMode([command[@"globalBypass"] intValue]);
        if (nextRevision == revision && running && items.count == slots.size()) {
            for (unsigned i = 0; i < items.count; ++i) {
                slots[i]->mix.target.store(wetAmount(items[i]));
            }
            configuration = items;
            bypassMode.store(MODE);
            return nil;
        }

        stop();
        automatic = [command[@"automatic"] boolValue];
        NSString *blocked = nil;
        std::vector<std::shared_ptr<Slot>> next;
        std::vector<unsigned> latencies;
        for (NSDictionary *item in items) {
            std::shared_ptr<Slot> slot;
            NSData *state = nil;
            for (auto &old : slots) {
                if (old->plugin && [old->id isEqual:item[@"id"]]) {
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
                if (!state && item[@"state"]) {
                    state = [[NSData alloc] initWithBase64EncodedString:item[@"state"] options:0];
                }

                if (!item[@"state"] || state) {
                    slot->plugin = instantiate(item[@"plugin"], hz);
                }
                if (slot->plugin && state && !slot->plugin->restore(state)) {
                    slot->plugin.reset();
                }
            }

            unsigned latency = slot->plugin ? slot->plugin->latency() : 0;
            if (latency > hz * 4) {
                slot = std::make_shared<Slot>();
                slot->id = item[@"id"];
                latency = 0;
            }

            if (!slot->plugin && !automatic && ![item[@"bypass"] boolValue] && !blocked) {
                blocked = [NSString stringWithFormat:@"Cannot load %@.", item[@"plugin"][@"name"]];
            }
            latencies.push_back(latency);
            next.push_back(std::move(slot));
        }

        for (unsigned i = 0; i < next.size(); ++i) {
            next[i]->mix.prepare(latencies[i], hz, wetAmount(items[i]));
        }
        bypass.prepare(std::accumulate(latencies.begin(), latencies.end(), 0u), hz, MODE);
        bypassMode.store(MODE);

        configuration = items;
        slots = std::move(next);
        rate = hz;
        revision = nextRevision;
        renderFailed = false;
        if (blocked) {
            return blocked;
        }

        running = true;
        worker = std::thread([this] { work(); });
        return nil;
    }

    NSString *open(NSDictionary *command) {
        for (auto &slot : slots) {
            if (slot && [slot->id isEqual:command[@"open"]]) {
                if (!slot->plugin) {
                    return nil;
                }

                if (!slot->open(command[@"name"], command[@"position"])) {
                    return [NSString stringWithFormat:@"%@ did not provide a usable editor. The effect stays in the chain.",
                            command[@"name"]];
                }
                return nil;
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
            if (!slot->plugin) {
                continue;
            }

            slot->plugin->idle();
            unsigned latency = slot->plugin->latency();
            if (latency != slot->mix.latency()) {
                stop();
                return configure(@{@"rate":@(rate), @"revision":@(revision), @"effects":configuration,
                                   @"automatic":@(automatic), @"globalBypass":@(int(bypassMode.load()))});
            }
        }
        return nil;
    }
};
