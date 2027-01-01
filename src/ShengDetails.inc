// SPDX-License-Identifier: BSD-2-Clause-Patent
static void nuDetails(ErhaiPanelDetails *out, ErhaiDetail what, NuFps *fps) {
    char buf[32768];
    if ((what & ErhaiDetailClusters) && nuRead("kern.unixnu_cpufreq", buf, sizeof buf) &&
        nuField(buf,"available=",1) == 1 && nuField(buf,"version=",1) == 1) {
        const char *domains[] = {"d2 cpus=7 ", "d1 cpus=3-6 ", "d0 cpus=0-2 "};
        out->clusterCount = 3;
        out->coreSnapshotValid = nuCoreSnapshot(buf,out->coreSnapshot);
        for (unsigned i=0; i<3; ++i) {
            const char *line = nuLine(buf, domains[i]);
            ErhaiClusterInfo *c = &out->clusters[i];
            int khz = nuField(line,"state_khz=",5000000);
            int max = nuField(line,"max_khz=",5000000);
            c->freqValid = khz > 0 && nuField(line,"ready=",1) == 1;
            if (c->freqValid) c->mhz = khz / 1000.;
            if (max > 0) c->limitMhz = max / 1000.;
        }
    }
    if (!(what & (ErhaiDetailCpuTemp|ErhaiDetailHardware|ErhaiDetailGPU|ErhaiDetailScreen|ErhaiDetailFPS)) ||
        !nuRead("kern.unixnu_disp_diag", buf, sizeof buf)) return;
    const char *t = nuLine(buf,"[thermal] ");
    if (t) {
        char *end = strchr((char *)t, '\n');
        if (end) *end = 0;
        double a,b,c,g;
        if (sscanf(t,"n=%*u cpu0-2 %lf/%*f cpu3-6 %lf/%*f cpu7 %lf/%*f cpuss %*f/%*f gpu %lf/",
                   &a,&b,&c,&g)==4 && a > -40 && b > -40 && c > -40 && a < 150 && b < 150 && c < 150) {
            out->cpuTempValid = YES;
            out->cpuTempC = MAX(a,MAX(b,c));
            out->clusters[0].temp = c;
            out->clusters[1].temp = b;
            out->clusters[2].temp = a;
            out->gpuTempValid = g > -40 && g < 150;
            out->gpuTempC = g;
        }
        if (end) *end = '\n';
    }
    const char *bo=nuLine(buf,"[bo memory] ");
    out->boLive=nuField(bo,"live_mib=",131072);
    out->boPeak=nuField(bo,"peak_mib=",131072);
    out->boValid=out->boLive>=0 && out->boPeak>=out->boLive;
    const char *dcvs = nuLine(buf,"[gpu dcvs] ");
    out->gpuLevel = nuField(dcvs,"level=",8);
    int busy = nuField(dcvs,"busy=",100);
    if (busy >= 0) { out->gpuBusyValid = YES; out->gpuBusy = busy; }
    uint64_t retires = 0;
    if (nuSwapRetires(buf, &retires)) {
        double rate = 0.0;
        if (nuFpsSample(fps, retires, clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), &rate)) {
            out->compositorFpsValid = YES;
            out->compositorFps = rate;
        }
    } else if (fps) {
        nuFpsReset(fps);
    }
}
