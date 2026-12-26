// Step 1: list TikTok methods that could be the "story viewed" call.
// It changes nothing in the app. It only reads names and saves them to a text file.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <string.h>
#include <strings.h>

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

static UIViewController *topController(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!w.isKeyWindow) continue;
            UIViewController *vc = w.rootViewController;
            while (vc.presentedViewController) vc = vc.presentedViewController;
            return vc;
        }
    }
    return nil;
}

static void scan(void) {
    NSMutableString *out = [NSMutableString string];
    const char *bundle = NSBundle.mainBundle.bundlePath.lastPathComponent.UTF8String;
    unsigned int total = 0;
    Class *classes = objc_copyClassList(&total);
    for (unsigned int i = 0; i < total; i++) {
        const char *image = class_getImageName(classes[i]);
        if (!image || !strstr(image, bundle)) continue; // only TikTok's own code
        const char *name = class_getName(classes[i]);
        collect(classes[i], name, '-', out);
        collect(object_getClass(classes[i]), name, '+', out);
    }
    free(classes);

    NSURL *dir = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                     inDomains:NSUserDomainMask].firstObject;
    NSURL *file = [dir URLByAppendingPathComponent:@"ttscan.txt"];
    [out writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil];

    UIViewController *top = topController();
    if (!top) return;
    UIActivityViewController *share =
        [[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    share.popoverPresentationController.sourceView = top.view;
    [top presentViewController:share animated:YES completion:nil];
}

__attribute__((constructor)) static void start(void) {
    // wait for TikTok to finish launching
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ scan(); });
}
