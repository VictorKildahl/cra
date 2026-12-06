// key: a real key press through the window server, for scenarios about what macOS itself does with it.
//   key previous-space <pid>   ⌃← (Mission Control's "Move left a space"), as a three-finger swipe to the right does:
//                        from <pid>'s full-screen window's Space to the desktop beside it (#1275); prints "space changed"
//                        once that window is off screen, or "no space change" and exits 3
// Built by scripts/scenario.sh's `space` lines.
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

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 3 || strcmp(argv[1], "previous-space") != 0) { fprintf(stderr, "usage: key previous-space <pid>\n"); return 2; }
    pid_t pid = atoi(argv[2]);
    if (!BigWindowOnScreen(pid)) { printf("no space change: pid %d has no full-screen window on screen to leave\n", pid); return 3; }
    // Control held around the arrow, as a keyboard sends them: the window server reads Mission Control's shortcut from
    // the modifier state, not from flags set on the arrow alone.
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGKeyCode keys[4] = {59, 123, 123, 59};   // left control down, ← down, ← up, control up
    bool downs[4] = {true, true, false, false};
    for (int i = 0; i < 4; i++) {
      CGEventRef e = CGEventCreateKeyboardEvent(source, keys[i], downs[i]);
      CGEventSetFlags(e, (i == 3 ? 0 : kCGEventFlagMaskControl) | (keys[i] == 123 ? kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad : 0));
      CGEventPost(kCGHIDEventTap, e);
      CFRelease(e);
      usleep(40000);
    }
    if (source) CFRelease(source);
    BOOL changed = NO;
    for (int i = 0; i < 60 && !(changed = !BigWindowOnScreen(pid)); i++) usleep(50000);
    // The Space's slide: what is on the desktop is only in front once it has settled.
    if (changed) { usleep(800000); printf("space changed\n"); return 0; }
    printf("no space change%s\n", AXIsProcessTrusted() ? "" : "; no Accessibility permission to post keys");
    return 3;
  }
}
