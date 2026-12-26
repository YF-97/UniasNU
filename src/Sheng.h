// SPDX-License-Identifier: BSD-2-Clause-Patent
// Read each diagnostic once per sample. Never execute shell commands from the app.
#pragma once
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
