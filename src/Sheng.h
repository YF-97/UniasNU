// SPDX-License-Identifier: BSD-2-Clause-Patent
// Read each diagnostic once per sample. Never execute shell commands from the app.
#pragma once
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sys/sysctl.h>

static inline int nuRead(const char *name, char *buf, size_t cap) {
    size_t n = cap - 1;
    if (sysctlbyname(name, buf, &n, NULL, 0) || !n || n >= cap) {
        buf[0] = 0;
        return 0;
    }
    buf[n] = 0;
    return 1;
}

static inline const char *nuLine(const char *buf, const char *prefix) {
    while (buf && *buf) {
        if (!strncmp(buf, prefix, strlen(prefix))) return buf + strlen(prefix);
        buf = strchr(buf, '\n');
        if (buf) ++buf;
    }
    return NULL;
}

// Only accept complete fields on this line. -1 denotes missing or out of range.
static inline int nuField(const char *line, const char *key, int max) {
    if (!line) return -1;
    size_t len = strlen(key);
    while (*line && *line != '\n') {
        if (!strncmp(line, key, len) && line[len] >= '0' && line[len] <= '9') {
            char *end;
            long v = strtol(line + len, &end, 10);
            if (*end == '%') ++end;
            return (!*end || *end == ' ' || *end == '\n') && v <= max ? (int)v : -1;
        }
        line += strcspn(line, " \n");
        while (*line == ' ') ++line;
    }
    return -1;
}

static inline int nuInput(const char *buf, int *mv, int *ma) {
    const char *line = nuLine(buf, "charger: ");
    if (nuField(line,"on=",1) != 1) return 0;
    *mv = nuField(line,"mv=",30000);
    *ma = nuField(line,"ma=",15000);
    return *mv >= 2500 && *ma >= 0;
}

// A change of supply can precede the gauge update by a full polling period.
typedef struct { int seen, online, cycle, pending; double since; } NuGauge;
static inline int nuGaugeReady(NuGauge *g, int online, int cycle, double now) {
    if (cycle < 0) return 0;
    if (!g->seen || online || cycle != g->cycle) {
        g->since = now;
        g->pending = 0;
    }
    if (g->seen && g->online && !online) g->pending = 1;
    g->seen = 1;
    g->online = online;
    g->cycle = cycle;
    return !g->pending && now-g->since <= 95;
}
static inline int nuDischarge(const char *line, int *mv, int *ma) {
    if (!line || nuField(line,"usb=",1)!=0) return 0;
    *mv = nuField(line,"mv=",5500);
    *ma = -nuField(line,"ma=-",20000);
    return *mv >= 2500 && *ma < 0;
}

// CPU frequency snapshot v1 records one per-mille value per logical CPU.
// Only fall back to a complete, recent interval. No mixing of sample windows.
static inline int nuCoreSnapshot(const char *buf, double cores[8]) {
    const char *p = nuLine(buf, "cpu_busy_pm=");
    if (!p || nuField(buf,"version=",1)!=1 || nuField(buf,"available=",1)!=1 ||
        nuField(buf,"busy_valid=",1)!=1 || nuField(buf,"age_ns=",2000000000)<0) return 0;
    double result[8];
    for (int i=0; i<8; i++) {
        if (*p<'0' || *p>'9') return 0;
        char *end;
        long value = strtol(p,&end,10);
        if (value>1000 || (i<7 ? *end!=',' : (*end!='\n' && *end!='\0'))) return 0;
        result[i] = value/10.;
        p=end+1;
    }
    memcpy(cores,result,sizeof result);
    return 1;
}

// Parse an unsigned 64-bit integer value for a whole key=value token on this line.
// Returns 1 on success; 0 when missing, malformed, negative, or out of range.
static inline int nuFieldU64(const char *line, const char *key, uint64_t *out) {
    if (!line || !key || !*key || !out) return 0;
    size_t len = strlen(key);
    while (*line && *line != '\n' && *line != '\r') {
        while (*line == ' ' || *line == '\t') ++line;
        if (!*line || *line == '\n' || *line == '\r') break;
        if (!strncmp(line, key, len)) {
            const char *val = line + len;
            if (*val < '0' || *val > '9') return 0;
            char *end = NULL;
            errno = 0;
            unsigned long long v = strtoull(val, &end, 10);
            if (errno != 0 || end == val ||
                (*end && *end != ' ' && *end != '\t' && *end != '\r' && *end != '\n')) {
                return 0;
            }
            *out = (uint64_t)v;
            return 1;
        }
        line += strcspn(line, " \t\r\n");
    }
    return 0;
}

// Parse the monotonic swap-retire frame counter from kern.unixnu_disp_diag.
static inline int nuSwapRetires(const char *buf, uint64_t *retires) {
    return nuFieldU64(nuLine(buf, "[swap stats] "), "retires=", retires);
}

// Monotonic compositor frame-rate tracker backed by consecutive swap-retire counts.
// Besides the timer, a wake notice, a power event or a click can sample right after another sample: under 200 ms
// one retire quantizes to hundreds of fps, so the last reading is repeated and the baseline stays. Over 30 s
// (sleep, a closed panel) the retires belong to no refresh interval, so the tracker starts over.
#define kNuFpsMinIntervalNs 200000000ULL
#define kNuFpsMaxIntervalNs 30000000000ULL

typedef struct {
    int valid;
    int hasLast;
    uint64_t prevRetires;
    uint64_t prevNs;
    double lastFps;
} NuFps;

// The next sample starts over: the display slept or the session locked in between.
static inline void nuFpsReset(NuFps *state) {
    if (!state) return;
    state->valid = 0;
    state->hasLast = 0;
    state->prevRetires = 0;
    state->prevNs = 0;
    state->lastFps = 0.0;
}

// Computes average frame rate (retires / second) over the monotonic interval since the previous sample.
// The first sample, a counter rollback and a gap over kNuFpsMaxIntervalNs report unavailable (0) and re-baseline;
// a non-positive dt reports unavailable and keeps the baseline. An interval under kNuFpsMinIntervalNs keeps the
// baseline and repeats the previous valid reading, or reports unavailable when there is none.
static inline int nuFpsSample(NuFps *state, uint64_t retires, uint64_t nowNs, double *fps) {
    if (!state || !fps) return 0;
    if (!state->valid) {
        state->prevRetires = retires;
        state->prevNs = nowNs;
        state->valid = 1;
        state->hasLast = 0;
        return 0;
    }
    if (nowNs <= state->prevNs) return 0;
    if (retires < state->prevRetires) {
        state->prevRetires = retires;
        state->prevNs = nowNs;
        state->hasLast = 0;
        return 0;
    }
    uint64_t dNs = nowNs - state->prevNs;
    if (dNs > kNuFpsMaxIntervalNs) {
        state->prevRetires = retires;
        state->prevNs = nowNs;
        state->hasLast = 0;
        return 0;
    }
    if (dNs < kNuFpsMinIntervalNs) {
        if (state->hasLast) {
            *fps = state->lastFps;
            return 1;
        }
        return 0;
    }
    uint64_t dRetires = retires - state->prevRetires;
    double rate = (double)dRetires * 1e9 / (double)dNs;
    state->prevRetires = retires;
    state->prevNs = nowNs;
    state->lastFps = rate;
    state->hasLast = 1;
    *fps = rate;
    return 1;
}
