// Cra's sheet for Chrome's extension install prompt (extension_install_prompt.mm says what it is).
#ifndef CRA_EXTENSION_INSTALL_PROMPT_H_
#define CRA_EXTENSION_INSTALL_PROMPT_H_

#import <AppKit/AppKit.h>

#include <memory>

#include "base/time/time.h"
#include "chrome/browser/extensions/extension_install_prompt.h"

class ExtensionInstallPromptShowParams;

namespace cra {

// Takes Cra's sheet down unanswered: Chrome took the prompt away.
using ExtensionInstallWithdraw = void (^)(void);
// Asks Cra's app: the prompt as CraCore's ExtensionInstallAsk reads it (its keys in ExtensionInstallAsk.Key), the
// extension's icon (nil without one), how long Add Extension stays off, and `answer` to call once. Returns how to take
// the sheet down, or nil when the app leaves the prompt to Chrome's dialog.
using ExtensionInstallAsker = ExtensionInstallWithdraw (^)(NSDictionary<NSString*, id>* prompt,
                                                          NSImage* icon,
                                                          NSTimeInterval accept_delay,
                                                          void (^answer)(BOOL accepted));

// chrome/browser/cra_extension_install_hook.h's contract: true when `ask` took the prompt, which then holds the three
// and runs `done` once; false leaves them as they were.
bool TakeExtensionInstallPrompt(std::unique_ptr<ExtensionInstallPromptShowParams>& show_params,
                                ExtensionInstallPrompt::DoneCallback& done,
                                std::unique_ptr<extensions::InstallPromptData>& prompt,
                                base::TimeDelta accept_delay,
                                ExtensionInstallAsker ask);

}  // namespace cra

#endif  // CRA_EXTENSION_INSTALL_PROMPT_H_
