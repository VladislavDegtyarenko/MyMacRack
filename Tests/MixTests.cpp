#include "../Helper/GlobalBypass.hpp"
#include <cassert>
#include <cstdio>

/** Record repeated transitions with a mock effect that delays and attenuates a stereo signal. */
static void checkGlobalBypass(unsigned latency, BypassMode mode) {
    constexpr unsigned FRAMES = 128;
    constexpr unsigned BLOCKS_PER_PHASE = 12;
    constexpr unsigned BLOCKS = 5 * BLOCKS_PER_PHASE;
    GlobalBypass bypass;
    Mix effectDelay;
    bypass.prepare(latency, 48000, BypassMode::active);
    effectDelay.prepare(latency, 48000, 0);

    float input[2][FRAMES]{};
    float processed[2][FRAMES]{};
    float *dry[]{input[0], input[1]};
    float *wet[]{processed[0], processed[1]};
    auto signal = [](unsigned frame) { return 0.4f + 0.1f * std::sin(frame * 0.019f); };
    std::vector<float> recording;
    for (unsigned block = 0; block < BLOCKS; ++block) {
        const unsigned PHASE = block / BLOCKS_PER_PHASE;
        const bool BYPASSED = PHASE % 2 == 1;
        const bool SETTLED = block % BLOCKS_PER_PHASE >= 6;
        bool rendered = false;
        for (unsigned i = 0; i < FRAMES; ++i) {
            input[0][i] = signal(block * FRAMES + i);
            input[1][i] = -input[0][i];
        }

        assert(bypass.process(BYPASSED ? mode : BypassMode::active, dry, wet, FRAMES, [&] {
            rendered = true;
            for (unsigned i = 0; i < FRAMES; ++i) {
                processed[0][i] = input[0][i] * 0.5f;
                processed[1][i] = input[1][i] * 0.5f;
            }
            effectDelay.blend(wet, dry, FRAMES);
            return true;
        }));
        if (SETTLED) {
            assert(rendered != BYPASSED);
        }

        for (unsigned i = 0; i < FRAMES; ++i) {
            const unsigned FRAME = block * FRAMES + i;
            const bool DIRECT = bypass.usesUndelayedInput();
            const float SAMPLE = DIRECT ? signal(FRAME) : input[0][i];
            recording.push_back(SAMPLE);
            assert(DIRECT || input[1][i] == -SAMPLE);
            if (mode == BypassMode::undelayed && PHASE > 0 && !BYPASSED && FRAME % (BLOCKS_PER_PHASE * FRAMES) < latency) {
                assert(DIRECT);
            }

            if (FRAME < latency) {
                continue;
            }

            const float EXPECTED_DRY = signal(FRAME - latency);
            assert(SAMPLE > 0.14f);
            if (mode == BypassMode::dry) {
                assert(!DIRECT);
                assert(SAMPLE <= EXPECTED_DRY + 0.00001f && SAMPLE >= EXPECTED_DRY * 0.5f - 0.00001f);
                if (FRAME > latency) {
                    assert(std::abs(SAMPLE - recording[FRAME - 1]) < 0.003f);
                }
            }

            if (SETTLED) {
                const bool EXPECT_DIRECT = BYPASSED && mode == BypassMode::undelayed;
                const float EXPECTED = EXPECT_DIRECT ? signal(FRAME) : EXPECTED_DRY * (BYPASSED ? 1 : 0.5f);
                assert(DIRECT == EXPECT_DIRECT && std::abs(SAMPLE - EXPECTED) < 0.00001f);
            }
        }
    }
}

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
    for (unsigned latency : {0u, 317u}) {
        checkGlobalBypass(latency, BypassMode::dry);
        checkGlobalBypass(latency, BypassMode::undelayed);
    }
    puts("PASS repeated stereo global bypass transitions with 0 and 317 frames of plug-in delay");
}
