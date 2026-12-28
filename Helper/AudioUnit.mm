#include "Processor.hpp"
#import <AudioToolbox/AudioToolbox.h>
#import <AudioUnit/AUCocoaUIView.h>

/** Match components using the stable type, subtype and manufacturer codes. */
static NSString *identifier(AudioComponentDescription d) {
    return [NSString stringWithFormat:@"%08x%08x%08x", d.componentType, d.componentSubType, d.componentManufacturer];
}

/** Audio Units share an effect type code. Apple defines subtypes for its built-in effects. */
static NSArray<NSString *> *effectCategories(AudioComponentDescription d) {
    if (d.componentManufacturer != kAudioUnitManufacturer_Apple) {
        return @[];
    }

    switch (d.componentSubType) {
    case kAudioUnitSubType_ParametricEQ:
    case kAudioUnitSubType_GraphicEQ:
    case kAudioUnitSubType_NBandEQ:
        return @[@"EQ"];
    case kAudioUnitSubType_BandPassFilter:
    case kAudioUnitSubType_HighPassFilter:
    case kAudioUnitSubType_LowPassFilter:
    case kAudioUnitSubType_HighShelfFilter:
    case kAudioUnitSubType_LowShelfFilter:
    case kAudioUnitSubType_AUFilter:
        return @[@"Filter"];
    case kAudioUnitSubType_PeakLimiter:
    case kAudioUnitSubType_DynamicsProcessor:
    case kAudioUnitSubType_MultiBandCompressor:
        return @[@"Dynamics"];
    case kAudioUnitSubType_Delay:
    case kAudioUnitSubType_SampleDelay:
        return @[@"Delay"];
    case kAudioUnitSubType_Reverb2:
    case kAudioUnitSubType_MatrixReverb:
        return @[@"Reverb"];
    case kAudioUnitSubType_Distortion:
        return @[@"Distortion"];
    case kAudioUnitSubType_Pitch:
    case kAudioUnitSubType_NewTimePitch:
        return @[@"Pitch Shift"];
    default:
        return @[];
    }
}

void scanAU(NSMutableArray *results) {
    for (auto type : {kAudioUnitType_Effect, kAudioUnitType_MusicEffect}) {
        AudioComponentDescription match{type, 0, 0, 0, 0};
        AudioComponent component = nullptr;
        while ((component = AudioComponentFindNext(component, &match))) {
            AudioComponentDescription d{};
            CFStringRef label = nullptr;
            if (AudioComponentGetDescription(component, &d) || AudioComponentCopyName(component, &label) || !label) {
                continue;
            }

            NSString *full = CFBridgingRelease(label);
            NSArray *parts = [full componentsSeparatedByString:@": "];
            [results addObject:@{@"format":@"AU", @"key":identifier(d), @"name":parts.lastObject,
                                 @"vendor":parts.count > 1 ? parts.firstObject : @"", @"path":@"",
                                 @"categories":effectCategories(d)}];
        }
    }
}

namespace {
struct AU : Processor {
    AudioUnit unit = nullptr;
    StereoBuffer *source = nullptr;
    double rate = 0, position = 0;
    NSView *view = nil;
    id factory = nil;
    bool resizable = false;
    AudioComponentDescription description{};

    void releaseEditor() override {
        view = nil;
        factory = nil;
    }

    static void changed(void *, AudioUnit, AudioUnitPropertyID key, AudioUnitScope, AudioUnitElement) {
        notifyHelper(key == kAudioUnitProperty_Latency ? LATENCY_CHANGED : SETTINGS_CHANGED);
    }

    ~AU() override {
        releaseEditor();
        if (unit) {
            AudioUnitRemovePropertyListenerWithUserData(unit, kAudioUnitProperty_Latency, changed, this);
            AudioUnitRemovePropertyListenerWithUserData(unit, kAudioUnitProperty_PresentPreset, changed, this);
            AudioUnitUninitialize(unit);
            AudioComponentInstanceDispose(unit);
        }
    }

    /** Supply only the two prepared planar channels requested by the Audio Unit. */
    static OSStatus pull(void *data, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32,
                         UInt32 frames, AudioBufferList *buffers) {
        auto &self = *static_cast<AU *>(data);
        if (!self.source || !buffers || buffers->mNumberBuffers != 2 || frames > MAX_FRAMES) {
            return kAudio_ParamError;
        }

        for (int c = 0; c < 2; ++c) {
            auto &buffer = buffers->mBuffers[c];
            if (buffer.mData) {
                if (buffer.mDataByteSize < frames * sizeof(float)) {
                    return kAudio_ParamError;
                }
                memcpy(buffer.mData, self.source->channels[c], frames * sizeof(float));
            } else {
                buffer.mData = self.source->channels[c];
            }
            buffer.mDataByteSize = frames * sizeof(float);
        }
        return noErr;
    }

    bool prepare(AudioComponent component, double hz) {
        rate = hz;
        if (!component || AudioComponentInstanceNew(component, &unit)) {
            return false;
        }

        AudioUnitAddPropertyListener(unit, kAudioUnitProperty_Latency, changed, this);
        AudioUnitAddPropertyListener(unit, kAudioUnitProperty_PresentPreset, changed, this);
        AudioComponentGetDescription(component, &description);
        UInt32 maxFrames = MAX_FRAMES;
        AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0,
                             &maxFrames, sizeof(maxFrames));
        AudioStreamBasicDescription format{hz, kAudioFormatLinearPCM,
            kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, 2, 32, 0};
        for (auto scope : {kAudioUnitScope_Input, kAudioUnitScope_Output}) {
            if (AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, scope, 0, &format, sizeof(format))) {
                return false;
            }
        }

        AURenderCallbackStruct cb{pull, this};
        return !AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                     &cb, sizeof(cb)) && !AudioUnitInitialize(unit);
    }

    bool render(StereoBuffer &input, StereoBuffer &output, unsigned count) override {
        struct { UInt32 count; AudioBuffer buffers[2]; } list{2, {{1, count * 4, output.left}, {1, count * 4, output.right}}};
        source = &input;
        AudioTimeStamp time{};
        time.mFlags = kAudioTimeStampSampleTimeValid;
        time.mSampleTime = position;
        position += count;
        AudioUnitRenderActionFlags flags = 0;
        auto result = AudioUnitRender(unit, &flags, &time, 0, count, reinterpret_cast<AudioBufferList *>(&list));
        source = nullptr;
        return result == noErr;
    }

    unsigned latency() override {
        double seconds = 0;
        UInt32 bytes = sizeof(seconds);
        AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, 0, 0, &seconds, &bytes);
        return unsigned(std::round(std::clamp(seconds * rate, 0.0, rate * 4)));
    }

    NSView *editor() override {
        if (view) {
            return view;
        }

        UInt32 size = 0;
        if (AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_CocoaUI, 0, 0, &size, nullptr) ||
            size < sizeof(AudioUnitCocoaViewInfo)) {
            return nil;
        }

        std::vector<char> storage(size);
        auto info = reinterpret_cast<AudioUnitCocoaViewInfo *>(storage.data());
        if (AudioUnitGetProperty(unit, kAudioUnitProperty_CocoaUI, 0, 0, info, &size)) {
            return nil;
        }

        NSURL *url = CFBridgingRelease(info->mCocoaAUViewBundleLocation);
        NSBundle *bundle = [NSBundle bundleWithURL:url];
        [bundle load];
        for (unsigned i = 0; i < (size - sizeof(CFURLRef)) / sizeof(CFStringRef); ++i) {
            NSString *name = CFBridgingRelease(info->mCocoaAUViewClass[i]);
            if (!view) {
                factory = [[[bundle classNamed:name] alloc] init];
                view = [(id<AUCocoaUIBase>)factory uiViewForAudioUnit:unit withSize:NSZeroSize];
                auto axes = NSViewWidthSizable | NSViewHeightSizable;
                // Pro-Q 4 has its own sizing grip and reports a fixed AppKit mask.
                bool proQ = description.componentManufacturer == 'FabF' && description.componentSubType == 'FQ4p';
                bool flexible = (view.autoresizingMask & axes) == axes;
                // RX 11 wraps a fixed-size drawing surface in a flexible container.
                resizable = proQ || (flexible && description.componentManufacturer != 'iZtp');
            }
        }
        return view;
    }

    bool canResize() override { return resizable; }
    void resizeEditor(NSSize size) override { [view setFrameSize:size]; }

    NSData *save() override {
        CFPropertyListRef data = nullptr;
        UInt32 size = sizeof(data);
        if (AudioUnitGetProperty(unit, kAudioUnitProperty_ClassInfo, 0, 0, &data, &size) || !data) {
            return nil;
        }
        return [NSPropertyListSerialization dataWithPropertyList:CFBridgingRelease(data)
                           format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    }

    bool restore(NSData *data) override {
        id list = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
        CFPropertyListRef value = (__bridge CFPropertyListRef)list;
        return list && !AudioUnitSetProperty(unit, kAudioUnitProperty_ClassInfo, 0, 0, &value, sizeof(value));
    }

    std::vector<Control> controls() override {
        UInt32 size = 0;
        AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_ParameterList, 0, 0, &size, nullptr);
        std::vector<Control> result;
        std::vector<AudioUnitParameterID> ids(size / sizeof(AudioUnitParameterID));
        AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterList, 0, 0, ids.data(), &size);
        for (auto id : ids) {
            AudioUnitParameterInfo info{};
            size = sizeof(info);
            if (AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, 0, id, &info, &size)) {
                continue;
            }

            NSString *name = @(info.name);
            if (info.flags & kAudioUnitParameterFlag_HasCFNameString) {
                name = (info.flags & kAudioUnitParameterFlag_CFNameRelease)
                    ? CFBridgingRelease(info.cfNameString) : (__bridge NSString *)info.cfNameString;
            }

            if (!(info.flags & kAudioUnitParameterFlag_IsWritable) ||
                !(info.flags & kAudioUnitParameterFlag_IsReadable) || info.maxValue <= info.minValue) {
                continue;
            }

            NSString *unit = @"";
            switch (info.unit) {
                case kAudioUnitParameterUnit_Decibels: unit = @"dB"; break;
                case kAudioUnitParameterUnit_Hertz: unit = @"Hz"; break;
                case kAudioUnitParameterUnit_Percent: unit = @"%"; break;
                case kAudioUnitParameterUnit_Seconds: unit = @"s"; break;
                case kAudioUnitParameterUnit_Milliseconds: unit = @"ms"; break;
                default: break;
            }

            bool stepped = info.unit == kAudioUnitParameterUnit_Boolean || info.unit == kAudioUnitParameterUnit_Indexed;
            result.push_back({id, name, info.minValue, info.maxValue, info.defaultValue, stepped ? 1.0 : 0.0, unit});
        }
        return result;
    }

    double readValue(uint32_t id) override {
        AudioUnitParameterValue value = 0;
        return AudioUnitGetParameter(unit, id, 0, 0, &value) ? NAN : value;
    }

    bool writeValue(uint32_t id, double value) override {
        return !AudioUnitSetParameter(unit, id, 0, 0, value, 0);
    }

    NSString *displayValue(uint32_t id, double value) override {
        AudioUnitParameterValue number = value;
        AudioUnitParameterStringFromValue query{id, &number, nullptr};
        UInt32 size = sizeof(query);
        if (AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterStringFromValue, 0, 0, &query, &size)) {
            return nil;
        }
        return CFBridgingRelease(query.outString);
    }

    bool changeParameter() override {
        auto list = controls();
        return !list.empty() && writeValue(list.front().id, list.front().maximum);
    }
};
}

Instance createAU(NSString *key, double rate) {
    AudioComponentDescription d{};
    if (sscanf(key.UTF8String, "%8x%8x%8x", &d.componentType, &d.componentSubType, &d.componentManufacturer) != 3) {
        return {};
    }

    auto processor = std::make_unique<AU>();
    if (!processor->prepare(AudioComponentFindNext(nullptr, &d), rate)) {
        return {};
    }
    return processor;
}
