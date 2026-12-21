#pragma once
#include <AudioToolbox/AudioToolbox.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Bridge Bridge;
enum { SPECTRUM_FRAMES = 8192 };
typedef struct {
    float peak[2], rms[2];
    uint64_t captured, rendered, underruns, overruns, misses;
    uint64_t inputActivity;
    bool invalidLayout;
} Levels;

OSStatus bridgeAttach(Bridge *, AudioObjectID, AudioDeviceIOProcID *);
AURenderCallbackStruct bridgeCallback(Bridge *);
void *transportCreate(const char *name);
void transportRelease(void *, const char *name);
void transportUpdate(void *, uint64_t revision);
void transportApprove(void *, uint64_t revision, uint32_t device);
void bridgeDevice(Bridge *, uint32_t device);
void bridgeConnect(Bridge *, void *);
void bridgeVolume(Bridge *, float);
void bridgeFadeOut(Bridge *);
Bridge *bridgeCreate(void);
void bridgeDestroy(Bridge *);
void bridgeSuspend(Bridge *);
void bridgeConfigure(Bridge *, double inputRate, double outputRate, uint32_t blockSize);
void bridgeSetWindow(Bridge *, uint32_t frames);
void bridgeResetMeters(Bridge *);
Levels bridgeStats(Bridge *);
Levels bridgeRead(Bridge *);
void bridgeSetMeterEnabled(Bridge *, bool);
void bridgeSetSpectrumFrames(Bridge *, uint32_t frames);
bool bridgeReadSpectrum(Bridge *, float *interleaved, uint32_t frames);
OSStatus bridgeCapture(AudioObjectID, const AudioTimeStamp *, const AudioBufferList *, const AudioTimeStamp *,
                       AudioBufferList *, const AudioTimeStamp *, void *);
OSStatus bridgeRender(void *, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *);

#ifdef __cplusplus
}
#endif
