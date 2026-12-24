// Cra's hooks into Chrome's startup (engine/chromium in the Cra repository). //cra sets them before
// ChromeMain runs; Chrome itself never does, so nothing here changes Chrome's behaviour.
#ifndef CHROME_BROWSER_CRA_ENGINE_HOOKS_H_
#define CHROME_BROWSER_CRA_ENGINE_HOOKS_H_

#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "base/files/file_path.h"
#include "base/functional/callback.h"
#include "ui/base/window_open_disposition.h"

class ChromeBrowserMainExtraParts;

namespace content {
class BrowserContext;
class WebContents;
struct ContextMenuParams;
struct GlobalRenderFrameHostId;
struct Referrer;
class NavigationThrottleRegistry;
}
namespace ui {
class SimpleMenuModel;
}
class RenderViewContextMenuBase;
namespace base {
class CommandLine;
}
namespace input {
struct NativeWebKeyboardEvent;
}
namespace download {
class DownloadItem;
}
namespace extensions {
class Extension;
}
namespace tab_groups {
class TabGroupId;
}
class GURL;
namespace url {
class Origin;
}

namespace cra {

// Cra's part of the browser process's startup, added after Chrome's own parts.
using ExtraPartsFactory = std::unique_ptr<ChromeBrowserMainExtraParts> (*)();
inline ExtraPartsFactory g_extra_parts_factory = nullptr;

// Cra's app made NSApp, its delegate and its main menu before ChromeMain: Chrome's AppController
// (NSApp's delegate in Chrome) and Chrome's main menu are never made (chrome_browser_main_mac.mm).
inline bool g_embedder_owns_app = false;

// A page asked to come to the front: an extension (chrome.tabs.update with active: true, or chrome.windows.update
// with focused: true for its window's active tab; by_page false) or the page itself (window.focus(), clients.focus()
// after a notification click). Cra selects its tab; Chrome's window never shows (patches/page-activate.patch,
// patches/extension-tab-activate.patch, patches/extension-window-focus.patch). Returns false for a page of an installed
// web app's own window, which does show: Chrome brings that one forward itself (GitHub #1914).
using PageActivationHook = bool (*)(content::WebContents* contents, bool by_page);
inline PageActivationHook g_page_activation = nullptr;

// A page's translate state changed (`state_json`: CraTranslateState plus the step), for Cra's own translate UI
// (Arc's). Returns false when the page isn't one of Cra's, which then keeps Chrome's bubble
// (patches/translate-ui.patch).
using TranslateStateHook = bool (*)(content::WebContents* contents, const std::string& state_json);
inline TranslateStateHook g_translate_state = nullptr;

// A key in a page: before the page sees it (`unhandled` false: Cra's reserved shortcuts) or after the page left
// it (true). -1 for a page that isn't Cra's, which keeps Chrome's handling; else 1 handled, 0 not. Chrome's own
// shortcuts never run for Cra's pages: its window never shows (patches/cra-keys.patch).
using KeyEventHook = int (*)(content::WebContents* contents,
                             const input::NativeWebKeyboardEvent& event,
                             bool unhandled);
inline KeyEventHook g_key_event = nullptr;

// Where a download is saved: Cra's app decides (its save panel, or its Downloads folder) instead of Chrome's
// save panel, for every download (Cra sets download.prompt_for_download). `done` gets the path, or nothing to
// cancel (patches/cra-downloads.patch).
using DownloadPathHook = void (*)(download::DownloadItem* download,
                                  const base::FilePath& suggested_path,
                                  base::OnceCallback<void(std::optional<base::FilePath>)> done);
inline DownloadPathHook g_download_path = nullptr;

// Element fullscreen in a page of Cra's (a video's fullscreen button): Cra's window shows it, Chrome's never
// does. `g_page_fullscreen` enters or leaves (false for a page that isn't Cra's); `g_page_is_fullscreen` is -1
// for a page that isn't Cra's, else 0 or 1 (patches/cra-fullscreen-status.patch).
using PageFullscreenHook = bool (*)(content::WebContents* contents, bool enter);
inline PageFullscreenHook g_page_fullscreen = nullptr;
using PageIsFullscreenHook = int (*)(const content::WebContents* contents);
inline PageIsFullscreenHook g_page_is_fullscreen = nullptr;

// The link under the pointer in a page of Cra's (empty when none), for Cra's own status line. False for a page
// that isn't Cra's.
using TargetURLHook = bool (*)(content::WebContents* contents, const GURL& url);
inline TargetURLHook g_target_url = nullptr;

// Whether a page of Cra's is in the window the user is in: Cra the active app and the page's view in its key
// window. -1 for a page that isn't Cra's, which keeps Chrome's answer (its Browser's window, which for Cra's
// pages is never seen and never active), else 0 or 1. PaymentRequest.show() asks it
// (patches/cra-payments-window.patch), and chrome.action.openPopup() (patches/cra-extension-popup-window.patch).
using PageWindowActiveHook = int (*)(content::WebContents* contents);
inline PageWindowActiveHook g_page_window_active = nullptr;

// The exclusive-access notice Chrome decided for a page ("Press Esc to exit full screen", "Press Esc to show your
// cursor", "Press and hold Esc"), which it hangs on its Browser's never-seen window: Cra shows it over the page
// (patches/cra-exclusive-access-notice.patch). `type` is Chrome's ExclusiveAccessBubbleType (0: none);
// `contents` is the page holding full screen or a lock, or null; `force_update`: show it again even if unchanged.
// True when the page is Cra's and Cra says it: Chrome's own bubble then stays away.
using ExclusiveAccessNoticeHook = bool (*)(content::WebContents* contents, int type, bool force_update);
inline ExclusiveAccessNoticeHook g_exclusive_access_notice = nullptr;

// A copy of Cra on a data folder of its own (CRA_DATA_DIR: a scenario's, a second copy for testing) never makes
// itself the Mac's app for a kind of link a site was let open: that would take mailto: away from the user's real Cra
// or mail app (patches/cra-link-handlers.patch, GitHub #1103).
inline bool g_test_copy = false;

// Whether a page is one of Cra's. Its DevTools never dock into Chrome's window: they open in a DevTools window
// of their own, which Cra's layer takes over (patches/cra-devtools.patch).
using IsCraPageHook = bool (*)(const content::WebContents* contents);
inline IsCraPageHook g_is_cra_page = nullptr;

// Cra's ad and tracker blocking (Settings): whether a subresource or subframe request from `frame` is stopped, as
// CraContentBlocker.h decides. A frame's navigation has no `frame` (Chromium proxies it with no process); `top_frame`
// is then the origin of the page it navigates in, from the navigation's isolation info, or null. Top-level
// navigations never come here (patches/cra-content-blocking.patch).
using BlockRequestHook = bool (*)(const GURL& url,
                                  const content::GlobalRenderFrameHostId& frame,
                                  const url::Origin* top_frame);
inline BlockRequestHook g_block_request = nullptr;

// A Boost's colours for a page of Cra's: Arc's colorize as 6 comma-separated numbers (Boost.tint) that Blink draws
// every colour of the page through but its images (GraphicsContext::SetCraTint), as Arc's Boosts do. Empty for none
// (patches/cra-boost-tint.patch, #602).
using BoostTintHook = std::string (*)(content::WebContents* contents);
inline BoostTintHook g_boost_tint = nullptr;

// A page's context menu, Arc's in Cra's pages (patches/cra-page-menu.patch): Cra changes the model Chrome built,
// runs its own items (ids kCraMenuFirst to kCraMenuLast) and the Chrome ones it takes over (true: done), and
// may run a command instead of showing the menu, or show none (false: not shown).
inline constexpr int kCraMenuFirst = 56700;
inline constexpr int kCraMenuLast = 56799;
inline bool IsCraMenuCommand(int id) {
  return id >= kCraMenuFirst && id <= kCraMenuLast;
}
using PageMenuBuiltHook = void (*)(content::WebContents* contents,
                                   const content::ContextMenuParams& params,
                                   ui::SimpleMenuModel* model);
inline PageMenuBuiltHook g_page_menu_built = nullptr;
using PageMenuCommandHook = bool (*)(content::WebContents* contents,
                                     const content::ContextMenuParams& params,
                                     int command_id);
inline PageMenuCommandHook g_page_menu_command = nullptr;
using PageMenuShowHook = bool (*)(content::WebContents* contents, RenderViewContextMenuBase* menu);
inline PageMenuShowHook g_page_menu_show = nullptr;

// Another launch of Cra handed its command line over (Chrome's process singleton): Cra opens its URLs, Chrome
// opens no window (patches/cra-relaunch.patch).
using RelaunchHook = void (*)(const base::CommandLine& command_line);
inline RelaunchHook g_relaunch = nullptr;

// A link a page of Cra's opens anywhere but in its own tab (a target=_blank or ⌘-click link, a Shift-click,
// window.open, Chrome's split view click): Cra may open it its own way instead (a Peek, a Little Window, a split
// pane, another app), and then Chrome makes no tab (true, patches/cra-links.patch). `keeps_opener`: the new
// page is one its opener holds on to (window.open without noopener), which a Little Window keeps a pop-up rather
// than load in place (#1335). `initiator_origin` and `referrer`: the frame the link is in and what its request says it
// came from, where Chrome still has them (a page made for the link told Cra as it was made).
using LinkOpenHook = bool (*)(content::WebContents* source,
                              const GURL& url,
                              WindowOpenDisposition disposition,
                              bool user_gesture,
                              bool keeps_opener,
                              const std::optional<url::Origin>& initiator_origin,
                              const content::Referrer& referrer);
inline LinkOpenHook g_link_open = nullptr;

// An address no page loads (another app's, Cra's cra-boost:) from a page of Cra's: Cra asks about it over the
// page instead of Chrome's external protocol dialog, which would hang off Chrome's never-shown window (true:
// handled). `initiating_origin`: the origin that started the navigation, which Chrome's dialog names and remembers
// "Always allow" for (an extension's chrome.tabs.update is the extension's own, GitHub #785).
using ExternalProtocolHook = bool (*)(content::WebContents* contents,
                                      const GURL& url,
                                      bool user_gesture,
                                      const std::optional<url::Origin>& initiating_origin);
inline ExternalProtocolHook g_external_protocol = nullptr;

// Cra's navigation throttles, for its pages' own navigations: a link that opens in a Peek, a page Cra shows in
// its WebKit engine.
using NavigationThrottlesHook = void (*)(content::NavigationThrottleRegistry& registry);
inline NavigationThrottlesHook g_navigation_throttles = nullptr;

// A download a page of Cra's starts: Cra may take it instead (an Option-clicked link opens in Split View, as in
// Arc, GitHub #298). `request_origin`: the frame the link is in. True: no download.
using DownloadInterceptHook = bool (*)(content::WebContents* contents, const GURL& url, const std::string& request_origin);
inline DownloadInterceptHook g_download_intercept = nullptr;

// Whether Cra is closing this page of its own. Its beforeunload runs, as in Chrome, but it never asks "Leave site?":
// a tab closed in Cra goes, as in Arc (patches/cra-close-without-asking.patch, GitHub #705).
using ClosingWithoutAskingHook = bool (*)(content::WebContents* contents);
inline ClosingWithoutAskingHook g_closing_without_asking = nullptr;

// Whether Cra manages an installed extension in this profile: a shared extension, which Cra's Settings keep in
// every profile the person picked (GitHub discussion #595). chrome://extensions says "Managed by Cra" for it instead of
// nothing; Cra's ManagementPolicy provider keeps it installed (patches/extension-managed-by-cra.patch).
struct ManagedExtensionText {
  std::string title = "Managed by Cra";
  std::u16string error = u"Cra manages this extension. Remove it, or choose its profiles, in Cra's Settings ▸ Extensions.";
  std::string hint = "Cra manages this extension. Remove it, or choose its profiles, in Cra’s Settings ▸ Extensions.";
};
using ExtensionManagedHook = const ManagedExtensionText* (*)(content::BrowserContext* context,
                                                            const std::string& extension_id);
inline ExtensionManagedHook g_extension_managed = nullptr;

// A shared extension whose data comes from the profile it was set up in (discussion #595's follow-up): the context
// whose chrome.storage.local and .sync it reads and writes from `context`, `context` itself when it isn't one or that
// profile hasn't loaded (patches/extension-shared-storage.patch).
using ExtensionStorageContextHook = content::BrowserContext* (*)(content::BrowserContext* context,
                                                                 const std::string& extension_id);
inline ExtensionStorageContextHook g_extension_storage_context = nullptr;

// The loaded contexts that use `context`'s data for `extension_id`, which storage.onChanged reaches too.
using ExtensionStoragePeersHook = std::vector<content::BrowserContext*> (*)(content::BrowserContext* context,
                                                                           const std::string& extension_id);
inline ExtensionStoragePeersHook g_extension_storage_peers = nullptr;

// An extension's chrome.tabs.group made a new tab group, once it is made: Cra's app names the extension that made a
// group. Chrome keeps no extension with a group: its TabGroupVisualData holds the title, the colour and the closed
// state (patches/cra-extension-tab-group-maker.patch).
using ExtensionMadeTabGroupHook = void (*)(const extensions::Extension* extension, const tab_groups::TabGroupId& group);
inline ExtensionMadeTabGroupHook g_extension_made_tab_group = nullptr;

// Adaptive Dark Mode (Safari 27.3 design): whether a page of Cra's is darkened at paint time by
// Blink's DarkModeFilter (patches/cra-adaptive-dark-mode.patch). Null until Cra configures it;
// when true, GetPreferredColorScheme answers dark (so color-scheme: light dark pages keep their
// own dark style) and OverrideWebPreferences / OverrideWebPreferencesAfterNavigation set
// force_dark_mode_enabled per WebContents with no CSS injection.
using AdaptiveDarkWebContentHook = bool (*)(content::WebContents* contents);
inline AdaptiveDarkWebContentHook g_adaptive_dark_web_content = nullptr;

}  // namespace cra

#endif  // CHROME_BROWSER_CRA_ENGINE_HOOKS_H_
