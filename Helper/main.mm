#include "Chain.hpp"
#include <fcntl.h>
#include <servers/bootstrap.h>
#include <sys/mman.h>

/** Isolate protocol messages from text printed by third-party libraries. */
static void sendMessage(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    printf("MYMACRACK %.*s\n", int(data.length), static_cast<const char *>(data.bytes));
    fflush(stdout);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) {
            return 1;
        }

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        if (argv[1][0] != '/' || [@(argv[1]) hasSuffix:@".clap"] || [@(argv[1]) hasSuffix:@".vst3"]) {
            NSString *path = @(argv[1]);
            NSMutableArray *results = [NSMutableArray array];
            if ([path isEqual:@"AU"]) {
                scanAU(results);
            } else if ([path hasSuffix:@".clap"]) {
                scanCLAP(path, results);
            } else {
                scanVST(path, results);
            }

            sendMessage(results);
            return 0;
        }

        int fd = shm_open(argv[1], O_RDWR, 0);
        if (fd < 0) {
            return 2;
        }
        // The parent owns this name across helper restarts.
        void *mapping = mmap(nullptr, sizeof(mymacrack::Transport), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        close(fd);
        if (mapping == MAP_FAILED) {
            return 3;
        }

        semaphore_t signal = MACH_PORT_NULL;
        if (bootstrap_look_up(bootstrap_port, argv[1], &signal) != KERN_SUCCESS) {
            return 4;
        }

        auto chain = new Chain(static_cast<mymacrack::Transport *>(mapping), signal);
        __block NSString *failure = nil;
        __block bool dirty = false;
        helperEvents = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_OR, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(helperEvents, ^{
            const auto FLAGS = dispatch_source_get_data(helperEvents);
            if ((FLAGS & SETTINGS_CHANGED) && !dirty) {
                dirty = true;
                sendMessage(@{@"dirty":@YES});
            }

            if (!(FLAGS & (SERVICE_CHAIN | LATENCY_CHANGED))) {
                return;
            }

            if (NSString *issue = chain->idle(FLAGS & LATENCY_CHANGED)) {
                failure = issue;
                sendMessage(@{@"error":issue});
            }
        });
        dispatch_activate(helperEvents);
        // Some native editors apply presets without notifying their host.
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp |
            NSEventMaskKeyUp | NSEventMaskScrollWheel | NSEventMaskLeftMouseDragged handler:^NSEvent *(NSEvent *event) {
            if (event.type == NSEventTypeLeftMouseDragged || event.type == NSEventTypeScrollWheel) {
                notifyHelper(SETTINGS_CHANGED);
            } else {
                notifyHelper(SETTINGS_CHANGED | LATENCY_CHANGED);
            }
            return event;
        }];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            char *line = nullptr;
            size_t capacity = 0;
            while (getline(&line, &capacity, stdin) > 0) {
                @autoreleasepool {
                    NSData *bytes = [NSData dataWithBytes:line length:strlen(line)];
                    NSDictionary *command = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
                    if (!command) {
                        continue;
                    }
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        if (command[@"snapshot"]) {
                            dirty = false;
                            NSMutableDictionary *positions = [NSMutableDictionary dictionary];
                            NSMutableArray *deferred = [NSMutableArray array];
                            NSDictionary *states = chain->snapshot(positions, deferred);
                            sendMessage(@{@"snapshot":command[@"snapshot"], @"states":states,
                                          @"positions":positions, @"deferred":deferred});
                            return;
                        }

                        // Auto-open must not replace a failed load with a generic editor error.
                        if (!command[@"open"]) {
                            failure = chain->configure(command);
                        }
                        NSString *issue = command[@"open"] && !failure ? chain->open(command) : failure;
                        sendMessage(@{@"error":issue ?: @"", @"revision":command[@"revision"] ?: @0, @"missing":chain->unavailable()});
                    });
                }
            }
            free(line);
            dispatch_async(dispatch_get_main_queue(), ^{
                dispatch_source_cancel(helperEvents);
                delete chain;
                mach_port_deallocate(mach_task_self(), signal);
                [NSApp terminate:nil];
            });
        });
        [NSApp run];
    }
    return 0;
}
