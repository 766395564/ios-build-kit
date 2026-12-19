// AutoVPN 1.0.8 supplementary foreground-event fix.
// Does not patch the original image, swizzle its methods, or operate the VPN directly.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <dlfcn.h>
#import <string.h>

static id AVFMonitor;
static NSString *AVFLastApp;
static BOOL AVFScheduled;
static const uint8_t *AVFImage;
static uintptr_t AVFNeedAppsOffset, AVFEnabledOffset, AVFPlayingBundleOffset;
static uintptr_t AVFCurrentBundleOffset, AVFHoldPlayingOffset;
static BOOL AVFReady;
extern void objc_storeStrong(void *slot, id value);
static void AVFSchedule(void);

static id AVFGet(id obj, const char *name) {
    SEL sel = sel_registerName(name);
    if (!obj || ![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static BOOL AVFLocateOriginal(void) {
    // Exact-build compatibility gate; unknown builds leave the fix disabled.
    static const uint8_t arm64UUID[16] = {
        0x64,0x14,0xad,0xe5,0x2b,0xd1,0x37,0x82,0x95,0xe1,0xc1,0xac,0xff,0x93,0x01,0xfa
    };
    for (uint32_t i=0;i<_dyld_image_count();i++) {
        const char *name=_dyld_get_image_name(i);
        if (!name || !strstr(name,"/AutoVPN.dylib")) continue;
        const struct mach_header_64 *h=(const void *)_dyld_get_image_header(i);
        if (h->magic!=MH_MAGIC_64) continue;
        const uint8_t *p=(const uint8_t *)(h+1);
        for (uint32_t j=0;j<h->ncmds;j++) {
            const struct load_command *lc=(const void *)p;
            if (lc->cmdsize<sizeof(*lc)) return NO;
            if (lc->cmd==LC_UUID) {
                const struct uuid_command *u=(const void *)p;
                if (!memcmp(u->uuid,arm64UUID,16)) {
                    AVFImage=(const uint8_t *)h;
                    AVFNeedAppsOffset=0x40410;
                    AVFEnabledOffset=0x403a0;
                    AVFPlayingBundleOffset=0x40428;
                    AVFCurrentBundleOffset=0x40430;
                    AVFHoldPlayingOffset=0x4043c;
                    return YES;
                }
                static const uint8_t arm64eUUID[16] = {
                    0x18,0xa1,0xcc,0x4c,0x6f,0x61,0x38,0x5c,0x91,0x74,0x5a,0xbf,0x82,0xcd,0x15,0x2b
                };
                if (!memcmp(u->uuid,arm64eUUID,16)) {
                    AVFImage=(const uint8_t *)h;
                    AVFNeedAppsOffset=0x40450;
                    AVFEnabledOffset=0x403e0;
                    AVFPlayingBundleOffset=0x40468;
                    AVFCurrentBundleOffset=0x40470;
                    AVFHoldPlayingOffset=0x4047c;
                    return YES;
                }
            }
            p+=lc->cmdsize;
        }
    }
    return NO;
}

static BOOL AVFShouldSupplement(NSString *oldApp, NSString *newApp) {
    if (!AVFReady || !oldApp.length || !newApp.length || [oldApp isEqualToString:newApp]) return NO;
    // Home/lock transitions remain entirely under the original tweak.
    if ([newApp isEqualToString:@"com.apple.springboard"]) return NO;
    if (!AVFImage[AVFEnabledOffset]) return NO;
    id apps=(__bridge id)(*(void * const *)(AVFImage+AVFNeedAppsOffset));
    if (![apps isKindOfClass:[NSArray class]] && ![apps isKindOfClass:[NSSet class]]) return NO;
    if (![apps containsObject:oldApp] || [apps containsObject:newApp]) return NO;
    BOOL hold=AVFImage[AVFHoldPlayingOffset] != 0;
    id playing=(__bridge id)(*(void * const *)(AVFImage+AVFPlayingBundleOffset));
    if (hold && [playing isKindOfClass:[NSString class]] && [apps containsObject:playing]) return NO;
    return YES;
}

static NSString *AVFCurrentApp(void) {
    // Match AutoVPN: query SpringBoard's UIApplication instance.
    id app=AVFGet([UIApplication sharedApplication],"_accessibilityFrontMostApplication");
    id identifier=AVFGet(app,"bundleIdentifier");
    return [identifier isKindOfClass:[NSString class]] ? identifier : nil;
}

static void AVFEvaluate(void) {
    @autoreleasepool {
        NSString *current=AVFCurrentApp();
        if (!current.length) return;
        NSString *previous=AVFLastApp;
        AVFLastApp=[current copy];
        if (!AVFShouldSupplement(previous,current)) return;
        // The original vpnoff observer checks its cached currentBundle against
        // needVPNApps. Refresh that retained global using ARC semantics first.
        objc_storeStrong((void *)(uintptr_t)(AVFImage+AVFCurrentBundleOffset),current);
        [[NSNotificationCenter defaultCenter] postNotificationName:@"com.snail.autovpn-vpnoff"
                                                           object:nil userInfo:nil];
    }
}

static void AVFSchedule(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (AVFScheduled) return;
        AVFScheduled=YES;
        // All checks read the latest frontmost app, never stale event payloads.
        // A finite batch cannot be postponed forever by unrelated state updates.
        const int64_t delays[]={150*NSEC_PER_MSEC,400*NSEC_PER_MSEC,850*NSEC_PER_MSEC};
        for (unsigned i=0;i<3;i++) {
            const BOOL last=(i==2);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,delays[i]),dispatch_get_main_queue(),^{
                if (last) AVFScheduled=NO;
                AVFEvaluate();
            });
        }
    });
}

static BOOL AVFStart(void) {
    if (!AVFLocateOriginal()) return NO;
    AVFLastApp=[AVFCurrentApp() copy];
    Class cls=NSClassFromString(@"BKSApplicationStateMonitor");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/AssertionServices.framework/AssertionServices",RTLD_LAZY);
        cls=NSClassFromString(@"BKSApplicationStateMonitor");
    }
    SEL initializer=sel_registerName("initWithBundleIDs:states:");
    SEL setter=sel_registerName("setHandler:");
    id monitor=nil;
    id targets=(__bridge id)(*(void * const *)(AVFImage+AVFNeedAppsOffset));
    if ([targets isKindOfClass:[NSSet class]]) targets=[targets allObjects];
    if ([cls instancesRespondToSelector:initializer] &&
        [targets isKindOfClass:[NSArray class]] && [targets count]) {
        monitor=((id (*)(id,SEL,id,unsigned))objc_msgSend)([cls alloc],initializer,targets,UINT_MAX);
    }
    if (!monitor || ![monitor respondsToSelector:setter]) {
        return NO;
    }
    AVFReady=YES;
    AVFLastApp=[AVFCurrentApp() copy];
    void (^handler)(NSDictionary *)=^(NSDictionary *event) { AVFSchedule(); };
    ((void (*)(id,SEL,id))objc_msgSend)(monitor,setter,[handler copy]);
    AVFMonitor=monitor;
    NSLog(@"[AutoVPNForegroundFix] Experimental foreground monitor installed; callbacks are not guaranteed.");
    return YES;
}

static void AVFStartWithRetry(unsigned attempt) {
    if (AVFReady || AVFStart()) return;
    // Main-thread retries allow the image and target configuration to become ready.
    // Bounded to 31 attempts over 30 seconds; never load or replace the original.
    if (attempt >= 30) {
        NSLog(@"[AutoVPNForegroundFix] Initialization timed out; inactive.");
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        AVFStartWithRetry(attempt + 1);
    });
}

__attribute__((constructor)) static void AVFLoad(void) {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) return;
        // Runs after all injected image initializers; never loads or replaces AutoVPN.
        dispatch_async(dispatch_get_main_queue(), ^{ AVFStartWithRetry(0); });
    }
}
