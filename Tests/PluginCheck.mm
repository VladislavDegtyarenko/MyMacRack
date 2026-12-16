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

            auto view = plugin->editor();
            NSLog(@"Editor %@", NSStringFromSize(view.frame.size));
            [window restoreTopLeft:NSMakePoint(-100000, 100000)];
            NSRect bounds = NSScreen.mainScreen.visibleFrame;
            if (NSMinX(window.frame) != NSMinX(bounds) || NSMaxY(window.frame) != NSMaxY(bounds)) {
                return 7;
            }

            NSPoint origin = window.frame.origin;
            [window performClose:nil];
            if (window.visible || !slot.open(desc[@"name"]) || !slot.open(desc[@"name"]) ||
                slot.window != window || !NSEqualPoints(origin, window.frame.origin) || !window.visible || !window.onActiveSpace ||
                !NSEqualSizes(window.contentView.bounds.size, view.frame.size)) {
                return 6;
            }
            return sum > 0 && std::isfinite(sum) && changed && restored && view.frame.size.width > 0 ? 0 : 5;
        }
        return 1;
    }
}
