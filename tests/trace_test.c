// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "NUTrace.h"
#include <assert.h>

static void mathChecks(void) {
    assert(nuBusyPercent((NUTicks){0},(NUTicks){20,8,2,70})==30);
    assert(isnan(nuBusyPercent((NUTicks){0},(NUTicks){0})));
    assert(nuBusyPercent((NUTicks){.user=UINT32_MAX},(NUTicks){0,0,0,1})==50);
    NUTrace h={0};
    for (int i=0;i<600;i++) nuAppend(&h,NUSystem,i,i);
    assert(h.count==NUCapacity && nuAt(&h,0).stamp==299);
    nuAppend(&h,NUSystem,599.3,7);
    assert(h.count==NUCapacity && nuAt(&h,300).watts==7);
    nuAppend(&h,NUInput,600,21);
    assert(h.count==1 && nuAt(&h,0).watts==21);
    nuAppend(&h,NUInput,601,NAN);
    assert(isnan(nuAt(&h,1).watts));
    nuAppend(&h,NUInput,631,12);
    assert(h.count==1);
    nuAppend(&h,NUUnknown,632,0);
    assert(!h.count);
    nuAppend(&h,NUSystem,700,2);
    nuAppend(&h,NUSystem,710,4);
    nuAppend(&h,NUSystem,711,6);
    NUWindow w=nuWindow(&h,60);
    assert(w.seconds==11 && w.peak==6 && fabs(w.mean-35./11)<1e-8);
    assert(nuWindow(&h,1).mean==5);
    nuAppend(&h,NUSystem,712,NAN);
    nuAppend(&h,NUSystem,713,30);
    assert(isnan(nuWindow(&h,2).mean));
    assert(nuWindow(&h,60).seconds==11);
}

int main(void) { mathChecks(); }
