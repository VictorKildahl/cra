// Cra's sheet for Chrome's extension install prompt (chrome/browser/cra_extension_install_hook.h): Chrome is about to
// show its install dialog for a page of Cra's, and Cra's app may ask instead, in Arc's sheet with Dia's "It can:" box
// (GitHub #998). Taken, the prompt is held here as Chrome's dialog holds it, and `done` runs once with what the dialog
// would run it with: Add Extension accepts; Cancel, Escape and the window closing under the sheet cancel, and so do
// the extension being uninstalled and its profile shutting down, which take the sheet down as they close the dialog.

#include "cra/extension_install_prompt.h"

#include <string>
#include <utility>

#include "base/functional/bind.h"
#include "base/location.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/string_split.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/browser/extensions/extension_install_prompt_show_params.h"
#include "chrome/browser/profiles/profile.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/install_prompt_data.h"
#include "extensions/browser/install_prompt_permissions.h"
#include "extensions/browser/ui_util.h"
#include "extensions/common/extension.h"
#include "ui/gfx/image/image.h"

namespace cra {
namespace {

using extensions::InstallPromptData;

// Chrome's prompt types as ExtensionInstallAsk.Kind's raw values (the two it has no case for read as `other`); nil
// for a type it doesn't name, which reads as `other` too.
NSString* TypeName(InstallPromptData::PromptType type) {
  switch (type) {
    case InstallPromptData::INSTALL_PROMPT:
      return @"install";
    case InstallPromptData::RE_ENABLE_PROMPT:
      return @"reEnable";
    case InstallPromptData::PERMISSIONS_PROMPT:
      return @"permissions";
    case InstallPromptData::EXTERNAL_INSTALL_PROMPT:
      return @"external";
    case InstallPromptData::REMOTE_INSTALL_PROMPT:
      return @"remote";
    case InstallPromptData::REPAIR_PROMPT:
      return @"repair";
    case InstallPromptData::EXTENSION_REQUEST_PROMPT:
      return @"request";
    case InstallPromptData::EXTENSION_PENDING_REQUEST_PROMPT:
      return @"pendingRequest";
    case InstallPromptData::EXTENSION_PARENT_APPROVAL_PROMPT:
      return @"parentApproval";
    default:
      return nil;
  }
}

// The prompt as ExtensionInstallAsk.init(bridge:) reads it, in Chrome's own words and language: the name as Chrome's
// title shows it, each line of "It can:" with the lines Chrome puts under it (each with Chrome's "• ", which CraCore
// drops), and the parts of Chrome's dialog that Cra's sheet doesn't draw.
NSDictionary<NSString*, id>* Dictionary(const InstallPromptData& prompt) {
  NSMutableDictionary<NSString*, id>* out = [NSMutableDictionary dictionary];
  if (NSString* type = TypeName(prompt.type())) {
    out[@"type"] = type;
  }
  out[@"name"] = base::SysUTF16ToNSString(
      extensions::ui_util::GetFixupExtensionNameForUIDisplay(prompt.extension()->name()));
  const extensions::InstallPromptPermissions permissions = prompt.GetPermissions();
  NSMutableArray<NSDictionary<NSString*, id>*>* lines = [NSMutableArray array];
  for (size_t i = 0; i < permissions.permissions.size(); ++i) {
    NSMutableArray<NSString*>* details = [NSMutableArray array];
    if (i < permissions.details.size()) {
      for (const std::u16string& detail : base::SplitString(permissions.details[i], u"\n", base::TRIM_WHITESPACE,
                                                            base::SPLIT_WANT_NONEMPTY)) {
        [details addObject:base::SysUTF16ToNSString(detail)];
      }
    }
    [lines addObject:@{@"line" : base::SysUTF16ToNSString(permissions.permissions[i]), @"details" : details}];
  }
  out[@"permissions"] = lines;
  NSMutableArray<NSString*>* extras = [NSMutableArray array];
  if (prompt.ShouldWithheldPermissionsOnDialogAccept()) {
    [extras addObject:@"siteAccess"];
  }
  if (prompt.has_webstore_data()) {
    [extras addObject:@"storeData"];
  }
  if (prompt.requires_parent_permission()) {
    [extras addObject:@"parentApproval"];
  }
  out[@"extras"] = extras;
  return out;
}

// What Chrome's dialog holds while Cra's sheet asks. It deletes itself once `done` has run.
class InstallAsk : public extensions::ExtensionRegistryObserver {
 public:
  InstallAsk(std::unique_ptr<ExtensionInstallPromptShowParams> show_params,
             ExtensionInstallPrompt::DoneCallback done,
             std::unique_ptr<InstallPromptData> prompt)
      : show_params_(std::move(show_params)), done_(std::move(done)), prompt_(std::move(prompt)) {}

  base::WeakPtr<InstallAsk> GetWeakPtr() { return weak_factory_.GetWeakPtr(); }

  // The app left the prompt to Chrome: what Chrome handed over goes back untouched, and this goes.
  void GiveBack(std::unique_ptr<ExtensionInstallPromptShowParams>& show_params,
                ExtensionInstallPrompt::DoneCallback& done,
                std::unique_ptr<InstallPromptData>& prompt) {
    show_params = std::move(show_params_);
    done = std::move(done_);
    prompt = std::move(prompt_);
    delete this;
  }

  // The app's sheet is up; `withdraw` takes it down. From here on the dialog's reasons to close apply.
  void Asked(ExtensionInstallWithdraw withdraw) {
    withdraw_ = withdraw;
    registry_observation_.Observe(extensions::ExtensionRegistry::Get(show_params_->profile()));
  }

  // The sheet's answer: Add Extension (true), or Cancel, Escape or its window closing (false).
  void Answer(bool accepted) {
    // Observed no more first: accepting installs the extension, which the registry then reports.
    registry_observation_.Reset();
    if (accepted) {
      prompt_->OnDialogAccepted();
    } else {
      prompt_->OnDialogCanceled();
    }
    ExtensionInstallPrompt::DoneCallback done = std::move(done_);
    delete this;
    std::move(done).Run(ExtensionInstallPrompt::DoneCallbackPayload(
        accepted ? ExtensionInstallPrompt::Result::ACCEPTED : ExtensionInstallPrompt::Result::USER_CANCELED));
  }

 private:
  ~InstallAsk() override = default;

  // extensions::ExtensionRegistryObserver: Chrome's dialog closes for these, and cancels as it goes.
  void OnExtensionUninstalled(content::BrowserContext* browser_context,
                              const extensions::Extension* extension,
                              extensions::UninstallReason reason) override {
    if (extension->id() == prompt_->extension()->id()) {
      Withdraw();
    }
  }
  void OnShutdown(extensions::ExtensionRegistry* registry) override { Withdraw(); }

  // On the next turn, as the dialog's widget closes: the sheet goes and the prompt is cancelled. A Cancel the sheet
  // sends as it goes, now or later, finds nothing left to answer.
  void Withdraw() {
    registry_observation_.Reset();
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<InstallAsk> me) {
                         if (!me) {
                           return;
                         }
                         ExtensionInstallWithdraw withdraw = me->withdraw_;
                         me->Answer(false);
                         withdraw();
                       },
                       GetWeakPtr()));
  }

  std::unique_ptr<ExtensionInstallPromptShowParams> show_params_;
  ExtensionInstallPrompt::DoneCallback done_;
  std::unique_ptr<InstallPromptData> prompt_;
  ExtensionInstallWithdraw withdraw_;
  base::ScopedObservation<extensions::ExtensionRegistry, extensions::ExtensionRegistryObserver> registry_observation_{
      this};
  base::WeakPtrFactory<InstallAsk> weak_factory_{this};
};

}  // namespace

bool TakeExtensionInstallPrompt(std::unique_ptr<ExtensionInstallPromptShowParams>& show_params,
                                ExtensionInstallPrompt::DoneCallback& done,
                                std::unique_ptr<extensions::InstallPromptData>& prompt,
                                base::TimeDelta accept_delay,
                                ExtensionInstallAsker ask) {
  // Chrome's dialog CHECKs that there is an extension; without one Chrome keeps its own way.
  if (!prompt->extension() || !show_params->profile()) {
    return false;
  }
  NSDictionary<NSString*, id>* dictionary = Dictionary(*prompt);
  NSImage* icon = prompt->icon().AsNSImage();
  auto* asking = new InstallAsk(std::move(show_params), std::move(done), std::move(prompt));
  base::WeakPtr<InstallAsk> me = asking->GetWeakPtr();
  ExtensionInstallWithdraw withdraw = ask(dictionary, icon, accept_delay.InSecondsF(), ^(BOOL accepted) {
    if (me) {
      me->Answer(accepted);
    }
  });
  if (!me) {
    // Answered before `ask` returned: `done` has run, so Chrome shows nothing.
    return true;
  }
  if (!withdraw) {
    asking->GiveBack(show_params, done, prompt);
    return false;
  }
  asking->Asked(withdraw);
  return true;
}

}  // namespace cra
