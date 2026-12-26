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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{ addButton(); });
    });
}
