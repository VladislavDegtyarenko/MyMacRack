#pragma once
#import <Cocoa/Cocoa.h>
#include "../Sources/Audio/Transport.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <memory>
#include <vector>

// One source lives for the helper's lifetime. Merge flags without scheduling a block per event.
enum HelperEvent : unsigned long { SERVICE_CHAIN = 1, LATENCY_CHANGED = 2, SETTINGS_CHANGED = 4 };
inline dispatch_source_t helperEvents;
inline void notifyHelper(unsigned long flags) {
    if (helperEvents) {
        dispatch_source_merge_data(helperEvents, flags);
    }
}

using mymacrack::MAX_FRAMES;
struct StereoBuffer {
    float left[MAX_FRAMES]{}, right[MAX_FRAMES]{};
    float *channels[2]{left, right};
};

struct Control {
    uint32_t id;
    NSString *name;
    double minimum, maximum, initial, step;
    NSString *unit = @"";
};

struct Processor {
    virtual std::vector<Control> controls() = 0;
    virtual double readValue(uint32_t) = 0;
    virtual bool writeValue(uint32_t, double) = 0;
    virtual NSString *displayValue(uint32_t, double) { return nil; }
    virtual ~Processor() = default;
    virtual bool render(StereoBuffer &, StereoBuffer &, unsigned) = 0;
    virtual unsigned latency() { return 0; }
    virtual NSView *editor() = 0;
    virtual bool showEditor() { return true; }
    virtual void hideEditor() {}
    virtual void releaseEditor() {}
    virtual bool canResize() { return false; }
    virtual NSSize adjustSize(NSSize size) { return size; }
    virtual void resizeEditor(NSSize) {}
    virtual NSData *save() = 0;
    virtual bool restore(NSData *) = 0;
    virtual bool changeParameter() = 0;
    virtual void idle() {}
};

using Instance = std::unique_ptr<Processor>;
Instance createAU(NSString *, double);
Instance createCLAP(NSString *, NSString *, double);
Instance createVST(NSString *, NSString *, double);

void scanAU(NSMutableArray *);
void scanCLAP(NSString *, NSMutableArray *);
void scanVST(NSString *, NSMutableArray *);

/** Use the exact format and identifier, even when multiple formats share a name. */
inline Instance instantiate(NSDictionary *plugin, double rate) {
    NSString *format = plugin[@"format"];
    if ([format isEqual:@"AU"]) {
        return createAU(plugin[@"key"], rate);
    }

    if ([format isEqual:@"CLAP"]) {
        return createCLAP(plugin[@"path"], plugin[@"key"], rate);
    }

    return createVST(plugin[@"path"], plugin[@"key"], rate);
}

/** Load one selected macOS bundle. Keep its code resident for pending UI callbacks. */
inline CFBundleRef module(NSString *path) {
    static NSMutableDictionary *cache = [NSMutableDictionary dictionary];
    if (!cache[path]) {
        CFBundleRef bundle = CFBundleCreate(nullptr, (__bridge CFURLRef)[NSURL fileURLWithPath:path]);
        if (!bundle || !CFBundleLoadExecutable(bundle)) {
            if (bundle) {
                CFRelease(bundle);
            }
            return nullptr;
        }
        cache[path] = CFBridgingRelease(bundle);
    }
    return (__bridge CFBundleRef)cache[path];
}
