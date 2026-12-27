// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "StatusFormat.h"
#import <arpa/inet.h>
#import "Proxy.inc"
#include <assert.h>
int main(void) {
    @autoreleasepool {
        assert(!proxyEnabled(@{}));
        assert(!proxyOrTunnelEnabled(@{}, ""));
        assert(proxyOrTunnelEnabled(@{}, "utun4"));
        assert(proxyOrTunnelEnabled(@{@"HTTPEnable":@1}, NULL));
        assert(![proxySummaryWithTun(@{}, "utun4") isEqual:proxySummary(@{})]);
        assert(!proxyEnabled(@{@"HTTPEnable":@0}));
        assert(proxyEnabled(@{@"SOCKSEnable":@1}));
        assert(proxyEnabled(@{@"ProxyAutoConfigEnable":@1}));
        assert([proxySummary(@{@"HTTPSEnable":@1,@"HTTPSProxy":@"example.invalid",@"HTTPSPort":@8888})
                containsString:@"example.invalid:8888"]);
        assert(![proxySummary(@{@"HTTPEnable":@1,@"HTTPProxy":@"secret@example.invalid",@"HTTPPort":@9999})
                containsString:@"secret"]);
    }
}
