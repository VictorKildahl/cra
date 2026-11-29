// #951: JavaScript's native sheet follows its page until the user or Chromium closes it.
#import "cra/page_dialog_sheet.h"

static void require(BOOL condition, const char* message) {
  if (!condition) {
    fprintf(stderr, "page dialog sheet: %s\n", message);
    exit(1);
  }
}

static void waitFor(BOOL (^condition)(void), const char* message) {
  NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:3];
  while (!condition() && deadline.timeIntervalSinceNow > 0) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
  }
  require(condition(), message);
}

static void drainMainQueue(void) {
  __block BOOL nextTurn = NO;
  dispatch_async(dispatch_get_main_queue(), ^{ nextTurn = YES; });
  waitFor(^BOOL { return nextTurn; }, "the main queue did not drain");
}

static NSWindow* browserWindow(void) {
  NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(40, 80, 800, 520)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered defer:NO];
  window.releasedWhenClosed = NO;
  [window orderBack:nil];
  return window;
}

static CraPageDialogSheet* prompt(void) {
  return [[CraPageDialogSheet alloc] initWithTitle:@"example.test says" message:@"Name?"
                                           accept:@"OK" cancel:@"Cancel" prompt:@"Ada"];
}

static NSWindow* sheetIn(NSWindow* window) {
  for (NSWindow* child in window.childWindows) {
    if (child.attachedSheet) return child.attachedSheet;
  }
  return nil;
}

static BOOL sheetIsOverPage(NSWindow* sheet, NSView* page) {
  NSRect rect = [page.window convertRectToScreen:[page convertRect:page.bounds toView:nil]];
  return sheet.isSheet && sheet.visible && sheet.sheetParent.parentWindow == page.window
      && fabs(NSMidX(sheet.frame) - NSMidX(rect)) < 3 && fabs(NSMidY(sheet.frame) - NSMidY(rect)) < 3;
}

int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    NSWindow* first = browserWindow();
    NSWindow* second = browserWindow();
    NSView* pane = [[NSView alloc] initWithFrame:NSMakeRect(400, 0, 400, 500)];
    NSView* page = [[NSView alloc] initWithFrame:pane.bounds];
    [pane addSubview:page];
    [first.contentView addSubview:pane];

    __block NSUInteger answers = 0;
    __block NSModalResponse answer = NSModalResponseAbort;
    void (^answered)(NSModalResponse) = ^(NSModalResponse response) {
      require(!sheetIn(first) && !sheetIn(second), "the page resumed before its sheet was removed");
      answers++;
      answer = response;
    };

    CraPageDialogSheet* dialog = prompt();
    [dialog showOverView:page completion:answered];
    waitFor(^BOOL { return sheetIsOverPage(sheetIn(first), page); }, "the sheet never opened over the right pane");
    NSWindow* sheet = sheetIn(first);
    [pane setFrameOrigin:NSMakePoint(0, 0)];
    waitFor(^BOOL { return sheetIsOverPage(sheet, page); }, "the sheet stayed over the old pane");
    pane.hidden = YES;
    waitFor(^BOOL { return !sheet.visible && !sheetIn(first); }, "a hidden page left its sheet visible");
    [pane removeFromSuperview];
    [second.contentView addSubview:pane];
    pane.hidden = NO;
    waitFor(^BOOL { return sheetIsOverPage(sheet, page); }, "the sheet did not follow its page into another window");
    require(!answers, "moving the page answered its prompt");

    NSButton* ok = (NSButton*)sheet.defaultButtonCell.controlView;
    [ok performClick:nil];
    waitFor(^BOOL { return answers == 1; }, "the default button did not answer the prompt");
    require(answer == NSAlertFirstButtonReturn && [[dialog userInput] isEqual:@"Ada"],
            "accepting the prompt lost its response or default value");

    // Chromium can dismiss a dialog before AppKit gets its first main-queue turn.
    dialog = prompt();
    [dialog showOverView:page completion:answered];
    require(!sheetIn(second), "showing the sheet during Chromium setup was not deferred");
    [dialog close];
    drainMainQueue();
    require(!sheetIn(second) && answers == 1, "closing before presentation showed or answered the prompt");

    dialog = prompt();
    [dialog showOverView:page completion:answered];
    waitFor(^BOOL { return sheetIn(second).visible; }, "the prompt to dismiss did not open");
    sheet = sheetIn(second);
    [dialog close];
    drainMainQueue();
    require(!sheet.visible && !second.childWindows.count, "Chromium dismissed its prompt but the sheet still covers the page");
    require(answers == 1, "dismissing a visible prompt sent a second answer to Chromium");

    dialog = prompt();
    [dialog showOverView:page completion:answered];
    waitFor(^BOOL { return sheetIn(second).visible; }, "the next prompt did not open");
    [second close];
    waitFor(^BOOL { return answers == 2; }, "closing the owner did not resolve the prompt");
    require(answer == NSModalResponseAbort, "closing the owner accepted the prompt");
    [dialog close];
    [first close];
    require(answers == 2, "a dismissed prompt answered twice");
    puts("Page dialog sheets passed");
  }
}
