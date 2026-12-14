// click: a real left click, through the window server as a mouse sends it, for scenarios about what a click on
// an app that isn't in front does (#659: Cra comes forward for it before AppKit makes it active).
//   click <pid> <x> <y> drag <x2> <y2>   a real drag from the first point to the second: pressed, held 250 ms, moved in
//                         2 pt steps at 60 Hz, held, let go, as a hand drags a sidebar row (#831); both points must be <pid>'s
//   click <pid> <x> <y> [n]   top-left screen points, n clicks (2 a double click, as a mouse sends it: click states 1
//                         then 2 at the system's pace; 0 only moves the pointer there, #743); clicks only when the window in front at that point is <pid>'s
//                         (a move alone may also go where no window is, #1651)
//                         (the Dock's and Notification Centre's full-screen layers aside), so it never lands in
//                         another app; prints "clicked <x> <y>", or what is there instead and exits 3
// Built by scripts/scenario.sh's `click` lines.
#import <AppKit/AppKit.h>

static NSString* OwnerAt(CGPoint p, pid_t* pid) {
  NSArray* list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                               kCGNullWindowID));
  for (NSDictionary* w in list) {
    NSString* owner = w[(id)kCGWindowOwnerName];
    if ([w[(id)kCGWindowLayer] intValue] >= 1000 || [w[(id)kCGWindowAlpha] doubleValue] <= 0) continue;
    // By bundle id: the owner's name is localised ("Notification Centre" on a British Mac).
    NSString* bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:[w[(id)kCGWindowOwnerPID] intValue]].bundleIdentifier;
    if ([@[ @"com.apple.dock", @"com.apple.notificationcenterui" ] containsObject:bundle ?: @""] ||
        [owner isEqualToString:@"Window Server"]) continue;
    CGRect r;
    if (!CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r) || !CGRectContainsPoint(r, p)) continue;
    *pid = [w[(id)kCGWindowOwnerPID] intValue];
    return owner ?: @"?";
  }
  *pid = 0;
  return @"nothing";
}

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 4) { fprintf(stderr, "usage: click <pid> <x> <y> [clicks]\n"); return 2; }
    pid_t want = atoi(argv[1]);
    CGPoint p = CGPointMake(atof(argv[2]), atof(argv[3]));
    pid_t pid;
    NSString* owner = OwnerAt(p, &pid);
    // A move alone (0 clicks) may also go where no window is: the top edge of a notched screen, above a full-screen
    // window, is nobody's, and that is where macOS slides the window's title bar down (#1651).
    bool moveOnly = argc == 5 && atoi(argv[4]) == 0;
    if (pid != want && !(moveOnly && pid == 0)) { printf("not clicked: %s (pid %d) is in front at %.0f %.0f\n", owner.UTF8String, pid, p.x, p.y); return 3; }
    if (argc > 6 && strcmp(argv[4], "drag") == 0) {
      CGPoint q = CGPointMake(atof(argv[5]), atof(argv[6]));
      owner = OwnerAt(q, &pid);
      if (pid != want) { printf("not dragged: %s (pid %d) is in front at %.0f %.0f\n", owner.UTF8String, pid, q.x, q.y); return 3; }
      CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
      void (^post)(CGEventType, CGPoint) = ^(CGEventType type, CGPoint at) {
        CGEventRef e = CGEventCreateMouseEvent(src, type, at, kCGMouseButtonLeft);
        if (type != kCGEventMouseMoved) CGEventSetIntegerValueField(e, kCGMouseEventClickState, 1);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
      };
      post(kCGEventMouseMoved, p);
      [NSThread sleepForTimeInterval:0.15];
      post(kCGEventLeftMouseDown, p);
      [NSThread sleepForTimeInterval:0.25];
      int steps = MAX(1, (int)ceil(hypot(q.x - p.x, q.y - p.y) / 2));
      for (int i = 1; i <= steps; i++) {
        double t = (double)i / steps;
        post(kCGEventLeftMouseDragged, CGPointMake(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t));
        [NSThread sleepForTimeInterval:1.0 / 60];
      }
      [NSThread sleepForTimeInterval:0.4];
      post(kCGEventLeftMouseUp, q);
      CFRelease(src);
      printf("dragged %.0f %.0f to %.0f %.0f\n", p.x, p.y, q.x, q.y);
      return 0;
    }
    int clicks = argc > 4 ? MAX(0, atoi(argv[4])) : 1;
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef move = CGEventCreateMouseEvent(src, kCGEventMouseMoved, p, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, move);
    CFRelease(move);
    [NSThread sleepForTimeInterval:0.15];
    for (int n = 1; n <= clicks; n++) {
      CGEventType types[] = {kCGEventLeftMouseDown, kCGEventLeftMouseUp};
      for (int i = 0; i < 2; i++) {
        CGEventRef e = CGEventCreateMouseEvent(src, types[i], p, kCGMouseButtonLeft);
        CGEventSetIntegerValueField(e, kCGMouseEventClickState, n);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
        [NSThread sleepForTimeInterval:0.08];
      }
    }
    CFRelease(src);
    printf("%s %.0f %.0f%s\n", clicks == 0 ? "moved" : "clicked", p.x, p.y, clicks == 2 ? " twice" : "");
    return 0;
  }
}
