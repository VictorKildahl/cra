// key: a real key press through the window server, for scenarios about what macOS itself does with it.
//   key previous-space <pid>   ⌃← (Mission Control's "Move left a space"), as a three-finger swipe to the right does:
//                        from <pid>'s full-screen window's Space to the desktop beside it (#1275); prints "space changed"
//                        once that window is off screen, or "no space change" and exits 3
//   key next-window <pid>      ⌘` (macOS's "Move focus to next window"), with <pid> in front: AppKit moves the keyboard to
//                        <pid>'s next window in its cycle (#1051); prints "pressed", or what is in front and exits 3
//   key previous-app <pid>     ⌘⇥, as a hand switches back to the app it was in: brings <pid> forward if it was the app
//                        before the one in front (#1280); prints "front" once <pid> is the frontmost app, or what is in
//                        front instead and exits 3
// Built by scripts/scenario.sh's `space`, `app` and `window` lines.
#import <AppKit/AppKit.h>

/// Whether <pid> has a window on screen that covers most of a display: its full-screen window (its Picture in Picture
/// window shows on every Space).
static BOOL BigWindowOnScreen(pid_t pid) {
  NSArray* list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                               kCGNullWindowID));
  for (NSDictionary* w in list) {
    if ([w[(id)kCGWindowOwnerPID] intValue] != pid || [w[(id)kCGWindowLayer] intValue] != 0) continue;
    CGRect r;
    if (!CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r)) continue;
    for (NSScreen* s in NSScreen.screens) {
      if (r.size.width * r.size.height >= 0.6 * s.frame.size.width * s.frame.size.height) return YES;
    }
  }
  return NO;
}

/// Keys pressed and let go in order through the window server, with `flags` held on each (`flags[i]`).
static void Press(int n, const CGKeyCode* keys, const bool* downs, const CGEventFlags* flags) {
  CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
  for (int i = 0; i < n; i++) {
    CGEventRef e = CGEventCreateKeyboardEvent(source, keys[i], downs[i]);
    CGEventSetFlags(e, flags[i]);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    usleep(40000);
  }
  if (source) CFRelease(source);
}

static BOOL InFront(pid_t pid) {
  return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid;
}

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 3 || (strcmp(argv[1], "previous-space") != 0 && strcmp(argv[1], "previous-app") != 0
                     && strcmp(argv[1], "next-window") != 0)) {
      fprintf(stderr, "usage: key previous-space|previous-app|next-window <pid>\n");
      return 2;
    }
    pid_t pid = atoi(argv[2]);
    if (strcmp(argv[1], "next-window") == 0) {
      if (!InFront(pid)) {
        NSRunningApplication* front = NSWorkspace.sharedWorkspace.frontmostApplication;
        printf("not front: %s (pid %d) is\n", front.localizedName.UTF8String ?: "nothing", front.processIdentifier);
        return 3;
      }
      // Command held around the key above tab (50 on every layout: the shortcut is stored by key code), as a keyboard sends them.
      CGKeyCode keys[4] = {55, 50, 50, 55};
      bool downs[4] = {true, true, false, false};
      CGEventFlags flags[4] = {kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, 0};
      Press(4, keys, downs, flags);
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
      printf("pressed\n");
      return 0;
    }
    if (strcmp(argv[1], "previous-app") == 0) {
      // Command held around the tab, as a keyboard sends them (55: left command, 48: tab).
      CGKeyCode keys[4] = {55, 48, 48, 55};
      bool downs[4] = {true, true, false, false};
      CGEventFlags flags[4] = {kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, kCGEventFlagMaskCommand, 0};
      Press(4, keys, downs, flags);
      // The workspace learns of the change through the run loop.
      for (int i = 0; i < 60 && !InFront(pid); i++) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
      if (InFront(pid)) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]]; printf("front\n"); return 0; }
      NSRunningApplication* front = NSWorkspace.sharedWorkspace.frontmostApplication;
      printf("not front: %s (pid %d) is\n", front.localizedName.UTF8String ?: "nothing", front.processIdentifier);
      return 3;
    }
    if (!BigWindowOnScreen(pid)) { printf("no space change: pid %d has no full-screen window on screen to leave\n", pid); return 3; }
    // Control held around the arrow, as a keyboard sends them: the window server reads Mission Control's shortcut from
    // the modifier state, not from flags set on the arrow alone (59: left control, 123: the left arrow).
    CGKeyCode keys[4] = {59, 123, 123, 59};
    bool downs[4] = {true, true, false, false};
    CGEventFlags arrow = kCGEventFlagMaskControl | kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad;
    CGEventFlags flags[4] = {kCGEventFlagMaskControl, arrow, arrow, 0};
    Press(4, keys, downs, flags);
    BOOL changed = NO;
    for (int i = 0; i < 60 && !(changed = !BigWindowOnScreen(pid)); i++) usleep(50000);
    // The Space's slide: what is on the desktop is only in front once it has settled.
    if (changed) { usleep(800000); printf("space changed\n"); return 0; }
    printf("no space change%s\n", AXIsProcessTrusted() ? "" : "; no Accessibility permission to post keys");
    return 3;
  }
}
