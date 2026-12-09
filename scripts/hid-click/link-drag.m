// link-drag <pid> <fx> <fy> <url> [front|behind]: a link dragged from another app onto <pid>'s main window, through the window server
// as a hand drags it (#1332: whether the drop brings Cra forward). A small window of its own, just right of the target,
// holds the link and comes to the front, so <pid> is in the background; the drag goes from it to fractions fx, fy of
// <pid>'s largest window and lets go. Drags only when <pid>'s window is the one in front at the drop point and its own at
// the start (the pointer, the Dock's and Notification Centre's layers aside), so it never drops into another app.
// Prints "dropped a link at <x> <y>: <operation>", or what is in the way and exits 3. A second later, while its own window
// is still up (once it quits macOS may hand the front to <pid>), it says whether <pid> came to the front, and exits 4 when
// that isn't the `front` or `behind` asked for. Built by scenario.sh's `drag link`.
#import <AppKit/AppKit.h>

static NSString* gURL;
static NSString* gExpected;

@interface LinkSource : NSView <NSDraggingSource>
@end

@implementation LinkSource
- (void)drawRect:(NSRect)rect {
  [[NSColor systemBlueColor] set];
  NSRectFill(self.bounds);
}
- (NSDragOperation)draggingSession:(NSDraggingSession*)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
  return NSDragOperationCopy | NSDragOperationLink | NSDragOperationGeneric;
}
- (void)draggingSession:(NSDraggingSession*)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation {
  printf("dropped a link at %.0f %.0f: %s\n", point.x, point.y, operation == NSDragOperationNone ? "refused" : "taken");
}
- (void)mouseDown:(NSEvent*)event {
}
- (void)mouseDragged:(NSEvent*)event {
  static BOOL started = NO;
  if (started) return;
  started = YES;
  NSPasteboardItem* item = [NSPasteboardItem new];
  [item setString:gURL forType:NSPasteboardTypeURL];
  [item setString:gURL forType:NSPasteboardTypeString];
  NSDraggingItem* dragged = [[NSDraggingItem alloc] initWithPasteboardWriter:item];
  [dragged setDraggingFrame:NSMakeRect(0, 0, 40, 20) contents:[NSImage imageNamed:NSImageNameNetwork]];
  [self beginDraggingSessionWithItems:@[ dragged ] event:event source:self];
}
@end

static void Post(CGEventType type, CGPoint p) {
  CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, kCGMouseButtonLeft);
  CGEventPost(kCGHIDEventTap, e);
  CFRelease(e);
}

static NSArray* Windows(void) {
  return CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                      kCGNullWindowID));
}

static CGRect Bounds(NSDictionary* w) {
  CGRect r = CGRectZero;
  CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &r);
  return r;
}

// The window in front at p, leaving out the pointer, the Dock's and Notification Centre's layers and see-through ones.
static NSDictionary* InFront(CGPoint p) {
  for (NSDictionary* w in Windows()) {
    if ([w[(id)kCGWindowLayer] intValue] >= 1000 || [w[(id)kCGWindowAlpha] doubleValue] <= 0.01) continue;
    NSString* bundle =
        [NSRunningApplication runningApplicationWithProcessIdentifier:[w[(id)kCGWindowOwnerPID] intValue]].bundleIdentifier;
    if ([@[ @"com.apple.dock", @"com.apple.notificationcenterui" ] containsObject:bundle ?: @""]) continue;
    if (CGRectContainsPoint(Bounds(w), p)) return w;
  }
  return nil;
}

int main(int argc, char** argv) {
  @autoreleasepool {
    if (argc < 5) {
      fprintf(stderr, "usage: link-drag <pid> <fx> <fy> <url>\n");
      return 2;
    }
    pid_t pid = atoi(argv[1]);
    double fx = atof(argv[2]), fy = atof(argv[3]);
    gURL = @(argv[4]);
    gExpected = argc > 5 ? @(argv[5]) : nil;
    CGRect target = CGRectNull;
    double area = 0;
    for (NSDictionary* w in Windows()) {
      if ([w[(id)kCGWindowOwnerPID] intValue] != pid || [w[(id)kCGWindowLayer] intValue] != 0) continue;
      CGRect r = Bounds(w);
      if (r.size.width * r.size.height > area) {
        area = r.size.width * r.size.height;
        target = r;
      }
    }
    if (CGRectIsNull(target)) {
      printf("no window of pid %d on screen\n", pid);
      return 3;
    }
    CGPoint to = CGPointMake(target.origin.x + target.size.width * fx, target.origin.y + target.size.height * fy);
    CGPoint from = CGPointMake(CGRectGetMaxX(target) + 90, to.y);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    CGFloat top = NSScreen.screens[0].frame.size.height;  // Cocoa's y runs up from the main display's bottom
    NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(from.x - 40, top - from.y - 40, 80, 80)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.contentView = [LinkSource new];
    window.level = NSFloatingWindowLevel;
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    // Waits until this window is in front at the start, at most 5 s: GitHub's virtual Mac had not shown it after the
    // fixed 0.8 s this waited before, and the drag never started (9 Dec 2026).
    __block void (^look)(int) = nil;
    look = ^(int left) {
      NSDictionary* atDrop = InFront(to);
      NSDictionary* atStart = InFront(from);
      if (([atStart[(id)kCGWindowOwnerPID] intValue] != getpid() || [atDrop[(id)kCGWindowOwnerPID] intValue] != pid) && left > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ look(left - 1); });
        return;
      }
      if ([atDrop[(id)kCGWindowOwnerPID] intValue] != pid) {
        printf("not dragged: %s is in front at %.0f %.0f\n", [atDrop[(id)kCGWindowOwnerName] UTF8String] ?: "nothing", to.x, to.y);
        exit(3);
      }
      if ([atStart[(id)kCGWindowOwnerPID] intValue] != getpid()) {
        printf("not dragged: %s is in front at the start\n", [atStart[(id)kCGWindowOwnerName] UTF8String] ?: "nothing");
        exit(3);
      }
      CGRect into = Bounds(atDrop);
      printf("into window %d (%.0fx%.0f)\n", [atDrop[(id)kCGWindowNumber] intValue], into.size.width, into.size.height);
      Post(kCGEventMouseMoved, from);
      usleep(100000);
      Post(kCGEventLeftMouseDown, from);
      usleep(250000);
      int steps = 60;
      for (int i = 1; i <= steps; i++) {
        Post(kCGEventLeftMouseDragged, CGPointMake(from.x + (to.x - from.x) * i / steps, from.y + (to.y - from.y) * i / steps));
        usleep(16000);
      }
      usleep(400000);
      Post(kCGEventLeftMouseUp, to);
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1000 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        BOOL front = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].isActive;
        printf("then %s\n", front ? "in front" : "behind");
        if (gExpected && ![gExpected isEqualToString:front ? @"front" : @"behind"]) exit(4);
        exit(0);
      });
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ look(47); });
    [NSApp run];
  }
}
