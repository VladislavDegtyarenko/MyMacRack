#include "../Helper/Chain.hpp"
#include <cassert>

/** Exercise real processors through the same path as a plugin without an editor. */
struct Headless : Processor {
    Instance effect;
    NSView *editor() override { return nil; }
    bool showEditor() override { abort(); }
    void hideEditor() override { abort(); }
    std::vector<Control> controls() override { return effect->controls(); }
    double readValue(uint32_t id) override { return effect->readValue(id); }
    bool writeValue(uint32_t id, double value) override { return effect->writeValue(id, value); }
    NSString *displayValue(uint32_t id, double value) override { return effect->displayValue(id, value); }
    NSData *save() override { return effect->save(); }
    bool restore(NSData *data) override { return effect->restore(data); }
    bool changeParameter() override { return effect->changeParameter(); }
    bool render(StereoBuffer &in, StereoBuffer &out, unsigned frames) override {
        return effect->render(in, out, frames);
    }
};

/** Find an AppKit control without assuming a specific view order. */
static NSView *findView(NSView *view, Class type) {
    if ([view isKindOfClass:type]) {
        return view;
    }

    for (NSView *child in view.subviews) {
        if (NSView *match = findView(child, type)) {
            return match;
        }
    }
    return nil;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        NSMutableArray *results = [NSMutableArray array];
        NSString *format = @(argv[1]);
        bool nativeMissing = [format isEqual:@"AUReverb2"];
        bool isAU = nativeMissing || [format isEqual:@"AU"];
        if (isAU) {
            scanAU(results);
        } else if ([format isEqual:@"CLAP"]) {
            scanCLAP(@"/Library/Audio/Plug-Ins/CLAP/FabFilter Pro-C 3.clap", results);
        } else {
            scanVST(@"/Library/Audio/Plug-Ins/VST3/ValhallaSupermassive.vst3", results);
        }

        for (NSDictionary *desc in results) {
            if (isAU && ![desc[@"name"] isEqual:(nativeMissing ? @"AUReverb2" : @"AULowpass")]) {
                continue;
            }

            Slot slot;
            auto wrapper = std::make_unique<Headless>();
            wrapper->effect = instantiate(desc, 44100);
            assert(wrapper->effect);
            auto &effect = *wrapper->effect;
            NSLog(@"Testing %@", desc[@"name"]);
            if (nativeMissing) {
                assert(!effect.editor());
                NSLog(@"No native AU view");
                slot.plugin = std::move(wrapper->effect);
            } else {
                slot.plugin = std::move(wrapper);
            }
            auto controls = effect.controls();
            assert(!controls.empty());
            assert(slot.open(desc[@"name"]));
            auto table = (NSTableView *)findView(slot.window.contentView, NSTableView.class);
            assert(table.numberOfRows > 0);
            NSView *root = slot.window.contentView;
            [root layoutSubtreeIfNeeded];
            NSBitmapImageRep *bitmap = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
            [root cacheDisplayInRect:root.bounds toBitmapImageRep:bitmap];
            [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithFormat:@"build/%@.png", format] atomically:YES];
            auto search = (NSSearchField *)findView(slot.window.contentView, NSSearchField.class);
            search.stringValue = [format isEqual:@"CLAP"] ? @"Threshold" : controls.front().name;
            [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification object:search];
            assert(table.numberOfRows > 0 && table.numberOfRows < (NSInteger)controls.size());
            auto cell = [table viewAtColumn:0 row:0 makeIfNecessary:YES];
            auto slider = (NSSlider *)findView(cell, NSSlider.class);
            assert(slider);
            auto &c = controls[slider.identifier.integerValue];
            assert([c.name localizedCaseInsensitiveContainsString:search.stringValue]);
            double target = effect.readValue(c.id) == c.minimum ? c.maximum : c.minimum;
            slider.doubleValue = target;
            assert([slider sendAction:slider.action to:slider.target]);
            assert(fabs(effect.readValue(c.id) - target) < 0.0001);
            auto state = effect.save();
            assert(state.length);
            auto fresh = instantiate(desc, 44100);
            assert(fresh && fresh->restore(state));
            StereoBuffer in, out;
            StereoBuffer reference;
            auto original = instantiate(desc, 44100);
            double difference = 0;
            for (int i = 0; i < 128; ++i) {
                for (int j = 0; j < 512; ++j) {
                    in.right[j] = in.left[j] = 0.3 * sin((i * 512 + j) * 0.35);
                }

                assert(fresh->render(in, out, 512));
                assert(original->render(in, reference, 512));
                fresh->idle();
                original->idle();
                for (int j = 0; j < 512; ++j) {
                    difference += fabs(out.left[j] - reference.left[j]);
                }
            }

            NSLog(@"Signal difference %f", difference);
            assert(std::isfinite(difference) && difference > 1);
            NSLog(@"%@ target %f actual %f", c.name, target, fresh->readValue(c.id));
            assert(fabs(fresh->readValue(c.id) - target) < 0.0001);
            auto reset = (NSButton *)findView(cell, NSButton.class);
            [reset performClick:nil];
            assert(fabs(effect.readValue(c.id) - c.initial) < 0.0001);
            [slot.window performClose:nil];
            assert(slot.open(desc[@"name"]));
            return 0;
        }
    }
    return 1;
}
