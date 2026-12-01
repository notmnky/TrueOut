#include "TODSP.h"
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct TOEngine {
    // Written by the main thread under `lock`, picked up by the audio thread.
    pthread_mutex_t lock;
    TOParams pending;
    atomic_int dirty;
    atomic_int bypass;

    // Owned by the audio thread.
    TOParams live;
    float z1[TO_MAX_CH][TO_MAX_BANDS];
    float z2[TO_MAX_CH][TO_MAX_BANDS];
    float wet;                  // 0 = dry (bypassed) ... 1 = fully processed
};

TOEngine *TOEngineCreate(void) {
    TOEngine *e = calloc(1, sizeof(TOEngine));
    if (!e) return NULL;
    pthread_mutex_init(&e->lock, NULL);
    e->live.preampLin = 1.0f;
    e->pending.preampLin = 1.0f;
    e->wet = 1.0f;
    return e;
}

void TOEngineDestroy(TOEngine *e) {
    if (!e) return;
    pthread_mutex_destroy(&e->lock);
    free(e);
}

void TOEngineSetParams(TOEngine *e, const TOParams *p) {
    pthread_mutex_lock(&e->lock);
    e->pending = *p;
    if (e->pending.count > TO_MAX_BANDS) e->pending.count = TO_MAX_BANDS;
    if (e->pending.count < 0) e->pending.count = 0;
    atomic_store_explicit(&e->dirty, 1, memory_order_release);
    pthread_mutex_unlock(&e->lock);
}

void TOEngineSetBypass(TOEngine *e, int bypass) {
    atomic_store_explicit(&e->bypass, bypass ? 1 : 0, memory_order_relaxed);
}

void TOEngineReset(TOEngine *e) {
    memset(e->z1, 0, sizeof(e->z1));
    memset(e->z2, 0, sizeof(e->z2));
    e->wet = atomic_load(&e->bypass) ? 0.0f : 1.0f;
}

static inline float softclip(float x) {
    // Transparent below 0.95, smoothly saturates towards 1.0 above it.
    const float t = 0.95f;
    float a = fabsf(x);
    if (a <= t) return x;
    float y = t + (1.0f - t) * tanhf((a - t) / (1.0f - t));
    return x < 0 ? -y : y;
}

typedef struct {
    float *ptr[TO_MAX_CH];
    unsigned stride[TO_MAX_CH];
    unsigned count;
    unsigned frames;
    int capped;                 // the buffers had more channels than TO_MAX_CH
} ChannelMap;

static void map_channels(const AudioBufferList *abl, ChannelMap *m) {
    m->count = 0;
    m->capped = 0;
    m->frames = 0xFFFFFFFFu;
    if (!abl) { m->frames = 0; return; }
    for (UInt32 b = 0; b < abl->mNumberBuffers; b++) {
        const AudioBuffer *buf = &abl->mBuffers[b];
        unsigned n = buf->mNumberChannels;
        if (n == 0 || buf->mData == NULL) continue;
        unsigned frames = buf->mDataByteSize / (unsigned)(sizeof(float) * n);
        if (frames < m->frames) m->frames = frames;
        for (unsigned k = 0; k < n; k++) {
            if (m->count == TO_MAX_CH) { m->capped = 1; break; }
            m->ptr[m->count] = (float *)buf->mData + k;
            m->stride[m->count] = n;
            m->count++;
        }
    }
    if (m->count == 0) m->frames = 0;
}

// The aggregate lists the output device's own input streams first (the AirPods or
// headset microphone) and the process tap last. Read only the tap: the last input
// buffer that carries data. Disabled streams arrive with mData == NULL.
static void map_tap(const AudioBufferList *abl, ChannelMap *m) {
    m->count = 0;
    m->capped = 0;
    m->frames = 0;
    if (!abl) return;
    for (int b = (int)abl->mNumberBuffers - 1; b >= 0; b--) {
        const AudioBuffer *buf = &abl->mBuffers[b];
        unsigned n = buf->mNumberChannels;
        if (n == 0 || buf->mData == NULL) continue;
        m->frames = buf->mDataByteSize / (unsigned)(sizeof(float) * n);
        for (unsigned k = 0; k < n && m->count < TO_MAX_CH; k++) {
            m->ptr[m->count] = (float *)buf->mData + k;
            m->stride[m->count] = n;
            m->count++;
        }
        return;
    }
}

static void zero_output(AudioBufferList *out) {
    for (UInt32 b = 0; b < out->mNumberBuffers; b++) {
        if (out->mBuffers[b].mData)
            memset(out->mBuffers[b].mData, 0, out->mBuffers[b].mDataByteSize);
    }
}

void TOEngineProcess(TOEngine *e, const AudioBufferList *in, AudioBufferList *out) {
    if (!out) return;

#if defined(__aarch64__)
    // Flush denormals to zero so decaying filter tails never hit the slow path.
    uint64_t fpcr;
    __asm__ volatile("mrs %0, fpcr" : "=r"(fpcr));
    __asm__ volatile("msr fpcr, %0" ::"r"(fpcr | (1ull << 24)));
#endif

    if (atomic_load_explicit(&e->dirty, memory_order_acquire) &&
        pthread_mutex_trylock(&e->lock) == 0) {
        e->live = e->pending;
        atomic_store_explicit(&e->dirty, 0, memory_order_relaxed);
        pthread_mutex_unlock(&e->lock);
    }

    ChannelMap im, om;
    map_tap(in, &im);
    map_channels(out, &om);
    if (om.count == 0) return;
    if (om.capped) zero_output(out);   // channels past TO_MAX_CH stay silent
    if (im.count == 0 || im.frames == 0) { zero_output(out); return; }

    const unsigned frames = im.frames < om.frames ? im.frames : om.frames;
    const float targetWet = atomic_load_explicit(&e->bypass, memory_order_relaxed) ? 0.0f : 1.0f;
    const float smooth = 0.0025f;   // ~8 ms time constant at 48 kHz
    const int bands = e->live.count;
    const float pre = e->live.preampLin;
    const TOBiquad *bq = e->live.bq;

    float wet = e->wet;
    for (unsigned f = 0; f < frames; f++) {
        wet += (targetWet - wet) * smooth;
        for (unsigned oc = 0; oc < om.count; oc++) {
            unsigned ic = oc < im.count ? oc : oc % im.count;
            float x = im.ptr[ic][f * im.stride[ic]];
            // RAW is level-matched (preamp only), so A/B compares tone, not loudness.
            float d = x * pre;
            float y = d;
            float *z1 = e->z1[oc], *z2 = e->z2[oc];
            for (int i = 0; i < bands; i++) {
                const TOBiquad c = bq[i];
                float o = c.b0 * y + z1[i];
                z1[i] = c.b1 * y - c.a1 * o + z2[i];
                z2[i] = c.b2 * y - c.a2 * o;
                y = o;
            }
            y = softclip(y);
            om.ptr[oc][f * om.stride[oc]] = d + wet * (y - d);
        }
    }
    e->wet = wet;

    // If the output asked for more frames than the tap delivered, pad with silence.
    if (frames < om.frames) {
        for (unsigned oc = 0; oc < om.count; oc++)
            for (unsigned f = frames; f < om.frames; f++)
                om.ptr[oc][f * om.stride[oc]] = 0.0f;
    }
}
