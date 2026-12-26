// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "Sheng.h"
#include <assert.h>
int main(void) {
    int v,i;
    NuGauge g={0};
    assert(nuGaugeReady(&g,1,1894,0));
    assert(!nuGaugeReady(&g,0,1895,3));
    assert(!nuGaugeReady(&g,0,1895,45));
    assert(!nuDischarge("mv=4447 ma=360 usb=0",&v,&i));
    assert(!nuDischarge("mv=4447 ma=-30 usb=1",&v,&i));
    assert(nuGaugeReady(&g,0,1896,50));
    assert(nuDischarge("mv=4338 ma=-2062 usb=0",&v,&i));
    assert(v==4338 && i==-2062 && -v*i==8944956);
    assert(nuGaugeReady(&g,0,1896,104));
    assert(!nuGaugeReady(&g,0,1896,150));
    assert(nuGaugeReady(&g,0,1908,151));
    assert(nuDischarge("mv=4346 ma=-2139 usb=0",&v,&i));
    assert(v==4346 && i==-2139);
    assert(nuInput("battery: mv=4300 ma=-86\ncharger: on=1 mv=4706 ma=2269 w=100\n",&v,&i));
    assert(v==4706 && i==2269);
    assert(!nuInput("charger: on=1 mv=4850\nnext: ma=6100",&v,&i));
    assert(!nuInput("charger: on=0 mv=4850 ma=1200",&v,&i));
    assert(!nuInput("charger: on=1 mv=4850 ma=-1",&v,&i));
    assert(!nuInput("charger: on=1 mv=4850 ma=99999999",&v,&i));
    assert(nuField("vote_khz=3187200 state_khz=2956800","state_khz=",5000000)==2956800);
    assert(nuField("busy=29%","busy=",100)==29);
    assert(nuField(NULL,"busy=",100)==-1);
}
