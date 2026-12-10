// On Chrome's own framework (CRA_ENGINE=chromium in Package.swift) the bridge is built into the framework
// (engine/chromium/cra/bridge.mm); SwiftPM still wants a source file for the CraCEF module.

#import "CraCEF.h"
