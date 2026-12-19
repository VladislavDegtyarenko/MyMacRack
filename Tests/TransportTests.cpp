#include "../Sources/Audio/Transport.hpp"
#include <cassert>
#include <cstdio>
#include <memory>

int main() {
    auto link = std::make_unique<mymacrack::Transport>();
    float samples[2]{0.25, -0.5};
    for (unsigned n = 0; n < 128; ++n) {
        samples[0] = n;
        samples[1] = -0.5;
        link->exchange(samples, 1, 48000, n);
        if (n < 2 || n == 9 || n == 10 || n == 11 || n == 12) {
            assert(!samples[0] && !samples[1]);
        } else {
            assert(samples[0] == n - 2 && samples[1] == -0.5);
        }

        if (n == 7 || n == 8 || n == 9) {
            continue;
        }

        if (n == 10) {
            link->route.fetch_add(1);
        }

        while (auto block = link->input.front()) {
            *link->output.reserve() = *block;
            link->output.publish();
            link->input.pop();
        }
    }
    assert(link->misses == 4);
    puts("PASS IPC deadline, stale route, late blocks, stereo and queue wrap");
}
