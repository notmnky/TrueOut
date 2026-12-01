// TODSP — TrueOut's real-time DSP core.
// Everything called from the audio thread is allocation-free and lock-free
// (parameter hand-off uses a try-lock that never blocks the render callback).
#pragma once
#include <CoreAudio/CoreAudioTypes.h>

#define TO_MAX_BANDS 16
#define TO_MAX_CH 8

typedef struct {
    float b0, b1, b2, a1, a2;   // normalised (a0 == 1), Direct Form II transposed
} TOBiquad;

typedef struct {
    int count;                  // active bands, 0...TO_MAX_BANDS
    float preampLin;            // linear gain applied before the filters
    TOBiquad bq[TO_MAX_BANDS];
} TOParams;

typedef struct TOEngine TOEngine;

TOEngine *TOEngineCreate(void);
void TOEngineDestroy(TOEngine *e);

// Main thread. Takes effect at the start of the next render cycle.
void TOEngineSetParams(TOEngine *e, const TOParams *p);
// Main thread. 1 = bypass the filters (crossfaded, ~10 ms). The bypassed signal keeps
// the preamp, so EQ and RAW play at matched levels.
void TOEngineSetBypass(TOEngine *e, int bypass);
// Clears filter memory. Call only while the IOProc is stopped.
void TOEngineReset(TOEngine *e);

// Audio thread. Reads float32 PCM from the last populated buffer of `in` (the process
// tap; any interleaving) and writes float32 PCM to `out` (any buffer layout). Output channels beyond the input count
// repeat the input channels.
void TOEngineProcess(TOEngine *e, const AudioBufferList *in, AudioBufferList *out);
