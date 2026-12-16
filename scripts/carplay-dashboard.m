// Makes the Simulator's CarPlay behave like the one in a car. scripts/carplay-dashboard.sh
// builds it and loads it into CarPlay and into chronod, which has the card drawn; it is never
// part of the app.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <limits.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

// 1. A simulated iPhone never learns which countries have Apple's maps for cars, and without
//    them CarPlay has neither Maps nor a dashboard. Here every country has them.
static BOOL yes(id self, SEL _cmd) { return YES; }

static void answerYes(Class owner, const char *question) {
    unsigned count = 0;
    Method *methods = class_copyMethodList(owner, &count);
    for (unsigned i = 0; i < count; i++) {
        if (strcmp(sel_getName(method_getName(methods[i])), question) == 0) method_setImplementation(methods[i], (IMP)yes);
    }
    free(methods);
}

// 2. CarPlay gives a Live Activity its score by dividing nothing by nothing. The chip of an
//    iPhone turns that into 0; an Intel Mac turns it into the lowest number there is, and
//    CarPlay drops every card below 0.
static long long (*score)(id, SEL, double, double, double);

static long long scoreLikeAnIPhone(id self, SEL _cmd, double value, double low, double high) {
    long long found = score(self, _cmd, value, low, high);
    return found == LLONG_MIN ? 0 : found;
}

// 3. CarPlay gives a card ten seconds to draw itself, tries once more and forgets it. A Mac
//    without a graphics card needs most of a minute, so here every wait of ten seconds is long.
static void (*schedule)(id, SEL, double, double, id, id);

static void waitLonger(id self, SEL _cmd, double interval, double leeway, id queue, id handler) {
    schedule(self, _cmd, interval == 10 ? 120 : interval, leeway, queue, handler);
}

// 4. chronod ends a drawing that is not ready in ten seconds and starts over. An iPhone needs one or
//    two for a card with its next lines, and that Mac often more than ten. Here they get two minutes.
static void (*scheduleFor)(id, SEL, NSDate *, double, id, id);

static void endLater(id self, SEL _cmd, NSDate *date, double leeway, id queue, id handler) {
    BOOL drawing = [[self valueForKey:@"identifier"] hasPrefix:@"Session["];
    scheduleFor(self, _cmd, drawing ? [date dateByAddingTimeInterval:110] : date, leeway, queue, handler);
}

// 5. The Simulator of iOS 27 lacks two methods that CarPlay asks its car and its apps for.
static NSInteger none(id self, SEL _cmd) { return 0; }
static BOOL no(id self, SEL _cmd) { return NO; }

static void addMissing(const char *framework, const char *owner, const char *name, IMP with, const char *types) {
    dlopen(framework, RTLD_NOW);
    Class found = objc_getClass(owner);
    SEL selector = sel_registerName(name);
    BOOL had = found && class_getInstanceMethod(found, selector);
    NSLog(@"carplay-dashboard: %s %s %s", owner, name, !found ? "has no class" : had ? "was there" :
          class_addMethod(found, selector, with, types) ? "added" : "not added");
}

// 6. Nothing can press the car's button here, so CarPlay opens its dashboard by itself. No class of UIKit is
//    named in the code, because this library is loaded into programs that have no UIKit.
static void eachController(UIViewController *one, void (^visit)(UIViewController *)) {
    if (!one) return;
    visit(one);
    for (UIViewController *child in one.childViewControllers) eachController(child, visit);
    eachController(one.presentedViewController, visit);
}

static void eachView(UIView *one, void (^visit)(UIView *)) {
    visit(one);
    for (UIView *child in one.subviews) eachView(child, visit);
}

static long number(id owner, const char *name) {
    SEL question = sel_registerName(name);
    return [owner respondsToSelector:question] ? ((long (*)(id, SEL))objc_msgSend)(owner, question) : -99;
}

static void openDashboard(int tries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIApplication *app = [(id)objc_getClass("UIApplication") sharedApplication];
        SEL go = sel_registerName("setCurrentPageIndex:animated:completion:");
        NSMutableArray *windows = [NSMutableArray new];
        for (id scene in app.connectedScenes) {
            if ([scene respondsToSelector:@selector(windows)]) [windows addObjectsFromArray:[(UIWindowScene *)scene windows]];
        }
        __block BOOL asked = NO;
        for (UIWindow *window in windows) {
            eachController(window.rootViewController, ^(UIViewController *one) {
                if (number(one, "_pageType") == -99 && number(one, "_todayPageIndex") == -99) return;
                if ((number(one, "_onTodaysPage") & 0xff) == 1) { asked = YES; return; }
                long today = number(one, "_todayPageIndex");
                NSLog(@"carplay-dashboard: %@ page type %ld, dashboard at %ld, widgets at %ld, can go %d", [one class],
                      number(one, "_pageType"), today, number(one, "_widgetsPageIndex"), [one respondsToSelector:go]);
                if (today < 0 || today == NSIntegerMax || ![one respondsToSelector:go]) return;
                ((void (*)(id, SEL, NSUInteger, BOOL, id))objc_msgSend)(one, go, today, NO, nil);
                asked = YES;
            });
        }
        for (UIWindow *window in windows) {
            eachView(window, ^(UIView *one) {
                if (![one respondsToSelector:@selector(isPagingEnabled)]) return;
                UIScrollView *pages = (UIScrollView *)one;
                NSLog(@"carplay-dashboard: %@ paging %d, %.0f wide of %.0f, at %.0f", [one class], pages.isPagingEnabled,
                      one.bounds.size.width, pages.contentSize.width, pages.contentOffset.x);
                if (asked || !pages.isPagingEnabled || pages.contentSize.width < 1.5 * one.bounds.size.width || pages.contentOffset.x < 1) return;
                [pages setContentOffset:CGPointMake(0, pages.contentOffset.y) animated:YES];
            });
        }
        NSLog(@"carplay-dashboard: %lu windows, asked %d", (unsigned long)windows.count, asked);
        if (tries > 1) openDashboard(tries - 1);
    });
}

// Another iOS may have changed a method: then it stays as it is, and the log says so. A while later,
// because `log stream` misses what a process says as it starts.
static NSMutableString *leftAlone;

static void sayLater(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSLog(@"carplay-dashboard: loaded into %s%@", getprogname(), leftAlone ?: @"");
    });
}

static IMP replace(Class owner, const char *name, const char *types, IMP with) {
    Method method = class_getInstanceMethod(owner, sel_registerName(name));
    const char *found = method ? method_getTypeEncoding(method) : "missing";
    if (strcmp(found, types) == 0) return method_setImplementation(method, with);
    if (!leftAlone) leftAlone = [NSMutableString new];
    [leftAlone appendFormat:@", left %s alone, it is %s", name, found];
    return NULL;
}

static void startInChronod(void) {
    dlopen("/System/Library/PrivateFrameworks/BaseBoard.framework/BaseBoard", RTLD_NOW);
    scheduleFor = (void *)replace(objc_getClass("BSWallclockTimer"),
                                  "scheduleForDate:leewayInterval:queue:handler:", "v48@0:8@16d24@32@?40", (IMP)endLater);
    sayLater();
}

__attribute__((constructor)) static void start(void) {
    if (strcmp(getprogname(), "chronod") == 0) return startInChronod();
    if (strcmp(getprogname(), "CarPlayTemplateUIHost") == 0) {
        return addMissing("/System/Library/PrivateFrameworks/CarPlaySupport.framework/CarPlaySupport", "CPSTemplateInstance",
                          "vehicleSupportsDestinationSharing", (IMP)no, "B16@0:8");
    }
    if (strcmp(getprogname(), "CarPlay") != 0) return;
    addMissing("/System/Library/PrivateFrameworks/CarKit.framework/CarKit", "CARSession", "appearancePreference", (IMP)none, "q16@0:8");
    [NSUserDefaults.standardUserDefaults setInteger:1 forKey:@"CARStartPageType"];
    dlopen("/System/Library/PrivateFrameworks/GeoServices.framework/GeoServices", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/DashBoard.framework/DashBoard", RTLD_NOW);
    unsigned count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned i = 0; i < count; i++) {
        answerYes(classes[i], "isGeoSupported");
        answerYes(object_getClass(classes[i]), "isGeoSupported");
        answerYes(classes[i], "currentCountrySupportsCarIntegration");
        answerYes(classes[i], "finishedWelcome");
    }
    free(classes);
    score = (void *)replace(object_getClass(objc_getClass("DBSmartWidgetPrediction")),
                            "_scoreFor:minValue:maxValue:", "q40@0:8d16d24d32", (IMP)scoreLikeAnIPhone);
    schedule = (void *)replace(objc_getClass("BSAbsoluteMachTimer"),
                               "scheduleWithFireInterval:leewayInterval:queue:handler:", "v48@0:8d16d24@32@?40", (IMP)waitLonger);
    openDashboard(5);
    sayLater();
}
