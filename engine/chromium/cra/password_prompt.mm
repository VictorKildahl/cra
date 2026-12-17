// Cra's sheet for Chrome's "Save password?" bubble (chrome/browser/cra_password_prompt_hook.h): Chrome is about to show
// its bubble for a page of Cra's, hanging from a key icon in a toolbar Cra doesn't draw, and Cra's app asks instead, in
// Arc's sheet with the key tile (GitHub #1513). Only the save prompt is taken; updating a saved password, the
// confirmation after a save, and every other password bubble stay Chrome's.
//
// Taken, the prompt is held here as Chrome's view holds it: by a SaveUpdateBubbleController of its own, made once the
// app's sheet is up, as the bubble makes it when it shows (so Chrome counts it shown), answered as the bubble's buttons answer it, and destroyed as the
// bubble's widget closes (so Chrome counts it hidden). Chrome has one password bubble up at a time and so has this: a
// new prompt, Chrome closing its bubble, and the page going all take the sheet down unanswered.

#include "cra/password_prompt.h"

#include <memory>
#include <utility>

#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/ui/passwords/bubble_controllers/save_update_bubble_controller.h"
#include "chrome/browser/ui/passwords/passwords_model_delegate.h"
#include "components/password_manager/core/browser/password_form.h"
#include "components/password_manager/core/common/password_manager_ui.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "url/origin.h"

namespace cra {
namespace {

// PasswordSavePrompt.Answer's raw values (Packages/CraCore/Sources/CraCore/PasswordSavePrompt.swift).
enum Answer : NSInteger { kSave = 0, kNotNow = 1, kNever = 2, kDismissed = 3 };

// The prompt Cra's sheet asks now: the controller Chrome's view would hold, and how to take the sheet down.
class SaveAsk : public content::WebContentsObserver {
 public:
  SaveAsk(content::WebContents* contents,
          base::WeakPtr<PasswordsModelDelegate> delegate,
          PasswordBubbleControllerBase::DisplayReason reason)
      : content::WebContentsObserver(contents), delegate_(std::move(delegate)), reason_(reason) {}

  // The app's sheet is up: the bubble's controller is made, which tells Chrome the bubble showed.
  void Asked(PasswordPromptWithdraw withdraw) {
    withdraw_ = withdraw;
    Show();
  }

  // The sheet's answer, as the bubble's buttons give it. Destroying the controller after it is the bubble closing.
  void Answer(NSInteger answer) {
    // Answered before the app said its sheet was up: shown now, so the answer counts.
    Show();
    if (!controller_) {
      return;  // The page's password manager went meanwhile.
    }
    switch (answer) {
      case kSave:
        controller_->OnSaveClicked();
        break;
      case kNotNow:
        controller_->OnNotNowClicked();
        break;
      case kNever:
        controller_->OnNeverForThisSiteClicked();
        break;
      default:
        break;
    }
    controller_.reset();
  }

  // Chrome took the prompt back: the sheet goes, and its answer, now or later, finds nothing to answer.
  void Withdraw() {
    PasswordPromptWithdraw withdraw = withdraw_;
    withdraw_ = nil;
    controller_.reset();
    if (withdraw) {
      withdraw();
    }
  }

 private:
  // content::WebContentsObserver: the page went, and its prompt with it.
  void WebContentsDestroyed() override;

  void Show() {
    if (!controller_ && !shown_ && delegate_) {
      controller_ = std::make_unique<SaveUpdateBubbleController>(delegate_, reason_);
    }
    shown_ = true;
  }

  base::WeakPtr<PasswordsModelDelegate> delegate_;
  const PasswordBubbleControllerBase::DisplayReason reason_;
  bool shown_ = false;
  std::unique_ptr<SaveUpdateBubbleController> controller_;
  PasswordPromptWithdraw withdraw_;
};

// The one prompt up, as Chrome's g_manage_passwords_bubble_.
SaveAsk* g_asking = nullptr;

// Takes the prompt up out of g_asking first, so whatever its answer or withdrawal makes Chrome do (close its bubble,
// show the next) finds none up.
std::unique_ptr<SaveAsk> TakeAsking() {
  return std::unique_ptr<SaveAsk>(std::exchange(g_asking, nullptr));
}

void SaveAsk::WebContentsDestroyed() {
  if (g_asking == this) {
    TakeAsking()->Withdraw();
  }
}

}  // namespace

bool TakePasswordPrompt(content::WebContents* contents, bool user_action, PasswordPromptAsker ask) {
  base::WeakPtr<PasswordsModelDelegate> delegate = PasswordsModelDelegateFromWebContents(contents);
  if (!delegate || delegate->GetState() != password_manager::ui::PENDING_PASSWORD_STATE) {
    return false;
  }
  // Chrome closes the bubble up before it shows another; so does Cra its sheet.
  ClosePasswordPrompt(nullptr);
  // What the sheet says.
  const password_manager::PasswordForm& form = delegate->GetPendingPassword();
  url::Origin origin = url::Origin::Create(form.url);
  NSDictionary<NSString*, id>* prompt = @{
    @"host" : base::SysUTF8ToNSString(origin.opaque() ? std::string() : origin.host()),
    @"username" : base::SysUTF16ToNSString(form.username_value),
  };
  auto* asking = new SaveAsk(contents, delegate,
                             user_action ? PasswordBubbleControllerBase::DisplayReason::kUserAction
                                         : PasswordBubbleControllerBase::DisplayReason::kAutomatic);
  g_asking = asking;
  PasswordPromptWithdraw withdraw = ask(contents, prompt, ^(NSInteger answer) {
    if (g_asking == asking) {
      TakeAsking()->Answer(answer);
    }
  });
  if (g_asking != asking) {
    // Answered, or taken back, before `ask` returned: Chrome shows nothing.
    return true;
  }
  if (!withdraw) {
    // The app left it to Chrome, which never hears of Cra's: its own bubble shows.
    TakeAsking();
    return false;
  }
  asking->Asked(withdraw);
  return true;
}

void ClosePasswordPrompt(content::WebContents* contents) {
  if (g_asking && (!contents || g_asking->web_contents() == contents)) {
    TakeAsking()->Withdraw();
  }
}

}  // namespace cra
