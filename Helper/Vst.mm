#include "Processor.hpp"
#include "VstMessages.hpp"
#include <pluginterfaces/base/ibstream.h>
#include <pluginterfaces/gui/iplugview.h>
#include <pluginterfaces/vst/ivstaudioprocessor.h>
#include <pluginterfaces/vst/ivsteditcontroller.h>
#include <pluginterfaces/vst/ivsthostapplication.h>
#include <pluginterfaces/vst/ivstparameterchanges.h>

namespace {
using namespace Steinberg;
using namespace Steinberg::Vst;

/** Host-owned interfaces stay alive until their associated instance has terminated. */
template<class Interface, const char *ID>
struct HostObject : Interface {
    uint32 addRef() override { return 1; }
    uint32 release() override { return 1; }
    tresult queryInterface(const TUID id, void **out) override {
        if (!memcmp(id, ID, 16) || !memcmp(id, FUnknown_iid, 16)) {
            *out = static_cast<Interface *>(this);
            return kResultOk;
        }

        *out = nullptr;
        return kNoInterface;
    }
};

struct Memory : HostObject<IBStream, IBStream_iid> {
    NSMutableData *data = [NSMutableData data];
    int64 cursor = 0;
    tresult read(void *buffer, int32 n, int32 *amount) override {
        if (n < 0 || cursor > int64(data.length)) {
            return kInvalidArgument;
        }

        auto count = std::min<int64>(n, data.length - cursor);
        [data getBytes:buffer range:NSMakeRange(cursor, count)];
        cursor += count;
        if (amount) {
            *amount = int32(count);
        }
        return count > 0 || !n ? kResultOk : kResultFalse;
    }
    tresult write(void *buffer, int32 n, int32 *amount) override {
        if (n < 0 || cursor + n > 64 * 1024 * 1024) {
            return kInvalidArgument;
        }

        data.length = std::max<NSUInteger>(data.length, cursor + n);
        memcpy(static_cast<char *>(data.mutableBytes) + cursor, buffer, n);
        cursor += n;
        if (amount) {
            *amount = n;
        }
        return kResultOk;
    }
    tresult seek(int64 pos, int32 mode, int64 *result) override {
        int64 next = pos + (mode == kIBSeekCur ? cursor : mode == kIBSeekEnd ? int64(data.length) : 0);
        if (next < 0 || next > 64 * 1024 * 1024) {
            return kInvalidArgument;
        }
        cursor = next;
        return tell(result);
    }
    tresult tell(int64 *result) override {
        if (result) {
            *result = cursor;
        }
        return kResultOk;
    }
};

struct Host : HostObject<IHostApplication, IHostApplication_iid> {
    tresult getName(String128 name) override {
        memcpy(name, u"MyMacRack", sizeof(u"MyMacRack"));
        return kResultOk;
    }
    tresult createInstance(TUID cid, TUID iid, void **object) override {
        *object = nullptr;
        FUnknown *instance = nullptr;
        if (!memcmp(cid, IMessage_iid, 16)) {
            instance = new mymacrack::vst::Message;
        } else if (!memcmp(cid, IAttributeList_iid, 16)) {
            instance = new mymacrack::vst::Attributes;
        } else {
            return kNoInterface;
        }

        auto result = instance->queryInterface(iid, object);
        instance->release();
        return result;
    }
};

struct Point final : HostObject<IParamValueQueue, IParamValueQueue_iid> {
    ParamID id = 0;
    ParamValue value = 0;
    ParamID getParameterId() override { return id; }
    int32 getPointCount() override { return 1; }
    tresult getPoint(int32 index, int32 &offset, ParamValue &out) override {
        offset = 0;
        out = value;
        return index == 0 ? kResultOk : kResultFalse;
    }
    tresult addPoint(int32, ParamValue, int32 &) override { return kNotImplemented; }
};

struct Changes : HostObject<IParameterChanges, IParameterChanges_iid> {
    std::vector<Point> points;
    int32 count = 0;
    int32 getParameterCount() override { return count; }
    IParamValueQueue *getParameterData(int32 n) override { return n >= 0 && n < count ? &points[n] : nullptr; }
    IParamValueQueue *addParameterData(const ParamID &, int32 &) override { return nullptr; }
};

struct Handler : HostObject<IComponentHandler, IComponentHandler_iid> {
    struct Parameter { ParamID id; std::atomic<double> pending{-1}; };
    std::vector<std::unique_ptr<Parameter>> parameters;
    Changes changes;
    tresult beginEdit(ParamID) override { return kResultOk; }
    tresult endEdit(ParamID) override { return kResultOk; }
    tresult restartComponent(int32 flags) override {
        notifyHelper((flags & kLatencyChanged) ? LATENCY_CHANGED | SETTINGS_CHANGED : SETTINGS_CHANGED);
        return kResultOk;
    }

    tresult performEdit(ParamID id, ParamValue value) override {
        for (auto &p : parameters) {
            if (p->id == id) {
                p->pending.store(value);
                notifyHelper(SETTINGS_CHANGED);
                return kResultOk;
            }
        }
        return kResultFalse;
    }

    /** Coalesce UI edits before each audio block. No allocation on the processing thread. */
    void collect() {
        changes.count = 0;
        for (auto &p : parameters) {
            double value = p->pending.exchange(-1);
            if (value >= 0) {
                auto &point = changes.points[changes.count++];
                point.id = p->id;
                point.value = value;
            }
        }
    }
};

/** bundleEntry initializes the macOS SDK module before its factory can be used. */
IPluginFactory *openVST(NSString *path) {
    auto bundle = module(path);
    if (!bundle) {
        return nullptr;
    }

    static NSMutableSet *initialized = [NSMutableSet set];
    if (![initialized containsObject:path]) {
        auto entry = reinterpret_cast<bool (*)(CFBundleRef)>(CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleEntry")));
        if (entry && !entry(bundle)) {
            return nullptr;
        }
        [initialized addObject:path];
    }

    auto get = reinterpret_cast<IPluginFactory *(*)()>(CFBundleGetFunctionPointerForName(bundle, CFSTR("GetPluginFactory")));
    return get ? get() : nullptr;
}

/** Preserve the class ID byte order used by the macOS factory. */
NSString *classKey(const TUID id) {
    return [[NSData dataWithBytes:id length:16] base64EncodedStringWithOptions:0];
}

struct EditorFrame : HostObject<IPlugFrame, IPlugFrame_iid> {
    NSView *container = nil;
    tresult resizeView(IPlugView *editor, ViewRect *rect) override {
        if (!container || !editor || !rect || rect->getWidth() < 2 || rect->getHeight() < 2) {
            return kInvalidArgument;
        }

        [container setFrameSize:NSMakeSize(rect->getWidth(), rect->getHeight())];
        return editor->onSize(rect);
    }
};

struct VST : Processor {
    EditorFrame frame;
    Host host;
    Handler handler;
    IComponent *component = nullptr;
    IAudioProcessor *processor = nullptr;
    IEditController *controller = nullptr;
    IPlugView *plugView = nullptr;
    NSView *view = nil;
    bool separate = false, active = false;
    IConnectionPoint *a = nullptr, *b = nullptr;

    void releaseEditor() override {
        if (plugView) {
            plugView->setFrame(nullptr);
            plugView->removed();
            plugView->release();
            plugView = nullptr;
            frame.container = nil;
            view = nil;
        }
    }

    ~VST() override {
        releaseEditor();
        if (active) {
            processor->setProcessing(false);
            component->setActive(false);
        }
        if (a && b) {
            a->disconnect(b);
            b->disconnect(a);
        }
        if (a) {
            a->release();
        }
        if (b) {
            b->release();
        }
        if (controller) {
            controller->setComponentHandler(nullptr);
            if (separate) {
                controller->terminate();
            }
            controller->release();
        }
        if (processor) {
            processor->release();
        }
        if (component) {
            component->terminate();
            component->release();
        }
    }

    bool prepare(IPluginFactory *factory, TUID id, double rate) {
        if (factory->createInstance(id, IComponent_iid, (void **)&component) || !component ||
            component->initialize(&host) || component->queryInterface(IAudioProcessor_iid, (void **)&processor)) {
            return false;
        }

        if (component->queryInterface(IEditController_iid, (void **)&controller)) {
            TUID cid{};
            if (component->getControllerClassId(cid) ||
                factory->createInstance(cid, IEditController_iid, (void **)&controller) ||
                !controller || controller->initialize(&host)) {
                return false;
            }
            separate = true;
            component->queryInterface(IConnectionPoint_iid, (void **)&a);
            controller->queryInterface(IConnectionPoint_iid, (void **)&b);
            if (a && b) {
                a->connect(b);
                b->connect(a);
            }
        }

        if (!controller || !processor) {
            return false;
        }

        int count = controller->getParameterCount();
        for (int i = 0; i < count; ++i) {
            ParameterInfo info{};
            if (controller->getParameterInfo(i, info) == kResultOk) {
                auto p = std::make_unique<Handler::Parameter>();
                p->id = info.id;
                handler.parameters.push_back(std::move(p));
            }
        }

        handler.changes.points.resize(handler.parameters.size());
        controller->setComponentHandler(&handler);
        Memory initial;
        if (component->getState(&initial) == kResultOk) {
            initial.cursor = 0;
            controller->setComponentState(&initial);
        }

        SpeakerArrangement stereo = SpeakerArr::kStereo;
        ProcessSetup setup{kRealtime, kSample32, int32(MAX_FRAMES), rate};
        if (processor->setBusArrangements(&stereo, 1, &stereo, 1) || processor->setupProcessing(setup)) {
            return false;
        }

        component->activateBus(kAudio, kInput, 0, true);
        component->activateBus(kAudio, kOutput, 0, true);
        active = component->setActive(true) == kResultOk;
        if (!active) {
            return false;
        }

        // RX 11 accepts realtime setup but does not implement the optional processing notification.
        auto status = processor->setProcessing(true);
        return status == kResultOk || status == kNotImplemented;
    }

    bool render(StereoBuffer &input, StereoBuffer &output, unsigned frames) override {
        AudioBusBuffers in, out;
        in.numChannels = out.numChannels = 2;
        in.channelBuffers32 = input.channels;
        out.channelBuffers32 = output.channels;
        ProcessData data;
        data.processMode = kRealtime;
        data.symbolicSampleSize = kSample32;
        data.numSamples = frames;
        data.numInputs = data.numOutputs = 1;
        data.inputs = &in;
        data.outputs = &out;
        handler.collect();
        data.inputParameterChanges = &handler.changes;
        return processor->process(data) == kResultOk;
    }

    unsigned latency() override { return processor->getLatencySamples(); }
    NSView *editor() override {
        if (view) {
            return view;
        }

        plugView = controller->createView(ViewType::kEditor);
        ViewRect rect{};
        if (!plugView) {
            return nil;
        }

        if (plugView->getSize(&rect) || rect.getWidth() < 2 || rect.getHeight() < 2) {
            plugView->release();
            plugView = nullptr;
            return nil;
        }

        view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, rect.getWidth(), rect.getHeight())];
        frame.container = view;
        plugView->setFrame(&frame);
        if (plugView->attached((__bridge void *)view, kPlatformTypeNSView)) {
            plugView->setFrame(nullptr);
            plugView->release();
            plugView = nullptr;
            frame.container = nil;
            view = nil;
        }
        return view;
    }

    bool canResize() override { return plugView && plugView->canResize() == kResultOk; }

    NSSize adjustSize(NSSize size) override {
        ViewRect rect(0, 0, int32(size.width), int32(size.height));
        if (plugView->checkSizeConstraint(&rect) == kResultOk) {
            return NSMakeSize(rect.getWidth(), rect.getHeight());
        }
        return size;
    }

    void resizeEditor(NSSize size) override {
        ViewRect rect(0, 0, int32(size.width), int32(size.height));
        frame.resizeView(plugView, &rect);
    }

    NSData *save() override {
        Memory stream;
        if (component->getState(&stream)) {
            return nil;
        }

        NSMutableDictionary *parts = [@{@"processor":stream.data} mutableCopy];
        Memory ui;
        if (separate && !controller->getState(&ui) && ui.data.length) {
            parts[@"controller"] = ui.data;
        }

        // Edits can still be queued when playback is off.
        NSMutableDictionary *pending = [NSMutableDictionary dictionary];
        for (auto &parameter : handler.parameters) {
            double value = parameter->pending.load();
            if (value >= 0) {
                pending[@(parameter->id).stringValue] = @(value);
            }
        }
        parts[@"pending"] = pending;
        return [NSPropertyListSerialization dataWithPropertyList:parts format:NSPropertyListBinaryFormat_v1_0
                                                          options:0 error:nil];
    }

    bool restore(NSData *data) override {
        Memory stream;
        NSDictionary *parts = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
        if (![parts isKindOfClass:NSDictionary.class] || ![parts[@"processor"] isKindOfClass:NSData.class]) {
            return false;
        }

        stream.data = [parts[@"processor"] mutableCopy];
        if (component->setState(&stream)) {
            return false;
        }
        stream.cursor = 0;
        controller->setComponentState(&stream);
        if (parts[@"controller"]) {
            Memory ui;
            ui.data = [parts[@"controller"] mutableCopy];
            if (controller->setState(&ui)) {
                return false;
            }
        }

        for (NSString *key in parts[@"pending"]) {
            auto id = ParamID(key.longLongValue);
            double value = [parts[@"pending"][key] doubleValue];
            controller->setParamNormalized(id, value);
            handler.performEdit(id, value);
        }
        return true;
    }

    /** Decode the bounded UTF-16 strings supplied by a VST controller. */
    static NSString *text(const String128 &s) {
        auto length = std::find(s, s + 128, 0) - s;
        return [NSString stringWithCharacters:reinterpret_cast<const unichar *>(s) length:length];
    }

    std::vector<Control> controls() override {
        std::vector<Control> result;
        for (int i = 0; i < controller->getParameterCount(); ++i) {
            ParameterInfo info{};
            if (controller->getParameterInfo(i, info) ||
                (info.flags & (ParameterInfo::kIsReadOnly | ParameterInfo::kIsHidden))) {
                continue;
            }

            double step = info.stepCount > 0 ? 1.0 / info.stepCount : 0;
            result.push_back({info.id, text(info.title), 0, 1, info.defaultNormalizedValue, step, text(info.units)});
        }
        return result;
    }

    double readValue(uint32_t id) override { return controller->getParamNormalized(id); }

    bool writeValue(uint32_t id, double value) override {
        return !controller->setParamNormalized(id, value) && !handler.performEdit(id, value);
    }

    NSString *displayValue(uint32_t id, double value) override {
        String128 buffer{};
        return controller->getParamStringByValue(id, value, buffer) ? nil : text(buffer);
    }

    bool changeParameter() override {
        if (handler.parameters.empty()) {
            return false;
        }
        auto id = handler.parameters[0]->id;
        return !controller->setParamNormalized(id, 0.3) && !handler.performEdit(id, 0.3);
    }
};
}

void scanVST(NSString *path, NSMutableArray *results) {
    auto factory = openVST(path);
    if (!factory) {
        return;
    }
    PFactoryInfo info{};
    factory->getFactoryInfo(&info);
    IPluginFactory2 *extended = nullptr;
    factory->queryInterface(IPluginFactory2_iid, (void **)&extended);
    for (int i = 0; i < factory->countClasses(); ++i) {
        PClassInfo d{};
        if (!factory->getClassInfo(i, &d) && !strcmp(d.category, kVstAudioEffectClass)) {
            NSString *vendor = @(info.vendor) ?: @"";
            NSArray<NSString *> *categories = @[];
            PClassInfo2 details{};
            if (extended && !extended->getClassInfo2(i, &details)) {
                if (details.vendor[0]) {
                    vendor = @(details.vendor) ?: vendor;
                }

                categories = [@(details.subCategories) componentsSeparatedByString:@"|"] ?: @[];
            }

            [results addObject:@{@"format":@"VST3", @"key":classKey(d.cid), @"name":@(d.name),
                                 @"vendor":vendor, @"path":path, @"categories":categories}];
        }
    }
    if (extended) {
        extended->release();
    }

    factory->release();
}

Instance createVST(NSString *path, NSString *key, double rate) {
    auto factory = openVST(path);
    if (!factory) {
        return {};
    }
    auto processor = std::make_unique<VST>();
    TUID id{};
    NSData *value = [[NSData alloc] initWithBase64EncodedString:key options:0];
    bool ready = value.length == 16;
    if (ready) {
        [value getBytes:id length:16];
        ready = processor->prepare(factory, id, rate);
    }
    factory->release();
    if (!ready) {
        return {};
    }
    return processor;
}
