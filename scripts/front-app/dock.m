// dock: a click on an app's Dock icon, for scenarios: the Dock's own item for the app is pressed through Accessibility,
// as VoiceOver presses it, so the Dock does what a click does (brings the app forward, restores a minimized window the
// way the Dock decides, sends the app its reopen event). The real path, which cra://debug?reopen=1 skips (#2069).
//   dock <pid>   presses the Dock item of the app with that pid (found by its bundle's location); prints
//                "pressed <name>", or why not and exits non-zero
// Built by scripts/scenario.sh for `app dock` in scenarios that require the screen.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static NSArray* Children(AXUIElementRef element) {
  CFTypeRef value = NULL;
  if (AXUIElementCopyAttributeValue(element, kAXChildrenAttribute, &value) != kAXErrorSuccess || !value) return @[];
  return CFBridgingRelease(value);
}

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "usage: dock <pid>\n"); return 2; }
    pid_t pid = atoi(argv[1]);
    NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app.bundleURL) { printf("no app with pid %d\n", pid); return 2; }
    NSString* target = app.bundleURL.URLByResolvingSymlinksInPath.path;
    NSRunningApplication* dock =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"].firstObject;
    if (!dock) { printf("no Dock\n"); return 2; }
    AXUIElementRef dockElement = AXUIElementCreateApplication(dock.processIdentifier);
    int result = 3;
    for (id list in Children(dockElement)) {
      for (id item in Children((__bridge AXUIElementRef)list)) {
        CFTypeRef url = NULL;
        if (AXUIElementCopyAttributeValue((__bridge AXUIElementRef)item, kAXURLAttribute, &url) != kAXErrorSuccess || !url) {
          continue;
        }
        NSURL* itemURL = CFBridgingRelease(url);
        if (![itemURL isKindOfClass:NSURL.class] || ![itemURL.URLByResolvingSymlinksInPath.path isEqualToString:target]) {
          continue;
        }
        AXError pressed = AXUIElementPerformAction((__bridge AXUIElementRef)item, kAXPressAction);
        if (pressed == kAXErrorSuccess) {
          printf("pressed %s\n", app.localizedName.UTF8String ?: "?");
          result = 0;
        } else {
          printf("press refused (%d)%s\n", (int)pressed, AXIsProcessTrusted() ? "" : "; no Accessibility permission");
          result = 4;
        }
        break;
      }
      if (result != 3) break;
    }
    CFRelease(dockElement);
    if (result == 3) printf("no Dock item for %s\n", target.UTF8String);
    return result;
  }
}
