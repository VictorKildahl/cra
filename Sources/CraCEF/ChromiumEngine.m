// On Chrome's own framework (CRA_ENGINE=chromium in Package.swift) the bridge is built into the framework
// (engine/chromium/cra/bridge.mm); SwiftPM still wants a source file for the CraCEF module.

#import "CraCEF.h"

// CraCEF.h: Picture in Picture's overlay goes on with AppKit's exceptions caught (crash-pip-attach-exception).
NSString *CraAttachChildWindow(NSWindow *parent, NSWindow *child, NSWindowOrderingMode place) {
  @try {
    [parent addChildWindow:child ordered:place];
    [child orderFront:nil];
    return nil;
  } @catch (NSException *exception) {
    return [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
  }
}
