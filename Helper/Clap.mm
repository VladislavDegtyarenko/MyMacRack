#include "Processor.hpp"
#include <clap/clap.h>

namespace {
/** Initialize each shared CLAP entry once, including bundles with several effects. */
const clap_plugin_factory_t *openFactory(NSString *path) {
    auto bundle = module(path);
    if (!bundle) {
        return nullptr;
    }

    auto entry = static_cast<const clap_plugin_entry_t *>(CFBundleGetDataPointerForName(bundle, CFSTR("clap_entry")));
    static NSMutableSet *initialized = [NSMutableSet set];
    if (!entry || !clap_version_is_compatible(entry->clap_version)) {
        return nullptr;
    }

    if (![initialized containsObject:path]) {
        if (!entry->init(path.fileSystemRepresentation)) {
            return nullptr;
        }

        [initialized addObject:path];
    }
    return static_cast<const clap_plugin_factory_t *>(entry->get_factory(CLAP_PLUGIN_FACTORY_ID));
}

struct Clap : Processor {
    const clap_plugin_t *plugin = nullptr;
    struct Edit {
        uint32_t id;
        std::atomic<double> pending{NAN};
        std::atomic<double> processing{NAN};
    };
    const clap_plugin_params_t *params = nullptr;
    std::vector<std::unique_ptr<Edit>> edits;
    std::vector<clap_event_param_value_t> events;
    std::vector<Edit *> submitted;
    std::atomic<bool> dirty{false};
    const clap_plugin_gui_t *gui = nullptr;
    const clap_plugin_state_t *state = nullptr;
    const clap_plugin_latency_t *delay = nullptr;
    std::atomic<bool> needsCallback{false};
    bool active = false, started = false;
    NSView *view = nil;
    int64_t time = 0;
    StereoBuffer sidechain;
    unsigned inputs = 1;
    unsigned sideChannels = 2;
    std::atomic<uint64_t> requestedSize{0};

    /** CLAP may request a new editor size from a non-UI thread. */
    static bool requestResize(const clap_host_t *h, uint32_t width, uint32_t height) {
        if (width < 2 || height < 2) {
            return false;
        }

        auto self = static_cast<Clap *>(h->host_data);
        if (NSThread.isMainThread && self->view) {
            [self->view setFrameSize:NSMakeSize(width, height)];
        } else {
            self->requestedSize.store((uint64_t(width) << 32) | height);
            notifyHelper(SERVICE_CHAIN);
        }
        return true;
    }

    /** Provide the host-side embedded window callbacks. */
    static const void *extension(const clap_host_t *, const char *name) {
        static const clap_host_gui_t callbacks{
            [](const clap_host_t *) {}, requestResize,
            [](const clap_host_t *) { return false; },
            [](const clap_host_t *) { return false; },
            [](const clap_host_t *, bool) {}
        };
        static const clap_host_state_t stateCallbacks{[](const clap_host_t *) { notifyHelper(SETTINGS_CHANGED); }};
        static const clap_host_latency_t latencyCallbacks{[](const clap_host_t *) { notifyHelper(LATENCY_CHANGED); }};
        if (!strcmp(name, CLAP_EXT_STATE)) {
            return &stateCallbacks;
        }

        if (!strcmp(name, CLAP_EXT_LATENCY)) {
            return &latencyCallbacks;
        }

        return !strcmp(name, CLAP_EXT_GUI) ? &callbacks : nullptr;
    }

    clap_host_t host{CLAP_VERSION, this, "MyMacRack", "MyMacRack", "", "0.7",
        extension,
        [](const clap_host_t *) { notifyHelper(LATENCY_CHANGED | SETTINGS_CHANGED); }, [](const clap_host_t *) {},
        [](const clap_host_t *h) {
            if (!static_cast<Clap *>(h->host_data)->needsCallback.exchange(true)) {
                notifyHelper(SERVICE_CHAIN);
            }
        }};

    void releaseEditor() override {
        if (view) {
            gui->destroy(plugin);
            view = nil;
            requestedSize.store(0);
        }
    }

    ~Clap() override {
        releaseEditor();

        if (started) {
            plugin->stop_processing(plugin);
        }

        if (active) {
            plugin->deactivate(plugin);
        }

        if (plugin) {
            plugin->destroy(plugin);
        }
    }

    void idle() override {
        uint64_t size = requestedSize.exchange(0);
        if (size && view) {
            [view setFrameSize:NSMakeSize(size >> 32, uint32_t(size))];
        }

        if (needsCallback.exchange(false)) {
            plugin->on_main_thread(plugin);
        }
    }

    bool prepare(const clap_plugin_factory_t *factory, NSString *key, double rate) {
        plugin = factory->create_plugin(factory, &host, key.UTF8String);
        if (!plugin || !plugin->init(plugin)) {
            return false;
        }

        auto ports = static_cast<const clap_plugin_audio_ports_t *>(plugin->get_extension(plugin, CLAP_EXT_AUDIO_PORTS));
        for (bool input : {true, false}) {
            clap_audio_port_info_t info{};
            if (!ports || !ports->get(plugin, 0, input, &info) || info.channel_count != 2) {
                return false;
            }
        }

        inputs = ports->count(plugin, true);
        if (inputs < 1 || inputs > 2 || ports->count(plugin, false) != 1) {
            return false;
        }

        if (inputs == 2) {
            clap_audio_port_info_t side{};
            if (!ports->get(plugin, 1, true, &side) || side.channel_count > 2) {
                return false;
            }
            sideChannels = side.channel_count;
        }

        gui = static_cast<const clap_plugin_gui_t *>(plugin->get_extension(plugin, CLAP_EXT_GUI));
        state = static_cast<const clap_plugin_state_t *>(plugin->get_extension(plugin, CLAP_EXT_STATE));
        delay = static_cast<const clap_plugin_latency_t *>(plugin->get_extension(plugin, CLAP_EXT_LATENCY));
        params = static_cast<const clap_plugin_params_t *>(plugin->get_extension(plugin, CLAP_EXT_PARAMS));
        if (params) {
            uint32_t count = params->count(plugin);
            for (uint32_t i = 0; i < count; ++i) {
                clap_param_info_t info{};
                if (params->get_info(plugin, i, &info) && !(info.flags & CLAP_PARAM_IS_READONLY)) {
                    auto edit = std::make_unique<Edit>();
                    edit->id = info.id;
                    edits.push_back(std::move(edit));
                }
            }

            events.reserve(edits.size());
            submitted.reserve(edits.size());
        }

        active = plugin->activate(plugin, rate, 1, MAX_FRAMES);
        return active;
    }

    unsigned latency() override { return delay ? delay->get(plugin) : 0; }

    bool render(StereoBuffer &input, StereoBuffer &output, unsigned frames) override {
        if (!started) {
            started = plugin->start_processing(plugin);
            if (!started) {
                return false;
            }
        }

        clap_audio_buffer_t in[] = {{input.channels, nullptr, 2, 0, 0}, {sidechain.channels, nullptr, sideChannels, 0, 3}};
        clap_audio_buffer_t out{output.channels, nullptr, 2, 0, 0};
        collect();
        clap_input_events_t inputEvents{this,
            [](const clap_input_events_t *s) -> uint32_t { return static_cast<Clap *>(s->ctx)->events.size(); },
            [](const clap_input_events_t *s, uint32_t i) -> const clap_event_header_t * {
                auto &list = static_cast<Clap *>(s->ctx)->events;
                return i < list.size() ? &list[i].header : nullptr;
            }};
        clap_output_events_t sent{nullptr, [](const clap_output_events_t *, const clap_event_header_t *) { return true; }};
        clap_process_t process{time, frames, nullptr, in, &out, inputs, 1, &inputEvents, &sent};
        time += frames;
        bool ok = plugin->process(plugin, &process) != CLAP_PROCESS_ERROR;
        for (auto edit : submitted) {
            edit->processing.store(NAN);
        }
        return ok;
    }

    /** Deliver the latest value per parameter without allocating or calling flush during process. */
    void collect() {
        events.clear();
        submitted.clear();
        if (!dirty.exchange(false)) {
            return;
        }

        for (auto &edit : edits) {
            double value = edit->pending.load();
            if (!std::isfinite(value)) {
                continue;
            }

            edit->processing.store(value);
            if (!edit->pending.compare_exchange_strong(value, NAN)) {
                edit->processing.store(NAN);
                continue;
            }

            clap_event_param_value_t event{};
            event.header = {sizeof(event), 0, CLAP_CORE_EVENT_SPACE_ID, CLAP_EVENT_PARAM_VALUE, CLAP_EVENT_IS_LIVE};
            event.param_id = edit->id;
            event.note_id = event.port_index = event.channel = event.key = -1;
            event.value = value;
            events.push_back(event);
            submitted.push_back(edit.get());
        }
    }

    std::vector<Control> controls() override {
        std::vector<Control> result;
        for (uint32_t i = 0; params && i < params->count(plugin); ++i) {
            clap_param_info_t info{};
            if (!params->get_info(plugin, i, &info) || (info.flags & (CLAP_PARAM_IS_HIDDEN | CLAP_PARAM_IS_READONLY))) {
                continue;
            }

            NSString *name = info.module[0] ? [NSString stringWithFormat:@"%s / %s", info.module, info.name] : @(info.name);
            double step = info.flags & CLAP_PARAM_IS_STEPPED ? 1 : 0;
            result.push_back({info.id, name, info.min_value, info.max_value, info.default_value, step});
        }
        return result;
    }

    /** Preserve changes while audio is stopped or a render is in progress. */
    double queued(const Edit &edit) {
        double value = edit.pending.load();
        return std::isfinite(value) ? value : edit.processing.load();
    }

    double readValue(uint32_t id) override {
        for (auto &edit : edits) {
            if (edit->id == id) {
                double value = queued(*edit);
                if (std::isfinite(value)) {
                    return value;
                }

                return params->get_value(plugin, id, &value) ? value : NAN;
            }
        }
        return NAN;
    }

    bool writeValue(uint32_t id, double value) override {
        for (auto &edit : edits) {
            if (edit->id == id) {
                edit->pending.store(value);
                dirty.store(true);
                return true;
            }
        }
        return false;
    }

    NSString *displayValue(uint32_t id, double value) override {
        char buffer[256]{};
        return params->value_to_text(plugin, id, value, buffer, sizeof(buffer)) ? @(buffer) : nil;
    }

    NSView *editor() override {
        if (view) {
            return view;
        }

        if (!gui || !gui->create(plugin, CLAP_WINDOW_API_COCOA, false)) {
            return nil;
        }

        uint32_t width = 800, height = 500;
        gui->get_size(plugin, &width, &height);
        view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
        clap_window_t parent{};
        parent.api = CLAP_WINDOW_API_COCOA;
        parent.cocoa = (__bridge void *)view;
        if (!gui->set_parent(plugin, &parent)) {
            gui->destroy(plugin);
            view = nil;
        }
        return view;
    }

    bool showEditor() override { return gui->show(plugin); }
    void hideEditor() override { gui->hide(plugin); }
    bool canResize() override { return gui && gui->can_resize(plugin); }

    NSSize adjustSize(NSSize size) override {
        uint32_t width = uint32_t(size.width);
        uint32_t height = uint32_t(size.height);
        return gui->adjust_size(plugin, &width, &height) ? NSMakeSize(width, height) : view.frame.size;
    }

    void resizeEditor(NSSize size) override {
        if (gui->set_size(plugin, uint32_t(size.width), uint32_t(size.height))) {
            [view setFrameSize:size];
        }
    }

    NSData *save() override {
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        for (auto &edit : edits) {
            double value = state ? queued(*edit) : readValue(edit->id);
            if (std::isfinite(value)) {
                values[@(edit->id).stringValue] = @(value);
            }
        }

        NSMutableData *data = [NSMutableData data];
        clap_ostream_t stream{(__bridge void *)data, [](const clap_ostream_t *s, const void *buffer, uint64_t n) -> int64_t {
            [(__bridge NSMutableData *)s->ctx appendBytes:buffer length:n];
            return n;
        }};
        if (state && !state->save(plugin, &stream)) {
            return nil;
        }

        if (!values.count) {
            return state ? data : nil;
        }

        NSDictionary *parts = @{@"TonebarCLAP1":values, @"native":data};
        return [NSPropertyListSerialization dataWithPropertyList:parts format:NSPropertyListBinaryFormat_v1_0
                                                          options:0 error:nil];
    }

    bool restore(NSData *data) override {
        NSDictionary *values = nil;
        if (data.length >= 8 && !memcmp(data.bytes, "bplist00", 8)) {
            id parts = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
            if ([parts isKindOfClass:NSDictionary.class] && [parts[@"TonebarCLAP1"] isKindOfClass:NSDictionary.class]) {
                values = parts[@"TonebarCLAP1"];
                data = parts[@"native"];
            }
        }

        struct Reader { const char *bytes; uint64_t remaining; };
        Reader reader{static_cast<const char *>(data.bytes), data.length};
        clap_istream_t stream{&reader, [](const clap_istream_t *s, void *buffer, uint64_t n) -> int64_t {
            auto &r = *static_cast<Reader *>(s->ctx);
            n = std::min(n, r.remaining);
            memcpy(buffer, r.bytes, n);
            r.bytes += n;
            r.remaining -= n;
            return n;
        }};
        if (state ? !state->load(plugin, &stream) : !values) {
            return false;
        }

        for (NSString *key in values) {
            writeValue(uint32_t(key.longLongValue), [values[key] doubleValue]);
        }
        return true;
    }

    bool changeParameter() override {
        auto list = controls();
        if (list.empty()) {
            return false;
        }

        auto &first = list.front();
        return writeValue(first.id, first.minimum + 0.3 * (first.maximum - first.minimum));
    }
};
}

void scanCLAP(NSString *path, NSMutableArray *results) {
    auto factory = openFactory(path);
    if (!factory) {
        return;
    }

    for (unsigned i = 0; i < factory->get_plugin_count(factory); ++i) {
        auto d = factory->get_plugin_descriptor(factory, i);
        if (!d || !d->features) {
            continue;
        }

        NSMutableArray<NSString *> *categories = [NSMutableArray array];
        bool isEffect = false;
        for (auto feature = d->features; *feature; ++feature) {
            if (!strcmp(*feature, CLAP_PLUGIN_FEATURE_AUDIO_EFFECT)) {
                isEffect = true;
            } else if (strcmp(*feature, CLAP_PLUGIN_FEATURE_SURROUND)) {
                NSString *tag = @(*feature);
                if (!tag) {
                    continue;
                }

                [categories addObject:tag];
            }
        }

        if (isEffect) {
            [results addObject:@{@"format":@"CLAP", @"key":@(d->id), @"name":@(d->name),
                                 @"vendor":@(d->vendor ?: ""), @"path":path, @"categories":categories}];
        }
    }
}

Instance createCLAP(NSString *path, NSString *key, double rate) {
    auto factory = openFactory(path);
    auto processor = std::make_unique<Clap>();
    if (!factory || !processor->prepare(factory, key, rate)) {
        return {};
    }
    return processor;
}
