// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "Sheng.h"
#include "StatusFormat.h"
#include <assert.h>
#include <math.h>
#include <stdint.h>

static int approx(double a, double b) {
    return fabs(a - b) < 1e-6;
}

int main(void) {
    uint64_t retires = 777;

    // 1. Real kern.unixnu_disp_diag multi-line sample with direct scanout & swap stats.
    const char *normal =
        "[thermal] n=10 cpu0-2 38.5/40.0 cpu3-6 41.2/43.0 cpu7 42.1/45.0 cpuss 39.0/41.0 gpu 37.5/39.0\n"
        "[direct scanout] flips=99999 hits=100 misses=5\n"
        "[bo memory] live_mib=64 peak_mib=128\n"
        "[gpu dcvs] level=2 busy=18%\n"
        "[swap stats] validated=13243 kicks=23688 in_flight=63 not_ready=0 no_head=4883 latch=0 "
        "fence_waits=11116 copy=0 blank=0 flips=13242 latches=13242 retires=13242 slow=6 "
        "longest=303069us max_depth=2\n";
    assert(nuSwapRetires(normal, &retires) == 1);
    assert(retires == 13242ULL);

    // 2. Missing [swap stats] line: must report unavailable and never use [direct scanout] flips=.
    const char *noSwapLine =
        "[direct scanout] flips=54321\n"
        "[gpu dcvs] level=1 busy=12%\n";
    retires = 999;
    assert(nuSwapRetires(noSwapLine, &retires) == 0);
    assert(retires == 999ULL);
    assert(nuSwapRetires("", &retires) == 0);
    assert(nuSwapRetires(NULL, &retires) == 0);

    // 3. Another line carrying retires= must not be accepted without [swap stats].
    const char *wrongSection =
        "[direct scanout] flips=5000 retires=4321\n"
        "[gpu dcvs] busy=5%\n";
    assert(nuSwapRetires(wrongSection, &retires) == 0);

    // 4. [swap stats] line present with flips=/latches= but missing retires=.
    const char *missingRetires =
        "[swap stats] validated=100 flips=99 latches=99 slow=1 max_depth=2\n";
    assert(nuSwapRetires(missingRetires, &retires) == 0);

    // 5. Extra unknown fields at the end / reordered tokens / no trailing newline.
    const char *trailingUnknown =
        "[swap stats] extra_head=abc retires=456789 slow=0 unknown_tail=xyz new_metric=123us";
    assert(nuSwapRetires(trailingUnknown, &retires) == 1);
    assert(retires == 456789ULL);

    // 6. Prefix collision (my_retires= must not match retires=).
    const char *prefixCollision =
        "[swap stats] my_retires=1111 retires=2222 flips=3333\n";
    assert(nuSwapRetires(prefixCollision, &retires) == 1);
    assert(retires == 2222ULL);

    // 7. Malformed / negative / non-numeric / overflowing values must fail.
    assert(nuSwapRetires("[swap stats] retires=-5\n", &retires) == 0);
    assert(nuSwapRetires("[swap stats] retires=abc\n", &retires) == 0);
    assert(nuSwapRetires("[swap stats] retires=12us\n", &retires) == 0);
    assert(nuSwapRetires("[swap stats] retires=\n", &retires) == 0);
    assert(nuSwapRetires("[swap stats] retires=18446744073709551616\n", &retires) == 0);

    // 8. 64-bit unsigned range (> UINT32_MAX and UINT64_MAX).
    assert(nuSwapRetires("[swap stats] retires=5000000000\n", &retires) == 1);
    assert(retires == 5000000000ULL);
    assert(nuSwapRetires("[swap stats] retires=18446744073709551615\n", &retires) == 1);
    assert(retires == UINT64_MAX);

    // 9. Differential FPS calculation and boundary conditions.
    NuFps tracker = {0};
    double fps = -1.0;
    const uint64_t sec = 1000000000ULL;

    // First sample -> unavailable, establishes baseline.
    assert(nuFpsSample(&tracker, 1000ULL, 10ULL * sec, &fps) == 0);
    assert(tracker.valid == 1);

    // Normal 1 s interval: 82 frames -> 82.0 fps.
    assert(nuFpsSample(&tracker, 1082ULL, 11ULL * sec, &fps) == 1);
    assert(approx(fps, 82.0));

    // Static screen (on-demand compositing): 0 retires over 1 s -> 0.0 fps (valid).
    assert(nuFpsSample(&tracker, 1082ULL, 12ULL * sec, &fps) == 1);
    assert(approx(fps, 0.0));

    // 5 s collapsed interval: 300 retires -> 60.0 fps.
    assert(nuFpsSample(&tracker, 1382ULL, 17ULL * sec, &fps) == 1);
    assert(approx(fps, 60.0));

    // Non-positive dt (dt == 0 and dt < 0) -> unavailable, baseline preserved.
    assert(nuFpsSample(&tracker, 1400ULL, 17ULL * sec, &fps) == 0);
    assert(nuFpsSample(&tracker, 1400ULL, 16ULL * sec, &fps) == 0);
    assert(nuFpsSample(&tracker, 1442ULL, 18ULL * sec, &fps) == 1);
    assert(approx(fps, 60.0));

    // Counter rollback (e.g. after sleep/reboot) -> unavailable and re-baselines.
    assert(nuFpsSample(&tracker, 50ULL, 20ULL * sec, &fps) == 0);
    // The rollback drops the repeated reading as well: the 50 ms sample right after it is unavailable.
    assert(nuFpsSample(&tracker, 51ULL, 20ULL * sec + 50000000ULL, &fps) == 0);
    assert(!tracker.hasLast && tracker.prevRetires == 50ULL && tracker.prevNs == 20ULL * sec);
    assert(nuFpsSample(&tracker, 170ULL, 21ULL * sec, &fps) == 1);
    assert(approx(fps, 120.0));

    // 64-bit retire counter above 2^32.
    NuFps big = {0};
    uint64_t base = (1ULL << 40);
    assert(nuFpsSample(&big, base, 1ULL * sec, &fps) == 0);
    assert(nuFpsSample(&big, base + 90ULL, 2ULL * sec, &fps) == 1);
    assert(approx(fps, 90.0));

    // 10. Intervals shorter than 200 ms, as when a wake notice or a click samples right after a tick: the last
    // valid reading is repeated and the baseline stays, so the next full window counts every retire once.
    const uint64_t ms = 1000000ULL;
    NuFps burst = {0};
    assert(nuFpsSample(&burst, 1000ULL, 10ULL * sec, &fps) == 0);
    assert(nuFpsSample(&burst, 1060ULL, 11ULL * sec, &fps) == 1);
    assert(approx(fps, 60.0));
    uint64_t baseRetires = burst.prevRetires, baseNs = burst.prevNs;
    const uint64_t shortMs[] = { 5, 50, 199 };
    for (unsigned i = 0; i < 3; ++i) {
        // One retire 5 ms after the baseline alone would read 200 fps.
        assert(nuFpsSample(&burst, 1061ULL, 11ULL * sec + shortMs[i] * ms, &fps) == 1);
        assert(approx(fps, 60.0));
        assert(burst.prevRetires == baseRetires && burst.prevNs == baseNs);
    }
    // Nothing to repeat yet (first sample, rollback, long gap): a short interval reports unavailable.
    NuFps fresh = {0};
    assert(nuFpsSample(&fresh, 1000ULL, 10ULL * sec, &fps) == 0);
    assert(nuFpsSample(&fresh, 1001ULL, 10ULL * sec + 50ULL * ms, &fps) == 0);
    assert(fresh.prevRetires == 1000ULL && fresh.prevNs == 10ULL * sec);
    // The full 200 ms from the baseline: 2 retires -> 10 fps, and the baseline advances.
    assert(nuFpsSample(&burst, 1062ULL, 11ULL * sec + kNuFpsMinIntervalNs, &fps) == 1);
    assert(approx(fps, 10.0));
    assert(burst.prevRetires == 1062ULL && burst.prevNs == 11ULL * sec + kNuFpsMinIntervalNs);

    // 11. A gap over 30 s (sleep, a panel closed for minutes) starts over and drops the repeated reading.
    NuFps gap = {0};
    uint64_t t0 = 10ULL * sec;
    assert(nuFpsSample(&gap, 1000ULL, t0, &fps) == 0);
    assert(nuFpsSample(&gap, 1060ULL, t0 + kNuFpsMaxIntervalNs, &fps) == 1);
    assert(approx(fps, 2.0));
    uint64_t t1 = t0 + 2 * kNuFpsMaxIntervalNs + 1ULL;
    assert(nuFpsSample(&gap, 1061ULL, t1, &fps) == 0);
    assert(gap.prevRetires == 1061ULL && gap.prevNs == t1 && !gap.hasLast);
    // The stale 2 fps is not repeated on a short interval; the next full second reads normally.
    assert(nuFpsSample(&gap, 1062ULL, t1 + 50ULL * ms, &fps) == 0);
    assert(gap.prevRetires == 1061ULL && gap.prevNs == t1);
    assert(nuFpsSample(&gap, 1121ULL, t1 + sec, &fps) == 1);
    assert(approx(fps, 60.0));

    // 12. nuFpsReset, the collector's resetFps (display sleep, lock): the next sample starts over.
    nuFpsReset(&gap);
    assert(!gap.valid && !gap.hasLast);
    assert(nuFpsSample(&gap, 5000ULL, t1 + 2ULL * sec, &fps) == 0);
    assert(gap.prevRetires == 5000ULL && gap.prevNs == t1 + 2ULL * sec);
    nuFpsReset(NULL);

    // 13. The displayed frame rate is a whole number in [0, INT_MAX]; no overflow at any magnitude.
    assert(erhai_clamp_fps(NAN) == 0 && erhai_clamp_fps(INFINITY) == 0 && erhai_clamp_fps(-1.0) == 0);
    assert(erhai_clamp_fps(0.0) == 0 && erhai_clamp_fps(0.4) == 0 && erhai_clamp_fps(0.5) == 1);
    assert(erhai_clamp_fps(119.5) == 120 && erhai_clamp_fps(1e9) == 1000000000);
    assert(erhai_clamp_fps(2147483646.6) == INT_MAX && erhai_clamp_fps(1e300) == INT_MAX);

    // NULL safety.
    assert(nuFpsSample(NULL, 10ULL, 1ULL * sec, &fps) == 0);
    assert(nuFpsSample(&big, 10ULL, 3ULL * sec, NULL) == 0);
    assert(nuSwapRetires(normal, NULL) == 0);

    return 0;
}
