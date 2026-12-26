// SPDX-License-Identifier: BSD-2-Clause-Patent
// Pure sampling math. One slot per elapsed second, never written to disk.
#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <math.h>

typedef struct { uint32_t user, system, nice, idle; } NUTicks;

// Delta of individual 32-bit Mach counters, including wrap. A missing interval
// (e.g. stopped tick accounting) must not look like a measured 0% load.
static inline double nuBusyPercent(NUTicks a, NUTicks b) {
    uint64_t busy = (uint32_t)(b.user-a.user);
    busy += (uint32_t)(b.system-a.system);
    busy += (uint32_t)(b.nice-a.nice);
    uint64_t total = busy + (uint32_t)(b.idle-a.idle);
    return total && total < INT32_MAX ? 100.0*busy/total : NAN;
}

enum { NUCapacity = 301 };
typedef enum { NUUnknown, NUSystem, NUEstimate, NUInput, NUInputEstimate } NUStream;
typedef struct { double stamp, watts; } NUPoint;
typedef struct {
    NUPoint data[NUCapacity];
    unsigned head, count;
    NUStream source;
} NUTrace;

static inline NUPoint nuAt(const NUTrace *h, unsigned i) {
    return h->data[(h->head + NUCapacity - h->count + i) % NUCapacity];
}

static inline void nuAppend(NUTrace *h, NUStream source, double stamp, double watts) {
    if (!isfinite(stamp) || stamp < 0) return;
    bool replace = false;
    if (h->count) {
        double last = nuAt(h,h->count-1).stamp;
        if (h->source != source || stamp < last || stamp-last > 15) h->count = 0;
        else replace = floor(stamp) == floor(last);
    }
    h->source = source;
    if (source == NUUnknown) return;
    unsigned index = replace ? (h->head+NUCapacity-1)%NUCapacity : h->head;
    h->data[index] = (NUPoint){stamp, isfinite(watts) && watts>=0 ? watts : NAN};
    if (!replace) {
        h->head = (index+1)%NUCapacity;
        if (h->count < NUCapacity) h->count++;
    }
}

typedef struct { double peak, mean, seconds; unsigned first; } NUWindow;

// Trapezoidal time mean: a 1s panel sample must not get the same weight
// as a 10s menu sample. Missing or off-window intervals contribute nothing.
static inline NUWindow nuWindow(const NUTrace *h, double span) {
    NUWindow w = {.peak=NAN, .mean=NAN};
    if (!h->count) return w;
    double start=nuAt(h,h->count-1).stamp-span, area=0;
    while (w.first<h->count && nuAt(h,w.first).stamp<start) w.first++;
    for (unsigned i=w.first;i<h->count;i++) {
        NUPoint b=nuAt(h,i);
        if (!isfinite(b.watts)) continue;
        w.peak=fmax(w.peak,b.watts);
        if (i==w.first) continue;
        NUPoint a=nuAt(h,i-1);
        if (!isfinite(a.watts)) continue;
        w.seconds+=b.stamp-a.stamp;
        area+=(a.watts+b.watts)*.5*(b.stamp-a.stamp);
    }
    if (w.seconds>0) w.mean=area/w.seconds;
    return w;
}
