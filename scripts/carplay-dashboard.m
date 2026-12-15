// Makes the Simulator's CarPlay behave like the one in a car. scripts/carplay-dashboard.sh
// builds it and loads it into that one process; it is never part of the app.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <limits.h>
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

// Another iOS may have changed a method: then it stays as it is, and the log says so.
static IMP replace(Class owner, const char *name, const char *types, IMP with) {
    Method method = class_getInstanceMethod(owner, sel_registerName(name));
    const char *found = method ? method_getTypeEncoding(method) : "missing";
    if (strcmp(found, types) == 0) return method_setImplementation(method, with);
    NSLog(@"carplay-dashboard: left %s alone, it is %s", name, found);
    return NULL;
}

__attribute__((constructor)) static void start(void) {
    if (strcmp(getprogname(), "CarPlay") != 0) return;
    dlopen("/System/Library/PrivateFrameworks/GeoServices.framework/GeoServices", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/DashBoard.framework/DashBoard", RTLD_NOW);
    unsigned count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned i = 0; i < count; i++) {
        answerYes(classes[i], "isGeoSupported");
        answerYes(object_getClass(classes[i]), "isGeoSupported");
        answerYes(classes[i], "currentCountrySupportsCarIntegration");
    }
    free(classes);
    score = (void *)replace(object_getClass(objc_getClass("DBSmartWidgetPrediction")),
                            "_scoreFor:minValue:maxValue:", "q40@0:8d16d24d32", (IMP)scoreLikeAnIPhone);
    schedule = (void *)replace(objc_getClass("BSAbsoluteMachTimer"),
                               "scheduleWithFireInterval:leewayInterval:queue:handler:", "v48@0:8d16d24@32@?40", (IMP)waitLonger);
    NSLog(@"carplay-dashboard: loaded");
}
