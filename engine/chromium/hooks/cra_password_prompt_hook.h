// Cra's hook into Chrome's password bubble (engine/chromium in the Cra repository;
// patches/cra-password-save-prompt.patch). //cra sets both; Chrome never does.
#ifndef CHROME_BROWSER_CRA_PASSWORD_PROMPT_HOOK_H_
#define CHROME_BROWSER_CRA_PASSWORD_PROMPT_HOOK_H_

namespace content {
class WebContents;
}

namespace cra {

// Chrome is about to show its password bubble for `web_contents` (PasswordBubbleViewBase::ShowBubble): Cra may ask a
// "Save password?" in its own sheet instead (GitHub #1513). True when Cra took it, and Chrome shows nothing: Cra then
// answers it as the bubble would, through a SaveUpdateBubbleController of its own. False shows Chrome's bubble.
using PasswordPromptHook = bool (*)(content::WebContents* web_contents, bool user_action);
inline PasswordPromptHook g_password_prompt = nullptr;

// Chrome takes its password bubble down: the one up, wherever it is (`web_contents` null, CloseCurrentBubble), or the
// one for `web_contents` (TabDialogsViews::HideManagePasswordsBubble). Cra's sheet goes the same way, unanswered.
using PasswordPromptCloseHook = void (*)(content::WebContents* web_contents);
inline PasswordPromptCloseHook g_password_prompt_close = nullptr;

}  // namespace cra

#endif  // CHROME_BROWSER_CRA_PASSWORD_PROMPT_HOOK_H_
