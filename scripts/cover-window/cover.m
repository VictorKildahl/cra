// cover: another app's window over a test copy of Cra's browser window, for scenarios about what Cra raises (#607).
//   cover <pid>     waits for that process's largest normal window, puts one of its own over it (same frame) and
//                   right above it in the window order, so it stays behind every window that was over Cra's;
//                   prints "covering <window number>", then waits until killed
//   cover <pid> front
//                   right above the front one of its normal windows instead, so every one of them is behind it (#1411)
//   cover <pid> <x,y,w,h>
//                   its window at that frame instead (points from the top left of the visible frame of that
//                   window's display, as cra://debug?littleFrame=), clear of Cra's window: Slack beside it (#659)
// With CRA_COVER_RESTART=1 it first restarts itself in place (execv), as Discord does after an update: macOS then
// reports its process id as -1 (NSRunningApplication.processIdentifier), and it prints "restarted: pid=<that>" (#2570).
// It is the app a link is clicked in (Slack): once Cra hands it the front (cra://debug?yieldTo=<its pid>), SIGUSR1
// hands the front back to Cra, as LaunchServices brings Cra forward for a link clicked in Slack, before the link
// arrives. macOS lets only the app in front do that. Built by scripts/scenario.sh's `cover` lines.
#import <AppKit/AppKit.h>

// The first normal window in the window server's list (front to back).
static NSDictionary* FrontWindow(pid_t pid) {
  NSArray* list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
  for (NSDictionary* w in list) {
    if ([w[(id)kCGWindowOwnerPID] intValue] == pid && [w[(id)kCGWindowLayer] intValue] == 0) return w;
  }
  return nil;
}

static NSDictionary* LargestWindow(pid_t pid) {
  NSArray* list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
  NSDictionary* best = nil;
  double bestArea = 0;
  CGRect inFront = CGRectNull;
  for (NSDictionary* w in list) {
    if ([w[(id)kCGWindowOwnerPID] intValue] != pid || [w[(id)kCGWindowLayer] intValue] != 0) continue;
    CGRect r;
    if (!CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r)) continue;
    // The drawn shadow (#1068) is a larger window right behind the browser window, round it, and on its own since
    // #1693: the cover goes over the browser window, not between it and its shadow.
    // Its sides reach out alike (CG's y grows down, so the bottom is maxY); a Little Window in front sits anywhere.
    double left = CGRectGetMinX(inFront) - CGRectGetMinX(r), right = CGRectGetMaxX(r) - CGRectGetMaxX(inFront);
    double bottom = CGRectGetMaxY(r) - CGRectGetMaxY(inFront);
    BOOL shadow = !CGRectIsNull(inFront) && CGRectContainsRect(r, inFront) && fabs(left - right) <= 1
        && left >= 20 && left <= 100 && bottom >= 20 && bottom <= 100;
    inFront = r;
    if (shadow) continue;
    if (r.size.width * r.size.height > bestArea) { bestArea = r.size.width * r.size.height; best = w; }
  }
  return best;
}

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: cover <pid> [front | x,y,w,h]\n"); return 2; }
    pid_t pid = atoi(argv[1]);
    NSApplication* app = [NSApplication sharedApplication];
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    const char* restart = getenv("CRA_COVER_RESTART");
    if (restart && strcmp(restart, "1") == 0) {
      // Known to LaunchServices first: the process id it has is the one that goes.
      [app finishLaunching];
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
      setenv("CRA_COVER_RESTART", "done", 1);
      execv(argv[0], (char* const*)argv);
      perror("cover: execv");
      return 1;
    }
    NSDictionary* target = nil;
    for (int i = 0; i < 150 && !(target = LargestWindow(pid)); i++) [NSThread sleepForTimeInterval:0.2];
    if (!target) { fprintf(stderr, "cover: no window of pid %d in 30 s\n", pid); return 1; }
    CGRect r;
    CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)target[(id)kCGWindowBounds], &r);
    // Window-server bounds are from the top left of the main display; AppKit's from its bottom left.
    CGFloat mainHeight = NSScreen.screens.firstObject.frame.size.height;
    NSRect frame = NSMakeRect(r.origin.x, mainHeight - r.origin.y - r.size.height, r.size.width, r.size.height);
    BOOL placed = NO;
    BOOL overAll = argc > 2 && strcmp(argv[2], "front") == 0;
    if (argc > 2 && !overAll) {
      NSArray<NSString*>* n = [@(argv[2]) componentsSeparatedByString:@","];
      if (n.count != 4) { fprintf(stderr, "cover: frame is x,y,w,h\n"); return 2; }
      NSScreen* screen = NSScreen.screens.firstObject;
      for (NSScreen* s in NSScreen.screens) if (NSIntersectsRect(s.frame, frame)) { screen = s; break; }
      NSRect v = screen.visibleFrame;
      frame = NSMakeRect(v.origin.x + n[0].doubleValue, NSMaxY(v) - n[1].doubleValue - n[3].doubleValue,
                         n[2].doubleValue, n[3].doubleValue);
      placed = YES;
    }
    NSWindow* w = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered defer:NO];
    w.title = @"Cra Test Cover";
    w.releasedWhenClosed = NO;
    w.backgroundColor = NSColor.windowBackgroundColor;
    [w setFrame:frame display:YES];
    NSInteger number = [(overAll ? FrontWindow(pid) : target)[(id)kCGWindowNumber] integerValue];
    if (placed) [w orderFront:nil];
    else [w orderWindow:NSWindowAbove relativeTo:number];
    signal(SIGUSR1, SIG_IGN);
    dispatch_source_t link = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(link, ^{
      NSRunningApplication* cra = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
      printf("link: active=%d\n", NSApp.isActive ? 1 : 0);
      fflush(stdout);
      if (@available(macOS 14.0, *)) {
        [NSApp yieldActivationToApplication:cra];
        [cra activateFromApplication:NSRunningApplication.currentApplication options:0];
      } else {
        [cra activateWithOptions:0];
      }
    });
    dispatch_resume(link);
    printf("covering %ld\n", (long)number);
    if (restart) {
      printf("restarted: pid=%d\n",
             [NSRunningApplication runningApplicationWithProcessIdentifier:getpid()].processIdentifier);
    }
    fflush(stdout);
    [app run];
  }
  return 0;
}
