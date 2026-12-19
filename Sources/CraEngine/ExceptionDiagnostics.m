// What a crash report says when AppKit stops Cra on an Objective-C exception (crash-window-layout-exception).
//
// Chrome makes every uncaught exception fatal (NSApplicationCrashOnExceptions, content/app/mac_init.mm), and AppKit
// ends the app through +[NSApplication _crashOnException:]. macOS 27 also catches an exception a view throws in
// -layout and calls that method from inside its catch, after the stack that threw is gone: those reports had no
// exception name, no reason and no backtrace, so nothing said which view or why.
//
// Cra now ends the app itself there, with the exception's name, reason and the frames it was thrown from as the
// process's termination reason (abort_with_reason). macOS puts that text in the report's `termination.reasons`, which
// Cra's reports already carry and redact (docs/sharing.md). The crash-info section (`asi`) would be the obvious place,
// but macOS 26 leaves out what a non-Apple image writes there, and of the reason namespaces only a few keep their
// text: FrontBoard's is the one that doesn't claim a hang, a library or the GPU. The name and reason also go in as the
// crashing queue's label (127 bytes), which every report shows. Frames are image+offset, no paths.

#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <string.h>

#import "CraEngine.h"

// libsystem_kernel, declared in xnu's sys/reason.h (not in the SDK); libobjc and Foundation end processes with it.
extern void abort_with_reason(uint32_t reason_namespace, uint64_t reason_code, const char *reason_string,
                              uint64_t reason_flags) __attribute__((noreturn));
// OS_REASON_SPRINGBOARD, shown as FRONTBOARD; its text reaches the report (macOS 26).
static const uint32_t CraReasonNamespace = 10;
// "CraObjC", so the code says whose it is.
static const uint64_t CraReasonCode = 0x4372614F626A43;

// The kernel keeps 1023 bytes of a termination reason.
static char craExceptionText[1024];

static NSUInteger CraBytes(NSString *text) {
  return [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}

NSString *CraFatalExceptionDescription(NSException *exception) {
  NSString *reason = exception.reason ?: @"(no reason)";
  if (reason.length > 400) reason = [[reason substringToIndex:400] stringByAppendingString:@"…"];
  NSMutableString *text =
      [NSMutableString stringWithFormat:@"Cra stopped on %@: %@", exception.name ?: @"(no name)", reason];
  NSArray<NSNumber *> *addresses = exception.callStackReturnAddresses;
  // From the frame that raised: __exceptionPreprocess and objc_exception_throw say nothing.
  NSUInteger first = 0;
  for (NSUInteger i = 0; i < MIN(addresses.count, (NSUInteger)4); i++) {
    Dl_info info;
    if (dladdr((const void *)(uintptr_t)addresses[i].unsignedLongLongValue, &info) && info.dli_sname &&
        strcmp(info.dli_sname, "objc_exception_throw") == 0) {
      first = i + 1;
    }
  }
  if (first < addresses.count) [text appendString:@"\nthrown at:"];
  for (NSUInteger i = first; i < addresses.count; i++) {
    uintptr_t pc = (uintptr_t)addresses[i].unsignedLongLongValue;
    Dl_info info;
    NSString *frame;
    if (dladdr((const void *)pc, &info) && info.dli_fname) {
      const char *slash = strrchr(info.dli_fname, '/');
      frame = [NSString stringWithFormat:@"\n  %s+0x%lx", slash ? slash + 1 : info.dli_fname,
                                         (unsigned long)(pc - (uintptr_t)info.dli_fbase)];
    } else {
      frame = [NSString stringWithFormat:@"\n  0x%lx", (unsigned long)pc];
    }
    // Whole frames only, within what the kernel keeps.
    if (CraBytes(text) + CraBytes(frame) > sizeof(craExceptionText) - 1) break;
    [text appendString:frame];
  }
  return text;
}

void CraRecordFatalException(NSException *exception) {
  if (![exception isKindOfClass:[NSException class]]) return;
  strlcpy(craExceptionText, CraFatalExceptionDescription(exception).UTF8String ?: "", sizeof(craExceptionText));
  // Also on stderr, which scenarios and test copies keep (stdout.log).
  fprintf(stderr, "%s\n", craExceptionText);
  fflush(stderr);
}

const char *CraRecordedFatalException(void) {
  return craExceptionText[0] ? craExceptionText : NULL;
}

static IMP craOriginalCrashOnException;

static void CraCrashOnException(id self, SEL _cmd, NSException *exception) {
  if (![exception isKindOfClass:[NSException class]]) {
    ((void (*)(id, SEL, id))craOriginalCrashOnException)(self, _cmd, exception);
    return;
  }
  CraRecordFatalException(exception);
  // The first line (name and reason) as the queue the crash happens on: a second place the report shows it.
  char label[128];
  size_t firstLine = strcspn(craExceptionText, "\n");
  strlcpy(label, craExceptionText, MIN(sizeof(label), firstLine + 1));
  dispatch_queue_t queue = dispatch_queue_create(label, DISPATCH_QUEUE_SERIAL);
  dispatch_sync(queue, ^{
    abort_with_reason(CraReasonNamespace, CraReasonCode, craExceptionText, 0);
  });
}

BOOL CraInstallExceptionDiagnostics(void) {
  if (craOriginalCrashOnException) return YES;
  Method method = class_getClassMethod([NSApplication class], NSSelectorFromString(@"_crashOnException:"));
  // AppKit's private method, (void)+_crashOnException:(NSException *): left alone if it is gone or changed.
  if (!method || strcmp(method_getTypeEncoding(method), "v24@0:8@16") != 0) return NO;
  craOriginalCrashOnException = method_setImplementation(method, (IMP)CraCrashOnException);
  return YES;
}
