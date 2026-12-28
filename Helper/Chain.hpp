#pragma once
#include "EditorWindow.hpp"
#include "GlobalBypass.hpp"
#include <thread>

struct Slot {
    enum class Phase { active, fading, parked };
    enum class PlaybackChange { ready, failed, latencyChanged };

    NSString *id;
    Instance plugin;
    MMREditorWindow *window = nil;
    NSData *savedState = nil;
    NSArray *savedPosition = nil;
    Mix mix;
    std::atomic<Phase> phase{Phase::parked};
    std::atomic<float> wet{1};
    std::atomic<bool> bypassed{false};
    bool loaded = false;
    bool failed = false;
    bool triedToRetire = false;
    bool needsWarmup = false;
    unsigned warmup = 0;

    ~Slot() { [window detach]; }

    /** Recreate the instance on the command thread before giving it to the worker. */
    bool load(NSDictionary *item, double rate) {
        if (!plugin && (!item[@"state"] || savedState)) {
            plugin = instantiate(item[@"plugin"], rate);
            if (plugin && ((savedState && !plugin->restore(savedState)) || plugin->latency() > rate * 4)) {
                plugin.reset();
            }
        }

        failed = !plugin;
        loaded = loaded || !failed;
        return !failed;
    }

    /** Only the worker acknowledges that it has finished calling a fading instance. */
    void parkAfterFade() {
        auto expected = Phase::fading;
        if (phase.compare_exchange_strong(expected, Phase::parked)) {
            needsWarmup = true;
            mix.settleDry();
            notifyHelper(SERVICE_CHAIN | SETTINGS_CHANGED);
        }
    }

    /** Parked instances stay on the command thread until a restore succeeds. */
    PlaybackChange requestPlayback(bool enabled, NSDictionary *item, double rate) {
        auto expected = enabled ? Phase::fading : Phase::active;
        if (phase.compare_exchange_strong(expected, enabled ? Phase::active : Phase::fading) ||
            !enabled || expected == Phase::active) {
            return PlaybackChange::ready;
        }

        if (failed || !load(item, rate)) {
            return PlaybackChange::failed;
        }

        if (plugin->latency() != mix.latency()) {
            return PlaybackChange::latencyChanged;
        }

        triedToRetire = false;
        phase.store(Phase::active);
        return PlaybackChange::ready;
    }

    NSArray *position() {
        if (window) {
            NSRect frame = window.frame;
            return @[@(NSMinX(frame)), @(NSMaxY(frame))];
        }

        return savedPosition;
    }

    /** Save the top left corner before releasing just the editor on the main thread. */
    void releaseEditor() {
        if (window) {
            savedPosition = position();
            [window detach];
            window = nil;
        }
        plugin->releaseEditor();
    }

    /** AppKit has finished closing the window. A minimized editor is still shown. */
    void releaseClosedEditor() {
        if (window && !window.shown) {
            releaseEditor();
        }
    }

    /** Keep a parked instance if it fails to serialize its current settings. */
    void retire() {
        if (phase.load() != Phase::parked || !plugin || triedToRetire) {
            return;
        }

        triedToRetire = true;
        releaseEditor();
        if (NSData *state = plugin->save()) {
            savedState = state;
            plugin.reset();
        }
    }

    /** Keep one window per instance. Only native views receive plugin GUI callbacks. */
    bool open(NSString *name, NSArray *position = nil) {
        releaseClosedEditor();
        if (window && [window present]) {
            return true;
        }

        auto present = [&](Processor *owner, NSView *view) {
            window = [[MMREditorWindow alloc] initWithProcessor:owner view:view title:name];
            NSArray *point = savedPosition ?: position;
            if (point.count == 2) {
                [window restoreTopLeft:NSMakePoint([point[0] doubleValue], [point[1] doubleValue])];
            }
            return bool([window present]);
        };

        if (!window) {
            NSView *view = plugin->editor();
            if (view && view.frame.size.width >= 2 && view.frame.size.height >= 2 && present(plugin.get(), view)) {
                return true;
            }
        }

        releaseEditor();
        return present(nullptr, parameterEditor(plugin.get()));
    }
};

class Chain {
    mymacrack::Transport *link;
    semaphore_t inputReady;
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
            if (slot->phase.load() == Slot::Phase::parked) {
                slot->mix.target = 0;
                slot->mix.blend(dry.channels, wet.channels, frames);
                continue;
            }

            if (slot->needsWarmup) {
                slot->warmup = slot->mix.latency();
                slot->needsWarmup = false;
            }

            if (!slot->plugin->render(dry, wet, frames)) {
                return false;
            }

            const bool IS_BYPASSED = slot->bypassed.load();
            slot->mix.target = IS_BYPASSED || slot->warmup > 0 ? 0 : slot->wet.load();
            slot->warmup -= std::min(slot->warmup, frames);
            slot->mix.blend(dry.channels, wet.channels, frames);
            if (IS_BYPASSED && slot->mix.isDry()) {
                slot->parkAfterFade();
            }
        }
        return true;
    }

    /** Keep the command thread responsible for lifecycle, never block the device thread. */
    void stop() {
        running.store(false);
        if (worker.joinable()) {
            semaphore_signal(inputReady);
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
        // A quiet stream still needs to finish a pending bypass fade.
        constexpr mach_timespec_t IDLE_TIMEOUT{0, 250000000};
        while (running.load()) {
            auto result = semaphore_timedwait(inputReady, IDLE_TIMEOUT);
            if (!running.load()) {
                break;
            }

            if (result == KERN_ABORTED) {
                continue;
            }

            if (result != KERN_SUCCESS && result != KERN_OPERATION_TIMED_OUT) {
                renderFailed.store(true);
                notifyHelper(SERVICE_CHAIN);
                break;
            }

            auto request = link->input.front();
            if (!request) {
                if (result == KERN_OPERATION_TIMED_OUT) {
                    const auto MODE = bypassMode.load();
                    if (MODE != BypassMode::active) {
                        bypass.settleWithoutInput(MODE);
                    }

                    for (auto &slot : slots) {
                        if (MODE != BypassMode::active || slot->bypassed.load()) {
                            slot->parkAfterFade();
                        }
                    }
                }

                continue;
            }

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

                if (!renderFailed.load()) {
                    const auto MODE = bypassMode.load();
                    if (!bypass.process(MODE, input.channels, dry.channels, request->frames,
                                        [&] { return render(request->frames); })) {
                        renderFailed.store(true);
                        notifyHelper(SERVICE_CHAIN);
                    }

                    if (MODE != BypassMode::active && bypass.isDry()) {
                        for (auto &slot : slots) {
                            slot->parkAfterFade();
                        }
                    }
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

    static void setMix(Slot &slot, NSDictionary *item) {
        slot.wet.store(std::clamp([item[@"wet"] floatValue], 0.f, 1.f));
        slot.bypassed.store([item[@"bypass"] boolValue]);
    }

public:
    Chain(mymacrack::Transport *transport, semaphore_t signal) : link(transport), inputReady(signal) {}
    ~Chain() { stop(); }

    /** Report unavailable slots by instance, even when two effects share a name. */
    NSArray *unavailable() {
        NSMutableArray *ids = [NSMutableArray array];
        for (auto &slot : slots) {
            if (slot->failed) {
                [ids addObject:slot->id];
            }
        }
        return ids;
    }

    /** Capture native state on the plug-in main thread, never the render worker. */
    NSDictionary *snapshot(NSMutableDictionary *positions, NSMutableArray *deferred) {
        NSMutableDictionary *states = [NSMutableDictionary dictionary];
        for (auto &slot : slots) {
            if (NSArray *point = slot->position()) {
                positions[slot->id] = point;
            }

            NSData *data = slot->plugin ? slot->plugin->save() : slot->savedState;
            if (data) {
                states[slot->id] = [data base64EncodedStringWithOptions:0];
            } else if (!slot->loaded && !slot->failed) {
                [deferred addObject:slot->id];
            }
        }
        return states;
    }

    /** Apply mix and bypass commands while preserving the active audio route. */
    NSString *updateMix(NSDictionary *command, BypassMode mode) {
        NSArray *items = command[@"effects"];
        NSString *blocked = nil;
        for (unsigned i = 0; i < items.count; ++i) {
            auto &slot = *slots[i];
            setMix(slot, items[i]);
            bool enabled = mode == BypassMode::active && !slot.bypassed.load();
            auto result = slot.requestPlayback(enabled, items[i], rate);
            if (result == Slot::PlaybackChange::latencyChanged) {
                stop();
                return configure(command);
            }

            if (result == Slot::PlaybackChange::failed && !automatic && !blocked) {
                blocked = [NSString stringWithFormat:@"Cannot load %@.", items[i][@"plugin"][@"name"]];
            }
        }

        configuration = items;
        bypassMode.store(mode);
        if (blocked) {
            stop();
        }

        return blocked;
    }

    /** Preserve live instances and editor windows through reordering. */
    NSString *configure(NSDictionary *command) {
        NSArray *items = command[@"effects"];
        double hz = [command[@"rate"] doubleValue];
        uint64_t nextRevision = [command[@"revision"] unsignedLongLongValue];
        const auto MODE = BypassMode([command[@"globalBypass"] intValue]);
        const bool ENABLED = !command[@"audioEnabled"] || [command[@"audioEnabled"] boolValue];
        if (ENABLED && nextRevision == revision && running && items.count == slots.size()) {
            return updateMix(command, MODE);
        }

        stop();
        automatic = [command[@"automatic"] boolValue];
        NSString *blocked = nil;
        std::vector<std::shared_ptr<Slot>> next;
        unsigned chainLatency = 0;
        for (NSDictionary *item in items) {
            std::shared_ptr<Slot> slot;
            NSData *state = nil;
            NSArray *position = nil;
            for (auto &old : slots) {
                if ([old->id isEqual:item[@"id"]]) {
                    if (rate == hz && !old->failed) {
                        slot = old;
                    } else {
                        state = old->plugin ? old->plugin->save() : old->savedState;
                        position = old->position();
                    }
                    break;
                }
            }

            if (!slot) {
                slot = std::make_shared<Slot>();
                slot->id = item[@"id"];
                slot->savedState = state ?: (item[@"state"] ?
                    [[NSData alloc] initWithBase64EncodedString:item[@"state"] options:0] : nil);
                slot->savedPosition = position;
            }

            setMix(*slot, item);
            bool play = ENABLED && MODE == BypassMode::active && !slot->bypassed.load();
            if (ENABLED && (play || !slot->loaded)) {
                slot->load(item, hz);
            }

            unsigned latency = slot->plugin ? slot->plugin->latency() : slot->mix.latency();
            if (latency > hz * 4) {
                slot->phase.store(Slot::Phase::parked);
                slot->retire();
                slot->failed = true;
                latency = 0;
            }

            if (play && slot->failed && !automatic && !blocked) {
                blocked = [NSString stringWithFormat:@"Cannot load %@.", item[@"plugin"][@"name"]];
            }

            bool active = play && !slot->failed;
            slot->phase.store(active ? Slot::Phase::active : Slot::Phase::parked);
            slot->mix.prepare(latency, hz, active ? slot->wet.load() : 0);
            slot->needsWarmup = !active;
            slot->warmup = 0;
            if (active) {
                slot->triedToRetire = false;
            } else {
                slot->retire();
            }

            chainLatency += latency;
            next.push_back(std::move(slot));
        }

        bypass.prepare(chainLatency, hz, MODE);
        bypassMode.store(MODE);

        configuration = items;
        slots = std::move(next);
        rate = hz;
        revision = nextRevision;
        renderFailed = false;
        if (!ENABLED || blocked) {
            return blocked;
        }

        running = true;
        worker = std::thread([this] { work(); });
        return nil;
    }

    NSString *open(NSDictionary *command) {
        for (auto &slot : slots) {
            if (slot && [slot->id isEqual:command[@"open"]]) {
                if (!slot->plugin || slot->phase.load() != Slot::Phase::active || slot->bypassed.load()) {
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

    NSString *idle(bool checkLatency = true) {
        if (running && renderFailed.load()) {
            stop();
            return @"Plug-in processing stopped. Remove the failing effect.";
        }

        for (auto &slot : slots) {
            // A load failure can stop audio while other editors remain open.
            slot->releaseClosedEditor();
            if (!running) {
                continue;
            }

            if (slot->phase.load() == Slot::Phase::parked) {
                slot->retire();
                continue;
            }

            if (!slot->plugin) {
                continue;
            }

            slot->plugin->idle();
            if (checkLatency && slot->plugin->latency() != slot->mix.latency()) {
                stop();
                return configure(@{@"rate":@(rate), @"revision":@(revision), @"effects":configuration,
                                   @"automatic":@(automatic), @"globalBypass":@(int(bypassMode.load()))});
            }
        }
        return nil;
    }
};
