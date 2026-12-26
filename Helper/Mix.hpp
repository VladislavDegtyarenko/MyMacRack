#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <vector>

/** Delay only the dry copy. Both bypass and wet changes use a five millisecond ramp. */
class Mix {
    std::vector<std::array<float, 2>> history;
    unsigned cursor = 0;
    float current = 1;
    float step = 1;
public:
    std::atomic<float> target{1};

    void prepare(unsigned latency, double rate, float initial) {
        history.assign(latency, {0, 0});
        cursor = 0;
        current = initial;
        target = initial;
        step = float(1 / (0.005 * rate));
    }

    void blend(float **dry, float **wet, unsigned frames) {
        float goal = target.load();
        if (goal == 0 && current == 0 && history.empty()) {
            return;
        }

        for (unsigned i = 0; i < frames; ++i) {
            current += std::clamp(goal - current, -step, step);
            for (int c = 0; c < 2; ++c) {
                float sample = dry[c][i];
                if (!history.empty()) {
                    std::swap(sample, history[cursor][c]);
                }

                dry[c][i] = current == 0 ? sample : sample * (1 - current) + wet[c][i] * current;
            }

            if (++cursor >= history.size()) {
                cursor = 0;
            }
        }
    }

    unsigned latency() const { return unsigned(history.size()); }
    bool isDry() const { return current == 0; }
    void settleDry() { current = 0; }
};
