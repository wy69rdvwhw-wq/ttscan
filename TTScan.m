// Step 2: stop TikTok from reporting that you viewed a story or highlight.
// Tap the button to turn hiding on or off. Hold it for details.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static UIWindow *buttonWindow, *overlay;
static UIButton *button;
static NSMutableArray<NSString *> *hooked, *missing;
static NSCountedSet<NSString *> *hits;
static NSUInteger blocked;
static NSString *const offKey = @"ttghost_off"; // hiding is on unless this is set

static BOOL hiding(void) {
    return ![NSUserDefaults.standardUserDefaults boolForKey:offKey];
}

static void refreshButton(void) {
    if (!hiding()) {
        button.backgroundColor = UIColor.systemGrayColor;
        [button setTitle:@"OFF" forState:UIControlStateNormal];
        return;
    }
    button.backgroundColor = missing.count ? UIColor.systemOrangeColor : UIColor.systemGreenColor;
    [button setTitle:[NSString stringWithFormat:@"👻 %lu", (unsigned long)blocked]
            forState:UIControlStateNormal];
}

static void noteBlocked(NSString *name) {
    dispatch_async(dispatch_get_main_queue(), ^{
        blocked++;
        [hits addObject:name];
        refreshButton();
    });
}

// While hiding is on, count the call and drop it. While off, run TikTok's original.
static void stub(NSString *className, NSString *selName, BOOL isClassMethod) {
    NSString *name = [NSString stringWithFormat:@"%@ %@", className, selName];
    Class cls = NSClassFromString(className);
    SEL sel = NSSelectorFromString(selName);
    Method m = isClassMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel);
    if (!m) {
        [missing addObject:name];
        return;
    }
    // these methods take up to 4 pointer or integer arguments, passed through untouched
    typedef void *(*Original)(id, SEL, void *, void *, void *, void *);
    Original original = (Original)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(
        ^void *(id me, void *a, void *b, void *c, void *d) {
            if (!hiding()) return original(me, sel, a, b, c, d);
            noteBlocked(name);
            return NULL;
        }));
    [hooked addObject:name];
}

static NSCountedSet<NSString *> *paths; // request paths seen since the last clear
static NSUInteger netHooks;

// Path only (no query), so no tokens or device IDs end up in the report.
static NSString *pathOf(id task) {
    SEL requestSel = NSSelectorFromString(@"request");
    if (![task respondsToSelector:requestSel]) return nil;
    id request = ((id (*)(id, SEL))[task methodForSelector:requestSel])(task, requestSel);
    if (![request respondsToSelector:@selector(URL)]) return nil;
    return [(NSURLRequest *)request URL].path;
}

// TikTok sends requests through its own TTHttpTask classes, not NSURLSession.
static void hookNetwork(void) {
    paths = [NSCountedSet set];
    Class base = NSClassFromString(@"TTHttpTask");
    if (!base) return;
    SEL resume = NSSelectorFromString(@"resume");
    unsigned int total = 0;
    Class *classes = objc_copyClassList(&total);
    for (unsigned int i = 0; i < total; i++) {
        Class c = classes[i];
        while (c && c != base) c = class_getSuperclass(c);
        if (!c) continue;
        unsigned int count = 0;
        Method *methods = class_copyMethodList(classes[i], &count);
        for (unsigned int j = 0; j < count; j++) {
            if (!sel_isEqual(method_getName(methods[j]), resume)) continue;
            void (*original)(id, SEL) = (void (*)(id, SEL))method_getImplementation(methods[j]);
            method_setImplementation(methods[j], imp_implementationWithBlock(^(id task) {
                NSString *path = pathOf(task);
                if (path) {
                    @synchronized (paths) { [paths addObject:path]; }
                    if (hiding() && [path containsString:@"aweme/stats"]) {
                        noteBlocked(@"network aweme/stats");
                        return; // never sent
                    }
                }
                original(task, resume);
            }));
            netHooks++;
        }
        free(methods);
    }
    free(classes);
}

static void installHooks(void) {
    hooked = [NSMutableArray array];
    missing = [NSMutableArray array];
    hits = [NSCountedSet set];
    stub(@"TTKStoryNetworkService", @"reportStoryViewedWithStoryID:uid:completion:", YES);
    stub(@"TTKStoryNetworkService", @"reportStoryViewedWithStoryID:uid:unlocked:completion:", YES);
    stub(@"TTKStoryNetworkService", @"reportViewHighlightCollectionWithCollectionID:completion:", YES);
    stub(@"TTKStoryManager", @"_reportStoryRead:authorID:unlocked:retryCnt:", NO);
}

static UIWindowScene *activeScene(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

static void showReport(void) {
    UIWindowScene *scene = activeScene();
    if (!scene) return;

    NSMutableString *text = [NSMutableString stringWithFormat:@"Hooked %lu, missing %lu\n",
        (unsigned long)hooked.count, (unsigned long)missing.count];
    for (NSString *name in hooked) {
        [text appendFormat:@"\n%lux %@", (unsigned long)[hits countForObject:name], name];
    }
    for (NSString *name in missing) [text appendFormat:@"\nMISSING %@", name];
    [text appendFormat:@"\n%lux network aweme/stats\nNetwork hooks: %lu\n",
        (unsigned long)[hits countForObject:@"network aweme/stats"], (unsigned long)netHooks];
    @synchronized (paths) {
        for (NSString *path in paths) {
            [text appendFormat:@"\n%lux %@", (unsigned long)[paths countForObject:path], path];
        }
    }

    overlay = [[UIWindow alloc] initWithWindowScene:scene];
    overlay.windowLevel = UIWindowLevelAlert + 1;
    overlay.rootViewController = [UIViewController new];
    overlay.hidden = NO;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Ghost views"
        message:text preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Copy" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *a) {
            UIPasteboard.generalPasteboard.string = text;
            overlay.hidden = YES;
            overlay = nil;
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Clear log" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *a) {
            @synchronized (paths) { [paths removeAllObjects]; }
            overlay.hidden = YES;
            overlay = nil;
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel
        handler:^(UIAlertAction *a) {
            overlay.hidden = YES;
            overlay = nil;
        }]];
    [overlay.rootViewController presentViewController:alert animated:YES completion:nil];
}

@interface TTGhostTarget : NSObject
@end
@implementation TTGhostTarget
- (void)held:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan) showReport();
}
@end
static TTGhostTarget *target;

static void addButton(void) {
    UIWindowScene *scene = activeScene();
    if (!scene) { // app not ready yet, try again shortly
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{ addButton(); });
        return;
    }
    buttonWindow = [[UIWindow alloc] initWithWindowScene:scene];
    buttonWindow.frame = CGRectMake(10, 200, 60, 60);
    buttonWindow.windowLevel = UIWindowLevelAlert;
    buttonWindow.rootViewController = [UIViewController new];

    button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(0, 0, 60, 60);
    button.tintColor = UIColor.whiteColor;
    button.layer.cornerRadius = 30;
    [button addAction:[UIAction actionWithHandler:^(UIAction *a) {
        [NSUserDefaults.standardUserDefaults setBool:hiding() forKey:offKey];
        refreshButton();
    }] forControlEvents:UIControlEventTouchUpInside];
    target = [TTGhostTarget new];
    [button addGestureRecognizer:[[UILongPressGestureRecognizer alloc]
        initWithTarget:target action:@selector(held:)]];
    refreshButton();
    [buttonWindow.rootViewController.view addSubview:button];
    buttonWindow.hidden = NO;
}

__attribute__((constructor)) static void start(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        installHooks();
        hookNetwork();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{ addButton(); });
    });
}
