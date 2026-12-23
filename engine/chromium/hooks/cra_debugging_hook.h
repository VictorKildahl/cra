// Cra's hook into Chrome's remote debugging (engine/chromium in the Cra repository;
// patches/cra-remote-debugging.patch). //cra sets it; Chrome never does.
#ifndef CHROME_BROWSER_CRA_DEBUGGING_HOOK_H_
#define CHROME_BROWSER_CRA_DEBUGGING_HOOK_H_

#include "base/functional/callback.h"

namespace cra {

// A tool on this Mac wants to debug the browser, with "Allow remote debugging" on at chrome://inspect
// (ChromeDevToolsManagerDelegate::AcceptDebugging): Cra asks in its own dialog, where Chrome's would sit on a window
// Cra never shows (GitHub #2427). Cra runs `answer` once: true lets that one connection in, false refuses it.
using DebuggingApprovalHook = void (*)(base::OnceCallback<void(bool)> answer);
inline DebuggingApprovalHook g_debugging_approval = nullptr;

}  // namespace cra

#endif  // CHROME_BROWSER_CRA_DEBUGGING_HOOK_H_
