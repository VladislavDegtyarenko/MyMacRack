#pragma once
#include "Mix.hpp"

enum class BypassMode { active, dry, undelayed };

/** Match the whole chain's latency while fading to dry and while priming effects on return. */
class GlobalBypass {
    Mix mix;
    unsigned warmup = 0;
    bool direct = false;

public:
    void prepare(unsigned latency, double rate, BypassMode mode) {
        mix.prepare(latency, rate, mode == BypassMode::active ? 1 : 0);
        warmup = mode == BypassMode::active ? 0 : latency;
        direct = mode == BypassMode::undelayed;
    }

    /** Keep the dry delay line running even when the caller uses the undelayed input. */
    template <class Render>
    bool process(BypassMode mode, float **input, float **processed, unsigned frames, Render render) {
        const bool IS_ACTIVE = mode == BypassMode::active;
        const bool NEEDS_RENDER = IS_ACTIVE || !mix.isDry();
        if (NEEDS_RENDER && !render()) {
            return false;
        }

        const bool IS_WARMING = IS_ACTIVE && warmup > 0;
        direct = mix.isDry() && (mode == BypassMode::undelayed || (direct && IS_WARMING));
        if (IS_WARMING) {
            warmup -= std::min(warmup, frames);
        }

        mix.target = IS_ACTIVE && !IS_WARMING ? 1 : 0;
        mix.blend(input, processed, frames);
        if (!IS_ACTIVE && mix.isDry()) {
            warmup = mix.latency();
        }

        return true;
    }

    bool usesUndelayedInput() const { return direct; }
    bool isDry() const { return mix.isDry(); }

    /** Finish a fade when the route has stopped sending audio. */
    void settleWithoutInput(BypassMode mode) {
        mix.settleDry();
        warmup = mix.latency();
        direct = mode == BypassMode::undelayed;
    }
};
