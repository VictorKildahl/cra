// panel: a floating panel that takes the keyboard without its app coming to the front, as a clipboard history or a
// launcher opened by its own hotkey does (Tinycast, Raycast, Spotlight). The app in use stays the active one, and only
// its key window changes (GitHub #2793).
//   panel <pid>   opens the panel while <pid> is the frontmost app and stays until it is killed. A line for each change:
//                 "panel: has the keys, <app> in front", "panel: lost the keys", and at the end of its life (SIGTERM)
//                 "panel: closed with the keys" or "panel: closed without the keys".
// Built by scripts/scenario.sh for `app panel`.
#import <AppKit/AppKit.h>

@interface Panel : NSPanel
@end
@implementation Panel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

static void Say(NSString* line) {
  printf("panel: %s\n", line.UTF8String);
  fflush(stdout);
}

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: panel <pid>\n"); return 2; }
    pid_t pid = atoi(argv[1]);
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    Panel* panel = [[Panel alloc] initWithContentRect:NSMakeRect(0, 0, 420, 260)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    panel.title = @"Clipboard";
    panel.level = NSFloatingWindowLevel;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    [panel center];
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:NSWindowDidBecomeKeyNotification object:panel queue:nil usingBlock:^(NSNotification* n) {
      NSRunningApplication* front = NSWorkspace.sharedWorkspace.frontmostApplication;
      Say([NSString stringWithFormat:@"has the keys, %@ in front", front.processIdentifier == pid ? @"cra" : front.localizedName]);
    }];
    [center addObserverForName:NSWindowDidResignKeyNotification object:panel queue:nil usingBlock:^(NSNotification* n) {
      Say(@"lost the keys");
    }];
    signal(SIGTERM, SIG_IGN);
    dispatch_source_t quit = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(quit, ^{
      Say(panel.isKeyWindow ? @"closed with the keys" : @"closed without the keys");
      [panel orderOut:nil];
      // The keyboard goes back to the app in front as the panel leaves the screen, before this app is gone.
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ exit(0); });
    });
    dispatch_resume(quit);
    dispatch_async(dispatch_get_main_queue(), ^{
      [panel makeKeyAndOrderFront:nil];
    });
    [NSApp run];
  }
}
