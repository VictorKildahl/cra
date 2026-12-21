#import <Foundation/Foundation.h>

/// Runs `block` and returns the Objective-C exception it raised as "name: reason", or nil. Swift can't catch one.
NSString *_Nullable CraTestCatchException(void (^_Nonnull block)(void));
