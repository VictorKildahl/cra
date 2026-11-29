#import "cra/page_dialog_sheet.h"

@implementation CraPageDialogSheet {
  NSAlert* _alert;
  NSTextField* _prompt;
  NSWindow* _anchor;
  void (^_completion)(NSModalResponse);
}

- (instancetype)initWithTitle:(NSString*)title
                      message:(NSString*)message
                       accept:(NSString*)accept
                       cancel:(NSString*)cancel
                       prompt:(NSString*)prompt {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _alert = [[NSAlert alloc] init];
    _alert.messageText = title;
    _alert.informativeText = message;
    NSButton* primary = [_alert addButtonWithTitle:accept];
    if (cancel) {
      [_alert addButtonWithTitle:cancel].keyEquivalent = @"\x1b";
    }
    if (prompt) {
      _prompt = [NSTextField textFieldWithString:prompt];
      _prompt.frame = NSMakeRect(0, 0, 260, _prompt.intrinsicContentSize.height);
      _prompt.target = primary;
      _prompt.action = @selector(performClick:);
      _alert.accessoryView = _prompt;
      _alert.window.initialFirstResponder = _prompt;
    }
  }
  return self;
}

- (NSString*)userInput {
  return _prompt.currentEditor.string ?: _prompt.stringValue ?: @"";
}

- (void)showOverView:(NSView*)view completion:(void (^)(NSModalResponse))completion {
  // This zero-size view receives AppKit's hide and reparent callbacks with the page.
  [view addSubview:self];
  _completion = [completion copy];
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  for (NSNotificationName name in @[NSViewFrameDidChangeNotification, NSViewBoundsDidChangeNotification]) {
    [center addObserver:self selector:@selector(viewGeometryChanged:) name:name object:nil];
  }
  [center addObserver:self selector:@selector(windowUpdated:)
                 name:NSWindowDidChangeOcclusionStateNotification object:nil];
  [center addObserver:self selector:@selector(windowWillClose:) name:NSWindowWillCloseNotification object:nil];
  dispatch_async(dispatch_get_main_queue(), ^{
    [self updateAnchor];
  });
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self updateAnchor];
}

- (void)viewDidHide {
  [super viewDidHide];
  [self updateAnchor];
}

- (void)viewDidUnhide {
  [super viewDidUnhide];
  [self updateAnchor];
}

- (void)viewGeometryChanged:(NSNotification*)notification {
  if ([self isDescendantOf:notification.object]) {
    [self updateAnchor];
  }
}

- (void)windowUpdated:(NSNotification*)notification {
  if (notification.object == self.window) {
    [self updateAnchor];
  }
}

- (void)windowWillClose:(NSNotification*)notification {
  if (notification.object == self.window) {
    void (^completion)(NSModalResponse) = _completion;
    [self close];
    if (completion) {
      completion(NSModalResponseAbort);
    }
  }
}

- (void)updateAnchor {
  if (!_completion) {
    return;
  }
  NSView* page = self.superview;
  NSWindow* owner = self.window;
  // A non-clipping view can report a visibleRect larger than its own bounds.
  NSRect bounds = NSIntersectionRect(page.bounds, page.visibleRect);
  if (!owner.visible || owner.miniaturized || self.hiddenOrHasHiddenAncestor || NSIsEmptyRect(bounds)) {
    if (_anchor.parentWindow) {
      [_anchor.parentWindow removeChildWindow:_anchor];
      [_anchor orderOut:nil];
    }
    return;
  }

  NSRect frame = [owner convertRectToScreen:[page convertRect:bounds toView:nil]];
  BOOL firstPresentation = !_anchor;
  if (firstPresentation) {
    // AppKit centers its sheet on a window. Use the pane's screen rect, including for a vertical split.
    _anchor = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless
                                           backing:NSBackingStoreBuffered defer:NO];
    _anchor.releasedWhenClosed = NO;
    _anchor.hasShadow = NO;
    _anchor.opaque = NO;
    _anchor.backgroundColor = NSColor.clearColor;
    _anchor.excludedFromWindowsMenu = YES;
  }
  if (_anchor.parentWindow != owner) {
    [_anchor.parentWindow removeChildWindow:_anchor];
    [owner addChildWindow:_anchor ordered:NSWindowAbove];
  }
  if (!NSEqualRects(_anchor.frame, frame)) {
    [_anchor setFrame:frame display:YES];
  }
  if (firstPresentation) {
    __weak CraPageDialogSheet* weakSelf = self;
    [_alert beginSheetModalForWindow:_anchor completionHandler:^(NSModalResponse response) {
      [weakSelf sheetEnded:response];
    }];
  }
}

- (void)sheetEnded:(NSModalResponse)response {
  void (^completion)(NSModalResponse) = _completion;
  if (completion) {
    _completion = nil;
    [self removePresentation];
    completion(response);
  }
}

- (void)removePresentation {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [self removeFromSuperview];
  if (_anchor) {
    [_alert.window orderOut:nil];
    [_anchor.parentWindow removeChildWindow:_anchor];
    [_anchor close];
    _anchor = nil;
  }
}

- (void)close {
  _completion = nil;
  if (_anchor.attachedSheet) {
    [_anchor endSheet:_alert.window returnCode:NSModalResponseAbort];
  }
  [self removePresentation];
}

@end
