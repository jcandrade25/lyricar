// Throwaway: what Xcode 27 has no menu for. car: starts the CarPlay session of a booted iPhone and stays.
// lock: presses the lock button once. usage: car27 car|lock <udid> <developer folder>
// The steps are the ones tddworks/baguette (Apache-2.0) found and wrote down.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

static id find(NSString *udid, NSString *developer) {
    if (!dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW | RTLD_GLOBAL)) {
        NSLog(@"CoreSimulator: %s", dlerror());
        return nil;
    }
    NSError *error = nil;
    id context = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(objc_getClass("SimServiceContext"),
        sel_registerName("sharedServiceContextForDeveloperDir:error:"), developer, &error);
    id set = ((id (*)(id, SEL, NSError **))objc_msgSend)(context, sel_registerName("defaultDeviceSetWithError:"), &error);
    for (id device in [set valueForKey:@"devices"]) {
        if ([[[device valueForKey:@"UDID"] UUIDString] isEqual:udid]) return device;
    }
    NSLog(@"no such iPhone: %@", error);
    return nil;
}

static BOOL press(id device, NSString *developer) {
    NSString *kit = @"SimulatorKit.framework/SimulatorKit", *path = nil;
    for (NSString *folder in @[[developer stringByAppendingPathComponent:@"Library/PrivateFrameworks"],
                               [developer.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"SharedFrameworks"]]) {
        NSString *one = [folder stringByAppendingPathComponent:kit];
        if (!path && [NSFileManager.defaultManager fileExistsAtPath:one]) path = one;
    }
    void *handle = path ? dlopen(path.UTF8String, RTLD_NOW) : NULL;
    if (!handle) { NSLog(@"SimulatorKit: %@ %s", path, dlerror()); return NO; }
    void *(*button)(uint32_t, uint32_t, uint32_t) = dlsym(handle, "IndigoHIDMessageForButton");
    Class owner = NSClassFromString(@"_TtC12SimulatorKit24SimDeviceLegacyHIDClient");
    NSError *error = nil;
    id client = ((id (*)(id, SEL, id, NSError **))objc_msgSend)([owner alloc], sel_registerName("initWithDevice:error:"), device, &error);
    SEL send = sel_registerName("sendWithMessage:freeWhenDone:completionQueue:completion:");
    if (!button || !client || ![client respondsToSelector:send]) { NSLog(@"no button: %d %@ %@", button != NULL, client, error); return NO; }
    for (uint32_t direction = 1; direction <= 2; direction++) { // down, up
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        ((void (*)(id, SEL, void *, BOOL, dispatch_queue_t, void (^)(NSError *)))objc_msgSend)(client, send, button(1, direction, 0x33), YES,
            dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(NSError *failed) {
                if (failed) NSLog(@"the button: %@", failed);
                dispatch_semaphore_signal(done);
            });
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
        usleep(120000);
    }
    return YES;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 4) return 2;
        id device = find(@(argv[2]), @(argv[3]));
        if (!device) return 3;
        if (strcmp(argv[1], "lock") == 0) return press(device, @(argv[3])) ? 0 : 1;
        SEL enable = sel_registerName("enableCarPlay:error:");
        if (![device respondsToSelector:enable]) { NSLog(@"this Xcode cannot start CarPlay"); return 4; }
        NSError *error = nil;
        BOOL started = ((BOOL (*)(id, SEL, BOOL, NSError **))objc_msgSend)(device, enable, YES, &error);
        NSLog(@"CarPlay session: %@ %@", started ? @"started" : @"refused", error ?: @"");
        if (!started) return 1;
        sleep(3000);
    }
    return 0;
}
