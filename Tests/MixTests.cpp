#include "../Helper/Mix.hpp"
#include <cassert>
#include <cstdio>

int main() {
    Mix mix;
    float source[2][512]{};
    float result[2][512]{};
    float *in[]{source[0], source[1]};
    float *out[]{result[0], result[1]};
    for (float wet : {0.f, 0.5f, 1.f}) {
        std::fill_n(source[0], 512, 0.f);
        source[0][0] = 1;
        result[0][37] = 0.5;
        mix.prepare(37, 48000, wet);
        mix.blend(in, out, 512);
        assert(source[0][0] == 0 && source[0][37] == 1 - wet * 0.5);
    }

    mix.prepare(0, 48000, 1);
    mix.target = 0;
    std::fill_n(source[0], 512, 0.5f);
    std::fill_n(result[0], 512, 0.f);
    mix.blend(in, out, 512);
    assert(source[0][0] < 0.01 && std::abs(source[0][119] - 0.25) < 0.001 && source[0][250] == 0.5);
    puts("PASS 37-frame latency alignment, wet 0/50/100 and bypass ramp");
}
