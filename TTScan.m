// Step 1: list TikTok methods that could be the "story viewed" call.
// It changes nothing in the app. It reads names, saves them, and offers to copy them.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <string.h>
#include <strings.h>

static UIWindow *overlay; // our own window, so TikTok's screens can't block the popup

static BOOL has(const char *s, const char *word) {
    return strcasestr(s, word) != NULL;
}

static BOOL interesting(const char *cls, const char *sel) {
    BOOL story = has(cls, "story") || has(sel, "story");
    BOOL seen = has(sel, "view") || has(sel, "read") || has(sel, "seen") ||
                has(sel, "report") || has(sel, "consum");
    // UI noise such as viewDidLoad, initWithView..., thread helpers
    BOOL noise = has(sel, "viewDid") || has(sel, "viewWill") || has(sel, "subview") ||
                 has(sel, "thread") || has(sel, "collectionView") || has(sel, "tableView");
    if (noise) return NO;
    if (story && seen) return YES;
    return has(sel, "reportPlay") || has(sel, "reportView") || has(sel, "markRead") ||
           has(sel, "markAsRead") || has(sel, "awemeStats");
}

static void collect(Class target, const char *name, char sign, NSMutableString *out) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(target, &count);
    for (unsigned int i = 0; i < count; i++) {
        const char *sel = sel_getName(method_getName(methods[i]));
        if (interesting(name, sel)) [out appendFormat:@"%c[%s %s]\n", sign, name, sel];
    }
    free(methods);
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

static void popup(NSString *message, NSString *copyText) {
    UIWindowScene *scene = activeScene();
    if (!scene) { // app not ready yet, try again shortly
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{ popup(message, copyText); });
        return;
    }
    overlay = [[UIWindow alloc] initWithWindowScene:scene];
    overlay.windowLevel = UIWindowLevelAlert + 1;
    overlay.rootViewController = [UIViewController new];
    overlay.hidden = NO;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"TTScan"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Copy list" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *a) {
            UIPasteboard.generalPasteboard.string = copyText;
            overlay.hidden = YES;
            overlay = nil;
        }]];
    [overlay.rootViewController presentViewController:alert animated:YES completion:nil];
}

static void scan(void) {
    NSMutableString *out = [NSMutableString string];
    const char *bundle = NSBundle.mainBundle.bundlePath.lastPathComponent.UTF8String;
    unsigned int total = 0, found = 0;
    Class *classes = objc_copyClassList(&total);
    for (unsigned int i = 0; i < total; i++) {
        const char *image = class_getImageName(classes[i]);
        if (!image || !strstr(image, bundle)) continue; // only TikTok's own code
        found++;
        const char *name = class_getName(classes[i]);
        collect(classes[i], name, '-', out);
        collect(object_getClass(classes[i]), name, '+', out);
    }
    free(classes);

    NSURL *dir = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                     inDomains:NSUserDomainMask].firstObject;
    [out writeToURL:[dir URLByAppendingPathComponent:@"ttscan.txt"]
         atomically:YES encoding:NSUTF8StringEncoding error:nil];

    NSUInteger lines = [out componentsSeparatedByString:@"\n"].count - 1;
    popup([NSString stringWithFormat:@"Checked %u classes, found %lu methods.",
           found, (unsigned long)lines], out);
}

static UIWindow *buttonWindow; // only as big as the button, so TikTok stays usable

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

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(0, 0, 60, 60);
    button.backgroundColor = UIColor.systemRedColor;
    button.tintColor = UIColor.whiteColor;
    button.layer.cornerRadius = 30;
    [button setTitle:@"Scan" forState:UIControlStateNormal];
    [button addAction:[UIAction actionWithHandler:^(UIAction *a) { scan(); }]
        forControlEvents:UIControlEventTouchUpInside];
    [buttonWindow.rootViewController.view addSubview:button];
    buttonWindow.hidden = NO;
}

__attribute__((constructor)) static void start(void) {
    NSLog(@"[TTScan] loaded");
    // wait for TikTok to finish launching
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ addButton(); });
}
