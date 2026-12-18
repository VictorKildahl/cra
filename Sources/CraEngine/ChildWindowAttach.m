// CraEngine.h: child windows attach with AppKit's exceptions caught (crash-pip-attach-exception,
// crash-child-window-attach-exception). Built by both engines' CraEngine target and by
// scripts/test-docked-window-accessibility.sh, so it keeps to Foundation and AppKit.

#import "CraEngine.h"

// What the patched addChildWindow caught last on this thread, for CraAttachChildWindow to answer. The thread's
// dictionary holds it, so it lives the same under ARC and manual retain counts.
static NSString *const kCaughtKey = @"CraChildWindowAttachCaught";

typedef void (*CraAttachIMP)(id, SEL, NSWindow *_Nullable, NSInteger);

NSString *CraCallAttachChildWindow(IMP original, NSWindow *parent, NSWindow *child, NSInteger place) {
  @try {
    ((CraAttachIMP)original)(parent, @selector(addChildWindow:ordered:), child, place);
    return nil;
  } @catch (NSException *exception) {
    NSString *what = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
    NSThread.currentThread.threadDictionary[kCaughtKey] = what;
    return what;
  }
}

NSString *CraAttachChildWindow(NSWindow *parent, NSWindow *child, NSWindowOrderingMode place) {
  NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
  [thread removeObjectForKey:kCaughtKey];
  @try {
    [parent addChildWindow:child ordered:place];
    // Caught inside, by the patched addChildWindow: the child didn't go on, same as a throw that reached here.
    NSString *caught = thread[kCaughtKey];
    if (caught) return caught;
    [child orderFront:nil];
    return nil;
  } @catch (NSException *exception) {
    return [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
  }
}
