// front: brings an app forward from outside it, as a person's click on its window does, for scenarios that need Cra in
// front (cra://debug?activate=1). Since macOS 14 an app can't take the front from the app in use: NSApp.activate is a
// request the active app has to yield to, so a copy started from a terminal stayed behind the editor and every real
// click on it was refused (sidebar-row-click-behind, 3 Dec 2026). Accessibility's AXFrontmost can; without the
// Accessibility permission it changes nothing, and nothing else is in front on a machine running only the tests.
//   front <pid>   brings <pid> forward with its main window raised; prints "front" once it is the frontmost app, or
//                 what is in front instead and exits 3
// Built by scripts/scenario.sh for `cra://debug?activate=1` in scenarios that require the screen.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static BOOL InFront(pid_t pid) {
  return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid;
}

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: front <pid>\n"); return 2; }
    pid_t pid = atoi(argv[1]);
    NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app) { printf("no app with pid %d\n", pid); return 2; }
    AXUIElementRef element = AXUIElementCreateApplication(pid);
    if (!InFront(pid)) AXUIElementSetAttributeValue(element, kAXFrontmostAttribute, kCFBooleanTrue);
    // Frontmost alone leaves the app's windows where they were in the window order: Cra had already shown its window
    // for activate=1 while behind, and another app's window stayed over its sidebar. Its main window comes up too.
    CFTypeRef window = NULL;
    if (AXUIElementCopyAttributeValue(element, kAXMainWindowAttribute, &window) == kAXErrorSuccess && window) {
      AXUIElementPerformAction((AXUIElementRef)window, kAXRaiseAction);
      CFRelease(window);
    }
    CFRelease(element);
    // The workspace learns of the change through the run loop.
    for (int i = 0; i < 40 && !InFront(pid); i++) {
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    if (InFront(pid)) { printf("front\n"); return 0; }
    NSRunningApplication* front = NSWorkspace.sharedWorkspace.frontmostApplication;
    printf("not front: %s (pid %d) is%s\n", front.localizedName.UTF8String ?: "nothing", front.processIdentifier,
           AXIsProcessTrusted() ? "" : "; no Accessibility permission to bring it forward");
    return 3;
  }
}
