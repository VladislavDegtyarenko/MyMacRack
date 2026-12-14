#include "Processor.hpp"
#import <AudioToolbox/AudioToolbox.h>
#import <AudioUnit/AUCocoaUIView.h>

/** Match components using the stable type, subtype and manufacturer codes. */
static NSString *identifier(AudioComponentDescription d) {
    return [NSString stringWithFormat:@"%08x%08x%08x", d.componentType, d.componentSubType, d.componentManufacturer];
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
                                 @"vendor":parts.count > 1 ? parts.firstObject : @"", @"path":@""}];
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

    ~AU() override {
        view = nil;
        factory = nil;
        if (unit) {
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

    bool changeParameter() override {
        UInt32 size = 0;
        AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_ParameterList, 0, 0, &size, nullptr);
        std::vector<AudioUnitParameterID> ids(size / 4);
        AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterList, 0, 0, ids.data(), &size);
        for (auto id : ids) {
            AudioUnitParameterInfo info{};
            size = sizeof(info);
            if (!AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, 0, id, &info, &size) &&
                (info.flags & kAudioUnitParameterFlag_IsWritable) && info.maxValue > info.minValue) {
                return !AudioUnitSetParameter(unit, id, 0, 0, info.minValue + 0.3f * (info.maxValue - info.minValue), 0);
            }
        }
        return false;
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
