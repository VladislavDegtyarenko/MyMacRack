#include "../Helper/Chain.hpp"

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        NSMutableArray *results = [NSMutableArray array];
        NSString *format = @(argv[1]);
        if ([format isEqual:@"AU"]) {
            scanAU(results);
        } else if ([format isEqual:@"CLAP"]) {
            scanCLAP(@"/Library/Audio/Plug-Ins/CLAP/FabFilter Pro-C 3.clap", results);
        } else {
            scanVST(@"/Library/Audio/Plug-Ins/VST3/ValhallaSupermassive.vst3", results);
        }

        for (NSDictionary *desc in results) {
            if ([format isEqual:@"AU"] && ![desc[@"name"] containsString:@"Pro-Q 4"]) {
                continue;
            }

            NSLog(@"Testing %@", desc);
            Slot slot;
            auto &plugin = slot.plugin;
            plugin = instantiate(desc, 44100);
            if (!plugin) {
                return 2;
            }

            auto in = std::make_unique<StereoBuffer>();
            auto out = std::make_unique<StereoBuffer>();
            for (int i = 0; i < 512; ++i) {
                in->left[i] = 0.1 * sin(i * 0.21);
                in->right[i] = 0.05 * cos(i * 0.18);
            }

            double sum = 0;
            for (int i = 0; i < 100; ++i) {
                if (!plugin->render(*in, *out, 512)) {
                    return 3;
                }
                for (int n = 0; n < 512; ++n) {
                    sum += fabs(out->left[n]) + fabs(out->right[n]);
                }
            }

            auto state = plugin->save();
            bool changed = plugin->changeParameter();
            plugin->render(*in, *out, 512);
            bool restored = state.length && plugin->restore(state);
            NSLog(@"Signal %.2f latency %u state %lu changed %d restored %d", sum, plugin->latency(),
                  (unsigned long)state.length, changed, restored);
            if (!slot.open(desc[@"name"])) {
                return 4;
            }

            auto window = slot.window;
            for (int i = 0; i < 12; ++i) {
                plugin->idle();
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
            }

            const auto SIZE = plugin->editor().frame.size;
            NSLog(@"Editor %@", NSStringFromSize(SIZE));
            [window restoreTopLeft:NSMakePoint(-100000, 100000)];
            NSRect bounds = NSScreen.mainScreen.visibleFrame;
            if (NSMinX(window.frame) != NSMinX(bounds) || NSMaxY(window.frame) != NSMaxY(bounds)) {
                return 7;
            }

            auto controls = plugin->controls();
            if (controls.empty()) {
                return 8;
            }
            const auto &CONTROL = controls.front();
            const auto BEFORE = plugin->readValue(CONTROL.id);
            const auto VALUE = BEFORE == CONTROL.minimum ? CONTROL.maximum : CONTROL.minimum;
            if (!plugin->writeValue(CONTROL.id, VALUE) || !plugin->render(*in, *out, 512)) {
                return 8;
            }
            const auto EXPECTED = plugin->readValue(CONTROL.id);
            if (!std::isfinite(EXPECTED) || EXPECTED == BEFORE) {
                return 9;
            }

            auto processor = plugin.get();
            for (int pass = 0; pass < 3; ++pass) {
                auto previous = slot.window;
                [previous restoreTopLeft:NSMakePoint(NSMinX(bounds) + 18 + pass, NSMaxY(bounds) - 24)];
                auto point = slot.position();
                [previous performClose:nil];
                if (previous.visible || previous.shown) {
                    return 6;
                }
                if (pass != 1) {
                    slot.releaseClosedEditor();
                    if (slot.window || ![slot.position() isEqual:point]) {
                        return 10;
                    }
                }
                if (!plugin->render(*in, *out, 512) || !slot.open(desc[@"name"])) {
                    return 11;
                }
                auto current = slot.window;
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
                slot.releaseClosedEditor();
                if (current == previous || !slot.open(desc[@"name"]) || slot.window != current ||
                    !current.visible || !current.onActiveSpace || ![slot.position() isEqual:point] ||
                    ![plugin->editor() isDescendantOf:current.contentView] ||
                    !NSEqualSizes(current.contentView.bounds.size, plugin->editor().frame.size)) {
                    return 12;
                }
                plugin->idle();
                if (processor != plugin.get() || !plugin->render(*in, *out, 512) ||
                    !(fabs(plugin->readValue(CONTROL.id) - EXPECTED) < 0.0001)) {
                    return 13;
                }
            }
            [slot.window performClose:nil];
            slot.releaseClosedEditor();
            auto saved = plugin->save();
            auto fresh = instantiate(desc, 44100);
            if (!saved.length || !fresh || !fresh->restore(saved) || !fresh->render(*in, *out, 512) ||
                !(fabs(fresh->readValue(CONTROL.id) - EXPECTED) < 0.0001)) {
                return 14;
            }
            NSLog(@"PASS three reopenings, unchanged processor, position and saved parameter");
            return sum > 0 && std::isfinite(sum) && changed && restored && SIZE.width > 0 ? 0 : 5;
        }
        return 1;
    }
}
