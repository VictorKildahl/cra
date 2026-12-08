// Objective-C++ bridge between Swift and CEF. See include/CraCEF.h.
#import "CraCEF.h"

#include "include/views/cef_browser_view.h"
#include "include/views/cef_browser_view_delegate.h"
#include "include/views/cef_window.h"
#include "include/views/cef_window_delegate.h"
#include <crt_externs.h>
#include <atomic>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "include/cef_app.h"
#include "include/cef_task.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_dialog_handler.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_command_ids.h"
#include "include/cef_id_mappers.h"
#include "include/cef_command_line.h"
#include "include/cef_command_handler.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_display_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_render_handler.h"
#include "include/cef_find_handler.h"
#include "include/cef_focus_handler.h"
#include "include/cef_keyboard_handler.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_navigation_entry.h"
#include "include/cef_pack_strings.h"
#include "include/cef_parser.h"
#include "include/cef_permission_handler.h"
#include "include/cef_request_context.h"
#include "include/cef_request_handler.h"
#include "include/cef_resource_bundle.h"
#include "include/cef_resource_request_handler.h"
#include "include/cef_urlrequest.h"
#include "include/cef_version.h"
#include "CraContentBlocker.h"
#include "include/wrapper/cef_helpers.h"
#include "include/wrapper/cef_library_loader.h"

// MARK: - Globals

static CefScopedLibraryLoader* g_libraryLoader = nullptr;
static CefRefPtr<CefRequestContext> g_incognitoContext;
/// Arc's Profiles: one request context per profile folder (spaces that share a profile share it).
static std::map<std::string, CefRefPtr<CefRequestContext>> g_profileContexts;
/// Profiles that finished loading, and browsers waiting for theirs: a Chrome-style
/// browser view can't be made in a profile still loading from disk (CEF returns null).
static NSMutableSet<NSString*>* g_readyProfiles = nil;
static NSMutableDictionary<NSString*, NSMutableArray<CraBrowser*>*>* g_waitingForProfile = nil;
static std::atomic<bool> g_contextInitialized{false};
static std::atomic<int> g_liveBrowsers{0};
static bool g_quitting = false;
static bool g_useChromeStyle = false;
static bool g_useMockKeychain = false;
/// Resolved by Swift from the chosen profile, including environment-free dev launches.
// Extensions/ folders for --load-extension and the profiles each loads in (+setExtensionPaths:profiles:).
static NSArray<NSString*>* g_extensionPaths = nil;
static NSString* g_extensionProfiles = nil;
static BOOL g_chromeHosting = NO;
static NSMutableArray<CraBrowser*>* g_pendingCreation = nil;

/// Settings for every page Cra makes. Chrome style draws its own status bubble flush at the
/// page's bottom left, under Cra's own (StatusBubbleView): one link showed in two bubbles.
static void CraPageSettings(CefBrowserSettings& settings) {
    settings.chrome_status_bubble = STATE_DISABLED;
}
static void (^g_relaunchHandler)(NSArray<NSString*>*) = nil;
static BOOL g_alreadyRunning = NO;
static NSHashTable<CraBrowser*>* g_allBrowsers = nil;
/// Closed tabs whose page stays alive until its downloads end (see -[CraBrowser close]).
static NSMutableSet<CraBrowser*>* g_parkedBrowsers = nil;
static void (^g_strayPageHandler)(NSString*, NSString*) = nil;
static NSRect (^g_pageWindowStartHandler)(NSSize) = nil;
static CraBrowser* (^g_extensionTabHandler)(NSString*, NSString*, BOOL, CraBrowser*) = nil;
static BOOL (^g_appLinkHandler)(CraBrowser*, NSString*, BOOL) = nil;
// Test hook (cra://debug?nextPageMenuCommand=): the next page context menu runs this Chromium command
// instead of showing, as if it had been picked; -1 when none is pending.
static int g_nextPageMenuCommand = -1;
static void (^g_viewSourceHandler)(CraBrowser*, NSString*) = nil;
// The last click (left mouse-up) or Return in any window, for the download Chromium makes of an
// Option-clicked link (#298): where it landed and the keys held. Set in -[CraApplication sendEvent:].
static __weak NSWindow* g_lastPressWindow = nil;
static __weak NSView* g_lastPressView = nil;
static NSEventModifierFlags g_lastPressModifiers = 0;
static NSTimeInterval g_lastPressTime = -1;

static BOOL CraIsInPageView(NSView* v);

static void CraNoteLastPress(NSEvent* event) {
    BOOL click = event.type == NSEventTypeLeftMouseUp;
    BOOL enter = event.type == NSEventTypeKeyDown && (event.keyCode == 36 || event.keyCode == 76);  // Return, Enter
    if (!click && !enter) return;
    NSWindow* window = event.window;
    NSView* view = nil;
    if (click) {
        NSView* root = window.contentView.superview ?: window.contentView;
        view = [root hitTest:event.locationInWindow];
    } else if ([window.firstResponder isKindOfClass:[NSView class]]) {
        view = (NSView*)window.firstResponder;
    }
    g_lastPressWindow = window;
    g_lastPressView = view;
    g_lastPressModifiers = event.modifierFlags;
    g_lastPressTime = event.timestamp;
}

// The page's last click (or Return), for a callback Chromium makes a moment after it: the keys it was
// made with (AppKit's flags) and its age in seconds, or -1 when the last one wasn't in this page.
// Chromium's page view, in this page's window: in its card (EmbeddedPages moves it out of Chrome's
// window) or in that window. Split panes share a window; the first pane to ask takes the click.
static NSTimeInterval CraLastPressInPage(CraBrowser* o, NSEventModifierFlags* modifiers) {
    NSWindow* window = g_lastPressWindow;
    NSView* view = g_lastPressView;
    BOOL inWindow = window && (window == o.containerView.window || window == o.hostWindow);
    BOOL inPage = view && ([view isDescendantOf:o.containerView] || (inWindow && CraIsInPageView(view)));
    *modifiers = inPage ? g_lastPressModifiers : 0;
    return inPage && g_lastPressTime >= 0 ? NSProcessInfo.processInfo.systemUptime - g_lastPressTime : -1;
}

// Downloads whose save panel was cancelled (#190): cancelled on their next update, never shown.
static std::set<uint32_t> g_cancelledDownloads;
// Each download in progress, to pause, resume or cancel from its row (#272). Chromium's callback
// holds the download's id, not the item, so it stays usable between updates.
static std::map<uint32_t, CefRefPtr<CefDownloadItemCallback>> g_downloadCallbacks;
static void (^g_downloadDestinationHandler)(NSString*, NSString*, void (^)(NSString*)) = nil;
static void (^g_processEventHandler)(NSString*, NSString*, NSString*) = nil;

static NSString* NSStringFromCef(const CefString& s) {
    std::string utf8 = s.ToString();
    NSString* r = [[NSString alloc] initWithBytes:utf8.data() length:utf8.size() encoding:NSUTF8StringEncoding];
    return r ?: @"";
}

static CefString CefStringFromNS(NSString* s) {
    return CefString(std::string(s.UTF8String ?: ""));
}

// The two "open link" items on a page's context menu, from CraCore's LinkMenu (GitHub #183).
static NSString* g_linkMenuTitle = @"Open Link in New Tab";
static BOOL g_linkMenuBackground = YES;
static NSString* _Nullable (^g_imageSearchTitle)(NSString*) = nil;

/// Chromium's string `ids` in the language Chromium runs in, or `fallback` (GitHub #276).
static std::string ChromiumLabel(int ids, const char* fallback) {
    CefRefPtr<CefResourceBundle> bundle = CefResourceBundle::GetGlobal();
    std::string label = bundle ? bundle->GetLocalizedString(ids).ToString() : std::string();
    return label.empty() ? fallback : label;
}

/// Page.addScriptToEvaluateOnNewDocument params every page browser gets once it exists
/// (the page's world, then Cra's isolated world).
static NSArray<NSString*>* g_documentStartParams = nil;

/// Removes separators a removed item left at either end or next to another one. Hidden items
/// don't count: Chrome's model keeps some it doesn't show.
static void CraTidySeparators(CefRefPtr<CefMenuModel> model) {
    bool separatorAfter = true;  // walking back from the end, which counts as one
    for (size_t i = model->GetCount(); i-- > 0;) {
        if (model->GetTypeAt(i) != MENUITEMTYPE_SEPARATOR) {
            if (model->IsVisibleAt(i)) separatorAfter = false;
        } else if (separatorAfter) {
            model->RemoveAt(i);
        } else {
            separatorAfter = true;
        }
    }
    for (size_t i = 0; i < model->GetCount();) {
        if (model->GetTypeAt(i) == MENUITEMTYPE_SEPARATOR) model->RemoveAt(i);
        else if (model->IsVisibleAt(i)) break;
        else i++;
    }
}

enum CraMenuCommand {
    kMenuOpenLinkNewTab = MENU_ID_USER_FIRST + 1,
    kMenuOpenLinkLittleWindow,
    kMenuOpenLinkSplitView,
    kMenuCaptureImage,
    kMenuCopyLink,
    kMenuInspectElement,
    kMenuOpenImageInNewTab,
    kMenuCopyImageURL,
    kMenuPictureInPicture,
};

// MARK: - Downloads

@implementation CraDownloadInfo
@end

@implementation CraSSLStatus
@end

// MARK: - CraBrowser private interface

class CraClient;

// Live CraClient instances. The bridge is built without RTTI, so a popup's client
// (which can also be a DevToolsClient) is checked against this set before casting.
#include <set>
static std::set<const void*>& CraClientRegistry() { static std::set<const void*> s; return s; }
static CraClient* AsCraClient(CefClient* c) {
    return c && CraClientRegistry().count(static_cast<const void*>(c)) ? reinterpret_cast<CraClient*>(c) : nullptr;
}

@interface CraBrowser ()
@property (nonatomic, copy, nullable) NSUUID* findGeneration;
@property (nonatomic) BOOL findQuote;
@property (nonatomic, strong) NSView* containerView;
@property (nonatomic, copy) NSString* currentURL;
@property (nonatomic, copy) NSString* currentTitle;
@property (nonatomic) BOOL isLoading;
@property (nonatomic) BOOL hasCommittedLoad;
@property (nonatomic, copy) NSString* navigatingURL;
@property (nonatomic) NSInteger navigationStarts;
@property (nonatomic) BOOL canGoBack;
@property (nonatomic) BOOL canGoForward;
@property (nonatomic) BOOL isCreated;
@property (nonatomic) BOOL isClosed;
@property (nonatomic) BOOL closeRequested;
@property (nonatomic) BOOL closedByPage;
@property (nonatomic) BOOL isInPictureInPicture;
@property (nonatomic) BOOL isPictureInPicturePlaying;
@property (nonatomic) BOOL isCapturingMedia;
/// Media access CEF's own permission flow granted (OnMediaAccessChange), and the camera or
/// microphone Chrome's tab recording indicator counts ("Cra.capture"); isCapturingMedia is either.
@property (nonatomic) BOOL cefMediaAccess;
@property (nonatomic) BOOL chromeCapture;
- (void)updateCapture;
@property (nonatomic) BOOL isAudible;
@property (nonatomic) BOOL hasUncontrollableSound;
- (void)audibleChanged:(BOOL)audible;
- (void)requestPictureInPictureInFrame:(CefRefPtr<CefFrame>)frame automatic:(BOOL)automatic x:(int)x y:(int)y;
/// The key press that lends the page user activation, for a frame that has a video to show.
- (void)nudgeUserActivation;
- (void)adoptBrowser:(CefRefPtr<CefBrowser>)browser;
/// A muted page's next page: Chromium's sound content setting decides the mute again on every
/// main-frame navigation and unmutes what CEF muted, so a muted tab mutes it back (#387).
- (void)keepAudioMuted;
- (void)devToolsBrowserCreated:(CefRefPtr<CefBrowser>)browser;
- (void)devToolsBrowserClosed;
- (void)runDevToolsAction;
- (void)browserClosed;
- (void)downloadUpdated:(CraDownloadInfo*)download;
- (BOOL)agentDownloadBefore:(CefRefPtr<CefDownloadItem>)item callback:(CefRefPtr<CefBeforeDownloadCallback>)callback;
- (void)agentDownloadUpdated:(CefRefPtr<CefDownloadItem>)item callback:(CefRefPtr<CefDownloadItemCallback>)callback;
- (CefRefPtr<CefBrowser>)cefBrowser;
- (CefRefPtr<CefClient>)cefClient;
- (void)createNow;
- (CefRefPtr<CefRequestContext>)requestContext;
- (void)hostWindowCreated:(NSWindow*)window;
- (void)hostPopupBrowserView:(CefRefPtr<CefBrowserView>)view;
@property (nonatomic, strong, nullable) NSWindow* hostWindow;
/// The page's background as last reported by kBackgroundProbe (ARGB, 0 until then).
@property (nonatomic) cef_color_t pageBackgroundColor;
/// What the view shows under the page: its reported background, else the canvas.
@property (nonatomic, readonly) cef_color_t pageFill;
@end

// MARK: - CEF app

// Browsers Chromium creates through its own UI rather than through Cra: an
// extension's chrome.tabs.create / chrome.windows.create, or the welcome page an
// extension opens once it is installed. CEF gives them GetDefaultClient(); without
// one they appear in a stock Chrome window with a tab strip. Cra takes the URL as
// one of its own tabs and closes Chrome's browser, whose window stays unseen (HideStrayWindow).
//
// Popup-type windows (windows.create({type: "popup"}): 1Password's detached window,
// sign-in and approval windows) stay what the extension asked for, like Arc's
// BrowserType.popup: the extension keeps its window id, can resize or close it and
// checks windows.getCurrent().type. Chrome gives tabbed windows a full-size content
// view under a transparent title bar (BrowserNativeWidgetMac::PopulateCreateWindowParams)
// and popups a plain titled window, which is how they are told apart here.
static NSHashTable<NSWindow*>* g_extensionWindows = nil;

// NativeWidgetMacNSWindow's switch for acting as a non-activating panel (Widget::SetActivationIndependence).
@protocol CraActivationIndependentWindow
- (void)setActivationIndependence:(BOOL)independence;
@end

// Chromium makes a Picture in Picture window (a video's, or Document PiP's) an ordinary window that
// joins every desktop Space, so it went missing over another app's full-screen Space (GitHub #206).
// Only a non-activating panel joins that Space (#186); Arc's PiP is one (an NSPanel, AXSystemDialog).
// This is Chromium's own recipe for such windows (Glic's floating panel, the screen-share picker):
// activation independence, which makes NativeWidgetMacNSWindow answer _isNonactivatingPanel, and
// SetCanAppearInExistingFullscreenSpaces' collection behaviour.
static void FloatOverFullScreenSpaces(NSWindow* window) {
    if (!window) return;
    if ([window respondsToSelector:@selector(setActivationIndependence:)]) {
        [(id<CraActivationIndependentWindow>)window setActivationIndependence:YES];
        // It also turns canHide off; Chrome's PiP has always hidden with the app (⌘H), so it still does.
        window.canHide = YES;
    }
    // Chromium also makes every top-level window `.managed` (Document PiP is one), and a managed
    // window stays off another app's full-screen Space whatever else it says.
    NSWindowCollectionBehavior behavior = window.collectionBehavior;
    behavior &= ~(NSWindowCollectionBehaviorPrimary | NSWindowCollectionBehaviorFullScreenPrimary
                  | NSWindowCollectionBehaviorManaged);
    behavior |= NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    window.collectionBehavior = behavior;
    // Shown while a full-screen Space is in front (Document PiP, or a video's from a tab left for it),
    // the window only moves onto that Space once it is ordered again.
    if (window.isVisible) [window orderFrontRegardless];
}

// Document Picture in Picture's window comes from Chrome after the browser exists; it is
// usually there by the next turn of the run loop.
static void FloatDocumentPictureInPicture(CefRefPtr<CefBrowser> browser, int attempt) {
    NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
    if (NSWindow* window = view.window) {
        FloatOverFullScreenSpaces(window);
        return;
    }
    if (attempt >= 40) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        FloatDocumentPictureInPicture(browser, attempt + 1);
    });
}

// Chrome shows a new tabbed window at the end of Navigate(), after this first navigation
// has started, so ordering it out here is not enough: shown, it pulled a full-screen Cra
// onto the desktop and back (GitHub #38). It is made unseeable instead: transparent, no
// clicks, and a full-screen auxiliary that opens in the current space without switching.
static void HideStrayWindow(NSWindow* window) {
    if (!window) return;
    window.alphaValue = 0;
    window.ignoresMouseEvents = YES;
    window.animationBehavior = NSWindowAnimationBehaviorNone;
    NSWindowCollectionBehavior behavior = window.collectionBehavior;
    behavior &= ~(NSWindowCollectionBehaviorFullScreenPrimary | NSWindowCollectionBehaviorFullScreenAllowsTiling
                  | NSWindowCollectionBehaviorManaged);
    behavior |= NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace
                | NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle;
    window.collectionBehavior = behavior;
    [window orderOut:nil];
}

// Whether one of Cra's windows fills the screen on the Space the user is looking at.
static BOOL FullScreenWindowOnActiveSpace(NSWindow* except) {
    for (NSWindow* window in NSApp.windows) {
        if (window != except && window.visible && (window.styleMask & NSWindowStyleMaskFullScreen) && window.onActiveSpace) return YES;
    }
    return NO;
}

// An extension's own window (Bitwarden's vault unlock prompt) that opens over a full-screen Cra
// joins that Space as a full-screen auxiliary. As an ordinary window it opened on a desktop and
// macOS switched there. Arc's windows take the same three steps (set .fullScreenAuxiliary, clear
// .fullScreenPrimary, add .moveToActiveSpace: docs/arc-reverse-engineering.md), and so does
// Chromium's SetCanAppearInExistingFullscreenSpaces. Only over a full-screen Cra, because an
// auxiliary window can't go full screen itself: Chromium leaves .fullScreenPrimary off it
// (gfx::SetNSWindowCanFullscreen), -toggleFullScreen: then does nothing, and Chromium waits for
// that transition for good, so chrome.windows.update({state: 'fullscreen'}) reports a full screen
// that never came and the window's close is never finished. Over a windowed Cra the window stays
// as Chrome made it and can still fill the screen.
static void JoinFullScreenSpace(NSWindow* window) {
    NSWindowCollectionBehavior behavior = window.collectionBehavior;
    behavior &= ~(NSWindowCollectionBehaviorPrimary | NSWindowCollectionBehaviorFullScreenPrimary
                  | NSWindowCollectionBehaviorFullScreenAllowsTiling | NSWindowCollectionBehaviorCanJoinAllSpaces);
    behavior |= NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace;
    window.collectionBehavior = behavior;
}

// The Chromium profile folder a browser's pages use: "Default", "Profile <id>", nil off the record.
static NSString* ProfileFolderName(CefRefPtr<CefBrowser> browser) {
    CefRefPtr<CefRequestContext> context = browser->GetHost()->GetRequestContext();
    NSString* cache = context ? NSStringFromCef(context->GetCachePath()) : @"";
    // The global context's path is the root folder: that is Default.
    return !cache.length ? nil : [cache.lastPathComponent hasPrefix:@"Profile "] ? cache.lastPathComponent : @"Default";
}

class StrayBrowserClient : public CefClient, public CefLifeSpanHandler, public CefRequestHandler {
public:
    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override { windows_.erase(browser->GetIdentifier()); }

    void CloseWindows() {
        for (auto& entry : windows_) entry.second->GetHost()->CloseBrowser(true);
    }

    bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                        bool user_gesture, bool is_redirect) override {
        if (!g_strayPageHandler || !frame->IsMain() || windows_.count(browser->GetIdentifier())) return false;
        // Chrome's window exists by the first navigation (not yet in OnAfterCreated).
        NSWindow* window = ((__bridge NSView*)browser->GetHost()->GetWindowHandle()).window;
        if (window && !(window.styleMask & NSWindowStyleMaskFullSizeContentView)) {
            if (FullScreenWindowOnActiveSpace(window)) JoinFullScreenSpace(window);
            windows_[browser->GetIdentifier()] = browser;
            if (!g_extensionWindows) g_extensionWindows = [NSHashTable weakObjectsHashTable];
            [g_extensionWindows addObject:window];
            return false;
        }
        HideStrayWindow(window);
        NSString* url = NSStringFromCef(request->GetURL());
        if (url.length == 0 || [url isEqualToString:@"about:blank"]) return false;
        // Chrome's own empty tab (the window it opens to show "extension added" after a
        // Web Store install): nobody asked for it, so it is closed, not turned into a tab.
        if ([url hasPrefix:@"chrome://newtab"] || [url hasPrefix:@"chrome://new-tab-page"]) {
            browser->GetHost()->CloseBrowser(true);
            return true;
        }
        // The profile whose extension asked: its pages belong in a space on that profile (#107).
        NSString* profile = ProfileFolderName(browser);
        void (^handler)(NSString*, NSString*) = g_strayPageHandler;
        dispatch_async(dispatch_get_main_queue(), ^{ handler(url, profile); });
        browser->GetHost()->CloseBrowser(true);
        return true;
    }

private:
    std::map<int, CefRefPtr<CefBrowser>> windows_;
    IMPLEMENT_REFCOUNTING(StrayBrowserClient);
};
static CefRefPtr<StrayBrowserClient> g_strayClient;

// MARK: - Browser-level DevTools pipe

// With --remote-debugging-pipe Chromium reads protocol messages from fd 3 and
// writes replies to fd 4, NUL-terminated. CEF runs the browser in this process,
// so Cra holds the other ends: a trusted client with no port open to anyone else.
static int g_cdpWriteFD = -1;
static dispatch_source_t g_cdpReadSource;
static NSMutableData* g_cdpBuffer;
static NSMutableDictionary<NSNumber*, void (^)(NSString*, NSString*)>* g_cdpPending;
static int g_cdpNextID;
static void (^g_cdpEventHandler)(NSString*, NSString*, NSString*);

static NSString* CraJSONString(id object) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:object ?: @{} options:0 error:nil]
                                 encoding:NSUTF8StringEncoding];
}

static void CraCDPPipeDeliver(NSData* chunk) {
    NSDictionary* msg = [NSJSONSerialization JSONObjectWithData:chunk options:0 error:nil];
    NSNumber* key = [msg[@"id"] isKindOfClass:NSNumber.class] ? msg[@"id"] : nil;
    if (!key) {
        if (g_cdpEventHandler && [msg[@"method"] isKindOfClass:NSString.class])
            g_cdpEventHandler(msg[@"method"], CraJSONString(msg[@"params"]), msg[@"sessionId"]);
        return;
    }
    void (^done)(NSString*, NSString*) = g_cdpPending[key];
    [g_cdpPending removeObjectForKey:key];
    if (!done) return;
    NSString* json = CraJSONString(msg[@"error"] ?: msg[@"result"]);
    msg[@"error"] ? done(nil, json) : done(json, nil);
}

/// Creates the pipe pair on fds 3/4. NO (and no pipe) when either fd is already in use.
static bool CraCDPPipeSetUp() {
    if (g_cdpWriteFD >= 0) return true;
    if (fcntl(3, F_GETFD) != -1 || fcntl(4, F_GETFD) != -1) return false;
    int toChrome[2], fromChrome[2];
    if (pipe(toChrome) != 0) return false;
    if (pipe(fromChrome) != 0) { close(toChrome[0]); close(toChrome[1]); return false; }
    // Park every end above 10 first: pipe() itself may have handed out 3 or 4.
    int ourWrite = fcntl(toChrome[1], F_DUPFD_CLOEXEC, 10), ourRead = fcntl(fromChrome[0], F_DUPFD_CLOEXEC, 10);
    int chromeRead = fcntl(toChrome[0], F_DUPFD, 10), chromeWrite = fcntl(fromChrome[1], F_DUPFD, 10);
    for (int fd : {toChrome[0], toChrome[1], fromChrome[0], fromChrome[1]}) close(fd);
    dup2(chromeRead, 3);
    dup2(chromeWrite, 4);
    close(chromeRead);
    close(chromeWrite);
    g_cdpWriteFD = ourWrite;
    g_cdpBuffer = [NSMutableData data];
    g_cdpPending = [NSMutableDictionary dictionary];
    g_cdpReadSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, ourRead, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(g_cdpReadSource, ^{
        char buf[65536];
        ssize_t n = read(ourRead, buf, sizeof buf);
        if (n <= 0) { dispatch_source_cancel(g_cdpReadSource); return; }
        [g_cdpBuffer appendBytes:buf length:(NSUInteger)n];
        for (;;) {
            NSRange nul = [g_cdpBuffer rangeOfData:[NSData dataWithBytes:"" length:1] options:0
                                             range:NSMakeRange(0, g_cdpBuffer.length)];
            if (nul.location == NSNotFound) break;
            CraCDPPipeDeliver([g_cdpBuffer subdataWithRange:NSMakeRange(0, nul.location)]);
            [g_cdpBuffer replaceBytesInRange:NSMakeRange(0, nul.location + 1) withBytes:NULL length:0];
        }
    });
    dispatch_resume(g_cdpReadSource);
    return true;
}

// Chrome keeps running while a --remote-debugging-pipe client is attached, so
// CefQuitMessageLoop alone never returns from the run loop (Cmd-Q hung). Hanging
// up the pipe lets Chrome shut down; it exits cleanly ("exit_type": "Normal").
static void CraQuitMessageLoop() {
    if (g_cdpWriteFD >= 0) {
        close(g_cdpWriteFD);
        g_cdpWriteFD = -1;
    }
    CefQuitMessageLoop();
}

// AuthServerAllowlist as an MDM sets it for Chrome or Edge (e.g. "*.example.com").
// CRA_AUTH_SERVER_ALLOWLIST overrides it for machines without such a profile.
static NSString* ManagedAuthServerAllowlist() {
    NSString* env = NSProcessInfo.processInfo.environment[@"CRA_AUTH_SERVER_ALLOWLIST"];
    if (env.length) return env;
    for (NSString* domain in @[@"com.google.Chrome", @"com.microsoft.Edge"]) {
        for (NSString* key in @[@"AuthServerAllowlist", @"AuthServerWhitelist"]) {
            id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                                   (__bridge CFStringRef)domain));
            if ([value isKindOfClass:NSString.class] && [value length]) return value;
        }
    }
    return nil;
}

/// Before any page loads: with mDNS off, the default policy would hand pages
/// the real local IP. Pages get the public address STUN reports and nothing else.
static void ApplyWebRTCPolicy(CefRefPtr<CefRequestContext> context) {
    CefRefPtr<CefValue> policy = CefValue::Create();
    policy->SetString("default_public_interface_only");
    CefString error;
    if (!context->SetPreference("webrtc.ip_handling_policy", policy, error)) {
        NSLog(@"CraCEF: webrtc.ip_handling_policy: %s", error.ToString().c_str());
    }
}

/// Cra shows downloads itself, the way Arc does (ADK hands Arc the download and Arc's own UI
/// shows it; Chrome's toolbar UI never appears). Chrome's download bubble ("Recent download
/// history") still pops up when a download finishes: with no toolbar to anchor to it is an
/// invisible window over the page that swallows the next click. This is Chrome's "Show
/// downloads when they're done" setting.
static void HideDownloadBubble(CefRefPtr<CefRequestContext> context) {
    CefRefPtr<CefValue> off = CefValue::Create();
    off->SetBool(false);
    CefString error;
    if (!context->SetPreference("download_bubble.partial_view_enabled", off, error)) {
        NSLog(@"CraCEF: download_bubble.partial_view_enabled: %s", error.ToString().c_str());
    }
}

static bool g_httpsOnly = false;
/// Arc's View ▸ Appearance for websites: 0 follows the Mac, 1 light, 2 dark.
static NSInteger g_websiteAppearance = 0;
static bool g_incognitoReady = false;

/// Chrome's "Always use secure connections" (Settings ▸ Privacy in Cra), in Balanced Mode as on the
/// engine (profile_prefs.mm, GitHub #625): addresses on the user's own network load without the warning.
static void ApplyHttpsOnly(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    const std::pair<const char*, bool> prefs[] = {{"https_only_mode_enabled", false}, {"https_first_balanced_mode_enabled", g_httpsOnly}};
    for (const auto& [name, on] : prefs) {
        CefRefPtr<CefValue> value = CefValue::Create();
        value->SetBool(on);
        CefString error;
        if (!context->SetPreference(name, value, error)) {
            NSLog(@"CraCEF: %s: %s", name, error.ToString().c_str());
        }
    }
}

/// Chrome's colour mode for the profile, which is what its pages' prefers-color-scheme follows.
static void ApplyWebsiteAppearance(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    cef_color_variant_t mode = g_websiteAppearance == 1 ? CEF_COLOR_VARIANT_LIGHT
        : g_websiteAppearance == 2 ? CEF_COLOR_VARIANT_DARK : CEF_COLOR_VARIANT_SYSTEM;
    if (context->GetChromeColorSchemeMode() != mode) context->SetChromeColorScheme(mode, 0);
}

static bool g_fingerprintingProtection = false;
/// Cra's own pref, registered on every profile below and read by Cra's Chromium
/// (fingerprinting-protection.patch): pages get a seed for the profile and launch, and Blink
/// noises canvas, WebGL and offline audio readback with it. Chrome pushes a change to open pages.
static const char kFingerprintingProtection[] = "cra.fingerprinting_protection";

static void ApplyFingerprintingProtection(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    CefRefPtr<CefValue> value = CefValue::Create();
    value->SetBool(g_fingerprintingProtection);
    CefString error;
    if (!context->SetPreference(kFingerprintingProtection, value, error)) {
        NSLog(@"CraCEF: %s: %s", kFingerprintingProtection, error.ToString().c_str());
    }
}

static void ApplyProfilePreferences(CefRefPtr<CefRequestContext> context) {
    ApplyWebsiteAppearance(context);
    ApplyWebRTCPolicy(context);
    HideDownloadBubble(context);
    ApplyHttpsOnly(context);
    ApplyFingerprintingProtection(context);
}

static const char kNotificationBlocksCleared[] = "cra.notification_blocks_cleared";

/// Up to 0.1.27 Cra answered every notification request with a quiet deny, and Chromium kept
/// each one as the site's notification block (Messenger, Facebook, YouTube...), so those sites
/// could never ask again. Once per profile, those blocks go back to Ask. Blocks made after this
/// come from the prompt and stay.
static void ClearSilentNotificationBlocks(CefRefPtr<CefRequestContext> context) {
    CefRefPtr<CefValue> done = context->GetPreference(kNotificationBlocksCleared);
    if (!done || done->GetType() != VTYPE_BOOL || done->GetBool()) return;
    CefRefPtr<CefValue> exceptions = context->GetPreference("profile.content_settings.exceptions.notifications");
    if (exceptions && exceptions->GetType() == VTYPE_DICTIONARY) {
        CefRefPtr<CefDictionaryValue> sites = exceptions->GetDictionary();
        CefDictionaryValue::KeyList patterns;
        sites->GetKeys(patterns);
        for (const CefString& pattern : patterns) {
            CefRefPtr<CefDictionaryValue> entry = sites->GetDictionary(pattern);
            if (!entry || entry->GetInt("setting") != CEF_CONTENT_SETTING_VALUE_BLOCK) continue;
            // "https://www.messenger.com:443,*": the requesting origin, any top-level site.
            std::string origin = pattern.ToString().substr(0, pattern.ToString().find(','));
            context->SetContentSetting(origin, origin, CEF_CONTENT_SETTING_TYPE_NOTIFICATIONS,
                                       CEF_CONTENT_SETTING_VALUE_DEFAULT);
            NSLog(@"CraCEF: notification block cleared for %s", origin.c_str());
        }
    }
    CefRefPtr<CefValue> yes = CefValue::Create();
    yes->SetBool(true);
    CefString error;
    if (!context->SetPreference(kNotificationBlocksCleared, yes, error)) {
        NSLog(@"CraCEF: %s: %s", kNotificationBlocksCleared, error.ToString().c_str());
    }
}

// Cra's extension list (ExtensionStore) reads extensions.settings. On disk it lags ~10 s
// behind an install (Chromium's pref writer batches), so a "Load unpacked" extension was
// missing from the Site Control Center (GitHub #43); the live pref and its changes are not.
static void (^g_extensionSettingsHandler)(void) = nil;
static bool g_extensionSettingsChangePending = false;

class ExtensionSettingsObserver : public CefPreferenceObserver {
public:
    void OnPreferenceChanged(const CefString& name) override {
        // An install changes the pref several times in a row: one reload for all of them.
        if (!g_extensionSettingsHandler || g_extensionSettingsChangePending || g_quitting) return;
        g_extensionSettingsChangePending = true;
        dispatch_async(dispatch_get_main_queue(), ^{
            g_extensionSettingsChangePending = false;
            if (g_extensionSettingsHandler) g_extensionSettingsHandler();
        });
    }
private:
    IMPLEMENT_REFCOUNTING(ExtensionSettingsObserver);
};
static std::vector<CefRefPtr<CefRegistration>> g_extensionSettingsObservers;

static void ObserveExtensionSettings(CefRefPtr<CefRequestContext> context) {
    static CefRefPtr<ExtensionSettingsObserver> observer = new ExtensionSettingsObserver();
    if (CefRefPtr<CefRegistration> r = context->AddPreferenceObserver("extensions.settings", observer)) {
        g_extensionSettingsObservers.push_back(r);
    }
}

// Secure DNS lives in Local State, the global preference manager, not in a profile (#110).
// Picking a provider changes mode and templates one after the other: one call for both.
static void (^g_secureDNSHandler)(void) = nil;
static bool g_secureDNSChangePending = false;
static std::vector<CefRefPtr<CefRegistration>> g_secureDNSObservers;

static void NotifySecureDNS() {
    if (!g_secureDNSHandler || g_secureDNSChangePending || g_quitting) return;
    g_secureDNSChangePending = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_secureDNSChangePending = false;
        if (g_secureDNSHandler && !g_quitting) g_secureDNSHandler();
    });
}

class SecureDNSObserver : public CefPreferenceObserver {
public:
    void OnPreferenceChanged(const CefString& name) override { NotifySecureDNS(); }
private:
    IMPLEMENT_REFCOUNTING(SecureDNSObserver);
};

static void ObserveSecureDNS() {
    CefRefPtr<CefPreferenceManager> local = CefPreferenceManager::GetGlobalPreferenceManager();
    if (!local) return;
    CefRefPtr<SecureDNSObserver> observer = new SecureDNSObserver();
    for (const char* name : {"dns_over_https.mode", "dns_over_https.templates"}) {
        if (CefRefPtr<CefRegistration> r = local->AddPreferenceObserver(name, observer)) g_secureDNSObservers.push_back(r);
    }
}

static NSString* SecureDNSPreference(const char* name) {
    if (!g_contextInitialized || g_quitting) return nil;
    CefRefPtr<CefPreferenceManager> local = CefPreferenceManager::GetGlobalPreferenceManager();
    CefRefPtr<CefValue> value = local ? local->GetPreference(name) : nullptr;
    if (!value || value->GetType() != VTYPE_STRING) return nil;
    return NSStringFromCef(value->GetString());
}

static void (^g_profileLoadedHandler)(NSString*) = nil;

/// Profiles other than the global Default one get the same preferences once they load,
/// then create the browsers that waited for them.
class ProfileContextHandler : public CefRequestContextHandler {
public:
    explicit ProfileContextHandler(NSString* path = nil) : path_([path copy]) {}
    void OnRequestContextInitialized(CefRefPtr<CefRequestContext> context) override {
        ApplyProfilePreferences(context);
        if (!path_) { g_incognitoReady = true; return; }
        ClearSilentNotificationBlocks(context);
        ObserveExtensionSettings(context);
        if (!g_readyProfiles) g_readyProfiles = [NSMutableSet set];
        [g_readyProfiles addObject:path_];
        if (auto loaded = g_profileLoadedHandler) {
            NSString* path = path_;
            dispatch_async(dispatch_get_main_queue(), ^{ if (!g_quitting) loaded(path); });
        }
        NSArray<CraBrowser*>* waiting = [g_waitingForProfile[path_] copy];
        [g_waitingForProfile removeObjectForKey:path_];
        for (CraBrowser* b in waiting) [b createNow];
    }
private:
    NSString* path_;
    IMPLEMENT_REFCOUNTING(ProfileContextHandler);
};

/// Incognito windows share one off-the-record profile (an empty cache path keeps
/// cookies, storage and cache in memory) until the last of them closes.
static CefRefPtr<CefRequestContext> IncognitoContext() {
    if (!g_incognitoContext) g_incognitoContext = CefRequestContext::CreateContext(CefRequestContextSettings(), new ProfileContextHandler());
    return g_incognitoContext;
}

/// A space's own profile: cookies, logins, storage and cache in a folder next to
/// Default (it must sit under root_cache_path). nil is the global Default profile
/// (--profile-directory=Default keeps it there).
static CefRefPtr<CefRequestContext> ProfileContext(NSString* path) {
    if (!path.length) return nullptr;
    std::string key = path.UTF8String;
    auto it = g_profileContexts.find(key);
    if (it != g_profileContexts.end()) return it->second;
    CefRequestContextSettings settings;
    CefString(&settings.cache_path) = CefStringFromNS(path);
    settings.persist_session_cookies = true;
    CefRefPtr<CefRequestContext> context = CefRequestContext::CreateContext(settings, new ProfileContextHandler(path));
    g_profileContexts[key] = context;
    return context;
}

/// Loads the profile if needed. NO means `browser` waits and is created once it has loaded.
static BOOL ProfileReady(NSString* path, CraBrowser* browser) {
    if (!path.length) return YES;
    ProfileContext(path);
    if ([g_readyProfiles containsObject:path]) return YES;
    if (!g_waitingForProfile) g_waitingForProfile = [NSMutableDictionary dictionary];
    if (!g_waitingForProfile[path]) g_waitingForProfile[path] = [NSMutableArray array];
    if (![g_waitingForProfile[path] containsObject:browser]) [g_waitingForProfile[path] addObject:browser];
    return NO;
}

class CraApp : public CefApp, public CefBrowserProcessHandler {
public:
    CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }

    void OnRegisterCustomPreferences(cef_preferences_type_t type, CefRawPtr<CefPreferenceRegistrar> registrar) override {
        if (type != CEF_PREFERENCES_TYPE_REQUEST_CONTEXT) return;
        CefRefPtr<CefValue> no = CefValue::Create();
        no->SetBool(false);
        registrar->AddPreference(kNotificationBlocksCleared, no);
        registrar->AddPreference(kFingerprintingProtection, no);
    }

    CefRefPtr<CefClient> GetDefaultClient() override {
        if (!g_strayClient) g_strayClient = new StrayBrowserClient();
        return g_strayClient;
    }

    void OnBeforeCommandLineProcessing(const CefString& process_type,
                                       CefRefPtr<CefCommandLine> command_line) override {
        if (!process_type.empty()) return;
        // Cookies and passwords are encrypted with the secret in the "Cra Safe Storage"
        // Keychain item (SafeStorage.swift). Only unsigned dev builds on a profile that
        // never used it keep the mock keychain, whose secret is a public constant: the
        // Keychain would ask for the login password after every rebuild.
        if (g_useMockKeychain) command_line->AppendSwitch("use-mock-keychain");
        // Chrome-style windows are ours; Chrome must not restore or reopen them.
        command_line->AppendSwitch("no-startup-window");
        command_line->AppendSwitch("disable-session-crashed-bubble");
        command_line->AppendSwitch("hide-crash-restore-bubble");
        command_line->AppendSwitch("no-first-run");
        // The global request context, which Default spaces, fetches and extension settings use
        // (ProfileContext(nil)), is the profile Chrome starts with. Without a profile directory
        // that is Local State's profile.last_used, which a focused page in another space's
        // profile sets, so after a relaunch Default pages loaded in that profile (#81).
        command_line->AppendSwitchWithValue("profile-directory", "Default");
        // Unpacked Chrome extensions (Chrome-style browsers only): one folder per extension.
        if (process_type.empty()) {
            // The app lists them from the same data root as AppPaths/ExtensionStore. The
            // command line installs them in every profile; Cra's CEF build skips a profile
            // --cra-load-extension-profiles leaves out (extension-profiles.patch, #131).
            if (g_extensionPaths.count) {
                command_line->AppendSwitchWithValue("load-extension", CefStringFromNS([g_extensionPaths componentsJoinedByString:@","]));
                if (g_extensionProfiles) command_line->AppendSwitchWithValue("cra-load-extension-profiles", CefStringFromNS(g_extensionProfiles));
            }
        }
        command_line->AppendSwitchWithValue("autoplay-policy", "document-user-activation-required");
        // WebRTC hides this Mac's local IP behind a random .local name announced over
        // mDNS, and macOS asks for Local Network access the first time any page (an
        // ad script will do) opens a peer connection. Cra offers no local address at
        // all instead (webrtc.ip_handling_policy, set in OnContextInitialized), so
        // there is nothing to announce and the mDNS responder can stay off.
        // The WebUI omnibox popups go too. Every page carries Chrome's toolbar, hidden
        // (CraChromeViewDelegate), and since Chromium 156 its omnibox pre-warms a WebUI popup: a hidden widget with its own compositor plus a
        // chrome://omnibox-popup document, about 45 MB a tab (GPU surfaces and one shared WebUI
        // renderer). Cra never shows Chrome's omnibox; the views popup it falls back to is built
        // only when the omnibox opens.
        // AutofillAiWalletPrivatePasses (Google Wallet passes in autofill, which needs a Google
        // account Cra doesn't sign in to) makes every new page's autofill client ask
        // LocalAuthentication, synchronously, whether Touch ID re-auth is available
        // (ChromeAutofillClient::SetReauthAvailability): an XPC round trip on the main thread
        // before the page's first navigation starts.
        std::string disabled = command_line->GetSwitchValue("disable-features");
        command_line->AppendSwitchWithValue("disable-features",
            (disabled.empty() ? "" : disabled + ",") + "WebRtcHideLocalIpsWithMdns,"
            + "WebUIOmniboxPopup,WebUIOmniboxAimPopup,AutofillAiWalletPrivatePasses,"
            // Hidden tabs keep their last frame (~15 MB of GPU memory each) for an instant switch
            // back. Chromium keeps 5 and doubles that when memory is plentiful; Cra keeps 5, the
            // tabs freezing leaves running (HiddenFrameRelease.savedFrames).
            + "ScalableFrameEviction,"
            // Google services Cra never offers, which still set themselves up in the browser process
            // (and some fetch from Google): optimization hints and the models they download, AI
            // history search, Gemini in Chrome, Lens. 11-12 MB less in the browser process at 20 tabs
            // (scripts/perf/bench.sh procs, two rounds), nothing else changed.
            + "OptimizationHints,PreloadingHeuristicsMLModel,HistoryEmbeddings,Glic,LensOverlay");
        // --load-extension loads after the restored tabs start loading. The first extension
        // with webRequest or declarativeNetRequest makes Chromium reset the profile's URL
        // loader factories (WebRequestAPI::UpdateMayHaveProxies), which strands a navigation
        // already in flight: the tab stayed blank and "loading" for good. Proxying from the
        // start leaves nothing to reset (it also covers such an extension installed later).
        std::string enabled = command_line->GetSwitchValue("enable-features");
        command_line->AppendSwitchWithValue("enable-features",
            (enabled.empty() ? "" : enabled + ",") + "ForceWebRequestProxyForTest,"
            // Tab sleeping discards a page in place (Cra.discard), as Arc's Chromium does: the tab
            // keeps its back/forward list and scroll position, and loads again when shown (#153).
            + "WebContentsDiscard,"
            // Background pages past the five used most recently are frozen (their timers and
            // scripts stop) and thawed for 5 s each minute, Chromium's own policy behind this
            // feature. Pages that play sound, capture, hold a Web Lock, use WebRTC or a device,
            // may notify, or hold a WebSocket or WebTransport connection (Cra's CEF patch
            // page-live-connections.patch) keep running. Cra's own 30-minute vote (Arc's
            // timeToFreezeTab) still applies on top. At 20 idle tabs this is most of the
            // renderers' wakeups.
            + "InfiniteTabsFreezing,"
            // Chrome keeps its video PiP's origin strip (favicon, host, a dark top scrim) on screen
            // until the person clicks or types in that window, unless the page is file:// or has
            // high media engagement (VideoOverlayWindowViews::UpdateControlsVisibility). Cra's
            // overlay takes every click, so on YouTube the strip never left (#246). Treated as
            // trusted, the window hides it from the start; Cra's own top bar shows the host on hover,
            // as Arc's does. The feature does nothing else (Chromium 156).
            + "VideoPipForceTrustedForMediaPlaybackForTesting,"
            // A hidden page's frame unlocks, so Chromium can evict it past its saved-frame cap or
            // after 5 minutes, as Chrome does for background tabs (Cra's are never detached from
            // their window, which is how Chrome gets there). Cra's page windows then let go of
            // it (MainWindowController.releaseHiddenFrames, #195).
            + "HideDelegatedFrameHostMac");
        // Kerberos/NTLM single sign-on (ADFS /adfs/ls/wia and the like). Chromium only sends
        // the OS ticket to allowlisted hosts, and IT sets that list as a Chrome or Edge policy,
        // which CEF never reads. Without it those logins fail with ERR_INVALID_AUTH_CREDENTIALS.
        if (NSString* allowlist = ManagedAuthServerAllowlist()) {
            command_line->AppendSwitchWithValue("auth-server-allowlist", CefStringFromNS(allowlist));
        }
        // Browser-level DevTools protocol over a private pipe (fd 3/4, no port): the trusted
        // client Chrome requires for Extensions.triggerAction (toolbar extension buttons).
        if (CraCDPPipeSetUp()) {
            command_line->AppendSwitch("remote-debugging-pipe");
            command_line->AppendSwitch("enable-unsafe-extension-debugging");
        }
    }

    // Chromium copies --remote-debugging-pipe to renderers, where it turns on
    // navigator.webdriver ("automation controlled"). Google sign-in then refuses
    // with "This browser or app may not be secure". The copy happens after this
    // hook, so removing the switch here does nothing; switch the feature off.
    void OnBeforeChildProcessLaunch(CefRefPtr<CefCommandLine> command_line) override {
        if (command_line->GetSwitchValue("type") == "renderer") {
            command_line->AppendSwitchWithValue("disable-blink-features", "AutomationControlled");
        }
    }

    // Another Cra process started (LaunchServices, `open -n`). Chromium's
    // process singleton hands its command line to us. Without this CEF opens
    // a stock Chrome-style window.
    bool OnAlreadyRunningAppRelaunch(CefRefPtr<CefCommandLine> command_line,
                                     const CefString& current_directory) override {
        CEF_REQUIRE_UI_THREAD();
        std::vector<CefString> args;
        command_line->GetArguments(args);
        NSMutableArray<NSString*>* urls = [NSMutableArray array];
        for (const auto& a : args) {
            NSString* str = NSStringFromCef(a);
            if ([str hasPrefix:@"http://"] || [str hasPrefix:@"https://"] || [str hasPrefix:@"cra://"] || [str hasPrefix:@"file://"]) {
                [urls addObject:str];
            }
        }
        if (g_relaunchHandler) g_relaunchHandler(urls);
        return true;
    }

    void OnContextInitialized() override {
        CEF_REQUIRE_UI_THREAD();
        ApplyProfilePreferences(CefRequestContext::GetGlobalContext());
        ClearSilentNotificationBlocks(CefRequestContext::GetGlobalContext());
        ObserveExtensionSettings(CefRequestContext::GetGlobalContext());
        ObserveSecureDNS();
        g_contextInitialized = true;
        NotifySecureDNS();
        NSArray<CraBrowser*>* pending = [g_pendingCreation copy];
        [g_pendingCreation removeAllObjects];
        for (CraBrowser* b in pending) {
            [b createNow];
        }
    }

private:
    IMPLEMENT_REFCOUNTING(CraApp);
};

// MARK: - Favicon download

/// The icon URL a browser last got a favicon from, shared with its downloads.
class FaviconState : public virtual CefBaseRefCounted {
public:
    std::string downloaded;
    IMPLEMENT_REFCOUNTING(FaviconState);
};

class FaviconCallback : public CefDownloadImageCallback {
public:
    FaviconCallback(CraBrowser* owner, CefRefPtr<FaviconState> state, std::string url)
        : owner_(owner), state_(state), url_(std::move(url)) {}

    void OnDownloadImageFinished(const CefString& image_url, int http_status_code,
                                 CefRefPtr<CefImage> image) override {
        CraBrowser* owner = owner_;
        if (!owner || !image || image->IsEmpty()) return;
        int w = 0, h = 0;
        CefRefPtr<CefBinaryValue> png = image->GetAsPNG(2.0f, true, w, h);
        if (!png || png->GetSize() == 0) png = image->GetAsPNG(1.0f, true, w, h);
        if (!png || png->GetSize() == 0) return;
        size_t n = png->GetSize();
        std::vector<uint8_t> bytes(n);
        png->GetData(bytes.data(), n, 0);
        NSData* data = [NSData dataWithBytes:bytes.data() length:n];
        NSImage* img = [[NSImage alloc] initWithData:data];
        if (!img) return;
        state_->downloaded = url_;
        [owner.delegate browser:owner didLoadFavicon:img forURL:NSStringFromCef(image_url)];
    }

private:
    __weak CraBrowser* owner_;
    CefRefPtr<FaviconState> state_;
    std::string url_;
    IMPLEMENT_REFCOUNTING(FaviconCallback);
};

// MARK: - Browser fetch

typedef void (^CraFetchCompletion)(NSInteger, NSString*, NSString*, NSString*);

/// Collects a CefURLRequest's body. Requests made on the UI thread call back on it.
class FetchClient : public CefURLRequestClient {
public:
    explicit FetchClient(CraFetchCompletion completion, bool restricted = false)
        : completion_([completion copy]), restricted_(restricted) {}

    void OnDownloadData(CefRefPtr<CefURLRequest> request, const void* data, size_t length) override {
        if (restricted_ && body_.size() + length > 4 * 1024 * 1024) { request->Cancel(); return; }
        body_.append(static_cast<const char*>(data), length);
    }
    void OnRequestComplete(CefRefPtr<CefURLRequest> request) override {
        CefRefPtr<CefResponse> response = request->GetResponse();
        bool redirect = restricted_ && response && response->GetStatus() >= 300 && response->GetStatus() < 400;
        bool ok = response && (request->GetRequestStatus() == UR_SUCCESS || redirect);
        NSInteger status = ok ? response->GetStatus() : 0;
        NSString* finalURL = response ? NSStringFromCef(response->GetURL()) : @"";
        if (!finalURL.length) finalURL = NSStringFromCef(request->GetRequest()->GetURL());
        if (redirect) {
            NSString* location = NSStringFromCef(response->GetHeaderByName("Location"));
            if (location.length) finalURL = [NSURL URLWithString:location relativeToURL:[NSURL URLWithString:finalURL]].absoluteURL.absoluteString ?: finalURL;
        }
        NSString* mime = response ? NSStringFromCef(response->GetMimeType()) : @"";
        NSString* body = [[NSString alloc] initWithBytes:body_.data() length:body_.size() encoding:NSUTF8StringEncoding] ?: @"";
        CraFetchCompletion done = completion_;
        completion_ = nil;
        CefRefPtr<CefURLRequest> finished = request;
        dispatch_async(dispatch_get_main_queue(), ^{
            InFlight().erase(finished);
            if (done) done(status, finalURL, mime, body);
        });
    }
    /// Requests stay referenced until they complete.
    static std::set<CefRefPtr<CefURLRequest>>& InFlight() { static std::set<CefRefPtr<CefURLRequest>> s; return s; }
    void OnUploadProgress(CefRefPtr<CefURLRequest> request, int64_t current, int64_t total) override {}
    void OnDownloadProgress(CefRefPtr<CefURLRequest> request, int64_t current, int64_t total) override {}
    bool GetAuthCredentials(bool isProxy, const CefString& host, int port, const CefString& realm, const CefString& scheme,
                            CefRefPtr<CefAuthCallback> callback) override { return false; }

private:
    CraFetchCompletion completion_;
    std::string body_;
    bool restricted_;
    IMPLEMENT_REFCOUNTING(FetchClient);
};

// MARK: - DevTools client

// Diagnostic log for the DevTools life cycle: `defaults write dk.kildahl.cra devToolsLog -bool YES`,
// then read $TMPDIR/cra-devtools.log.
static void CraDevToolsLog(NSString* fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void CraDevToolsLog(NSString* fmt, ...) {
    static BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"devToolsLog"];
    if (!enabled) return;
    va_list ap;
    va_start(ap, fmt);
    NSString* s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString* path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"cra-devtools.log"];
    NSString* line = [NSString stringWithFormat:@"%.3f %@\n", [NSDate date].timeIntervalSince1970, s];
    FILE* f = fopen(path.fileSystemRepresentation, "a");
    if (f) { fputs(line.UTF8String, f); fclose(f); }
}

// Chrome's DevTools the way Arc (plain Chromium) shows it: the frontend runs with
// can_dock=true, draws the dock/page split and the device toolbar itself, and tells
// the embedder where the page goes (InspectorFrontendHost.setInspectedPageBounds).
// CEF opens Chrome-style DevTools as an undockable popup, so the popup is reloaded
// once with can_dock=true and the frontend's embedder calls are mirrored to the
// shell as console messages; the shell then lays the page window over the
// placeholder exactly like Chrome's BrowserView does.
static const char kCraDevToolsHooks[] =
    "(function(){var h=window.InspectorFrontendHost;if(!h||h.__cra)return;h.__cra=1;"
    "function find(root,sel){var r=root.querySelector(sel);if(r)return r;var all=root.querySelectorAll('*');"
    "for(var i=0;i<all.length;i++){if(all[i].shadowRoot){var f=find(all[i].shadowRoot,sel);if(f)return f;}}return null;}"
    "function make(){var b=document.createElement('button');b.id='cra-close';b.title='Close DevTools';b.setAttribute('aria-label','Close DevTools');"
    "b.style.cssText='all:unset;box-sizing:border-box;cursor:pointer;width:26px;height:26px;margin:0 2px;display:inline-flex;align-items:center;justify-content:center;border-radius:4px;color:var(--icon-default,#9aa0a6)';"
    "b.innerHTML='<svg width=\"14\" height=\"14\" viewBox=\"0 0 14 14\"><path d=\"M2 2l10 10M12 2L2 12\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" fill=\"none\"/></svg>';"
    "b.onmouseenter=function(){b.style.background='var(--sys-color-state-hover-on-subtle,rgba(128,128,128,.25))';};"
    "b.onmouseleave=function(){b.style.background='';};b.onclick=function(){console.log('__cra_devtools_close');};return b;}"
    "var timer=null;"
    "function installClose(){if(timer)return;var n=0;timer=setInterval(function(){"
    "if(find(document,'#cra-close')){clearInterval(timer);timer=null;return;}"
    "var bar=find(document,'.tabbed-pane-right-toolbar');"
    "if(bar&&bar.parentNode){var b=make();b.style.alignSelf='center';b.style.margin='0 4px 0 2px';b.style.order='9999';bar.parentNode.appendChild(b);clearInterval(timer);timer=null;return;}"
    "if(++n>60){clearInterval(timer);timer=null;var f=make();f.style.position='fixed';f.style.top='1px';f.style.right='4px';f.style.zIndex='2147483647';document.body.appendChild(f);}},150);}"
    "function removeClose(){if(timer){clearInterval(timer);timer=null;}var b=find(document,'#cra-close');if(b)b.remove();}"
    "h.closeWindow=function(){console.log('__cra_devtools_close');};"
    // Chrome asks the frontend for a panel or the element picker once it reports loadCompleted
    // (DevToolsWindow::DoAction); -runDevToolsAction queues on __craRun until then.
    "var lc=h.loadCompleted;h.loadCompleted=function(){var r=lc&&lc.apply(h,arguments);h.__craLoaded=1;"
    "var q=h.__craRun||[];h.__craRun=[];q.forEach(function(f){f();});return r;};"
    // The panel on show, so Console and Network can tell a switch from a close (GitHub #138):
    // the main tab bar is the one with Elements; its selected tab is #tab-<panel>.
    "(function(){var now=null,n=0,w=setInterval(function(){var e=find(document,'#tab-elements'),tabs=e&&e.parentNode;"
    "if(tabs){clearInterval(w);var report=function(){var t=tabs.querySelector('.tabbed-pane-header-tab.selected');"
    "var p=t&&t.id.indexOf('tab-')==0?t.id.slice(4):null;if(p&&p!==now){now=p;console.log('__cra_devtools_panel:'+p);}};"
    "report();new MutationObserver(report).observe(tabs,{attributes:true,subtree:true,attributeFilter:['class']});return;}"
    "if(++n>200)clearInterval(w);},150);})();"
    "if(!/[?&]can_dock=/.test(location.search)){installClose();return;}"
    "var sent=false;"
    "h.setInspectedPageBounds=function(b){sent=true;try{console.log('__cra_devtools_bounds:'+JSON.stringify({x:b.x,y:b.y,width:b.width,height:b.height}));}catch(e){}};"
    // Chrome never hears about docking: the shell owns the layout. The frontend only
    // needs its acknowledgement (DockController waits for it before relayout). Docked, the
    // frontend shows its own close button; undocked, the window's title bar has one.
    "h.setIsDocked=function(d,cb){console.log('__cra_devtools_docked:'+(d?1:0));removeClose();"
    "if(cb)setTimeout(function(){cb();},0);};"
    // Docked frontends re-send the placeholder on resize; an undocked one stays silent.
    "window.dispatchEvent(new Event('resize'));"
    "requestAnimationFrame(function(){requestAnimationFrame(function(){setTimeout(function(){if(!sent)console.log('__cra_devtools_docked:0');},80);});});"
    "})();";

class DevToolsClient : public CefClient, public CefLifeSpanHandler, public CefLoadHandler, public CefDisplayHandler,
                       public CefRequestHandler {
public:
    DevToolsClient(NSRect frame, CraBrowser* owner, NSView* host) : frame_(frame), owner_(owner), host_(host) {}
    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

    bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                        bool user_gesture, bool is_redirect) override {
        if (frame->IsMain()) CraDevToolsLog(@"OnBeforeBrowse %s", request->GetURL().ToString().c_str());
        return false;
    }
    // The frontend's own helper pages (device_mode_emulation_frame.html when undocked)
    // would become stray CEF windows; Chrome never shows them either.
    bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int popup_id,
                       const CefString& target_url, const CefString& target_frame_name,
                       WindowOpenDisposition target_disposition, bool user_gesture,
                       const CefPopupFeatures& popupFeatures, CefWindowInfo& windowInfo,
                       CefRefPtr<CefClient>& client, CefBrowserSettings& settings,
                       CefRefPtr<CefDictionaryValue>& extra_info, bool* no_javascript_access) override {
        std::string url = target_url.ToString();
        CraDevToolsLog(@"DevTools popup %s", url.c_str());
        if (url.rfind("devtools://", 0) == 0 || url.empty() || url == "about:blank") return true;
        if (CraBrowser* o = owner_) [o.delegate browser:o requestsNewTabWithURL:[NSString stringWithUTF8String:url.c_str()] inBackground:NO];
        return true;
    }
    void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, TransitionType transition_type) override {
        if (!frame->IsMain()) return;
        CraDevToolsLog(@"OnLoadStart %s", frame->GetURL().ToString().c_str());
        // Chrome picks the frontend URL (OnBeforeBrowse never sees it), so the earliest
        // point to swap in can_dock=true is the first load's start: the frontend app then
        // loads once instead of twice (GitHub #42).
        if (host_) MakeDockable(browser, frame);
    }
    void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int httpStatusCode) override {
        if (!frame->IsMain()) return;
        CraDevToolsLog(@"OnLoadEnd %s", frame->GetURL().ToString().c_str());
        if (host_) Prepare(browser, frame);
        else if (CraBrowser* o = owner_; o && IsFrontend(frame->GetURL().ToString())) [o runDevToolsAction];
    }

    static bool IsFrontend(const std::string& url) {
        // Only the main frontend; helper pages it opens (device_mode_emulation_frame.html
        // when undocked) must not report dock state or page bounds.
        return url.rfind("devtools://", 0) == 0
            && (url.find("/devtools_app.html") != std::string::npos || url.find("/inspector.html") != std::string::npos);
    }

    // A Chrome-style frontend opens undockable; load it again with can_dock=true (once).
    bool MakeDockable(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame) {
        std::string url = frame->GetURL().ToString();
        if (reloaded_ || !IsFrontend(url) || !browser->GetHost()->HasView() || url.find("can_dock=") != std::string::npos) return false;
        reloaded_ = true;
        std::string docked = url + (url.find('?') == std::string::npos ? "?" : "&") + "can_dock=true";
        CraDevToolsLog(@"reloading as dockable: %s", docked.c_str());
        frame->LoadURL(docked);
        return true;
    }

    // Docked mode: make a Chrome-style frontend dockable, then hook it.
    // Alloy frontends (can_dock=false, no close button) only get the close button.
    void Prepare(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame) {
        std::string url = frame->GetURL().ToString();
        if (!IsFrontend(url) || MakeDockable(browser, frame)) return;
        // The undockable load that MakeDockable replaced still reports its end.
        if (reloaded_ && url.find("can_dock=") == std::string::npos) return;
        frame->ExecuteJavaScript(kCraDevToolsHooks, frame->GetURL(), 0);
        if (CraBrowser* o = owner_) [o runDevToolsAction];
    }

    bool OnConsoleMessage(CefRefPtr<CefBrowser> browser, cef_log_severity_t level, const CefString& message,
                          const CefString& source, int line) override {
        static const std::string kClose = "__cra_devtools_close";
        static const std::string kBounds = "__cra_devtools_bounds:";
        static const std::string kDocked = "__cra_devtools_docked:";
        static const std::string kPanel = "__cra_devtools_panel:";
        std::string m = message.ToString();
        if (m == kClose) {
            if (CraBrowser* o = owner_) [o closeDevTools];
            return true;
        }
        if (m.rfind(kBounds, 0) == 0) {
            NSData* data = [[NSString stringWithUTF8String:m.c_str() + kBounds.size()] dataUsingEncoding:NSUTF8StringEncoding];
            id d = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if ([d isKindOfClass:[NSDictionary class]]) {
                NSRect r = NSMakeRect([d[@"x"] doubleValue], [d[@"y"] doubleValue], [d[@"width"] doubleValue], [d[@"height"] doubleValue]);
                CraDevToolsLog(@"bounds %@", NSStringFromRect(r));
                if (CraBrowser* o = owner_) [o.delegate browser:o devToolsPageBounds:r];
            }
            return true;
        }
        if (m.rfind(kPanel, 0) == 0) {
            NSString* panel = [NSString stringWithUTF8String:m.c_str() + kPanel.size()];
            CraDevToolsLog(@"panel %@", panel);
            CraBrowser* o = owner_;
            if (o && panel.length && [o.delegate respondsToSelector:@selector(browser:devToolsShowsPanel:)])
                [o.delegate browser:o devToolsShowsPanel:panel];
            return true;
        }
        if (m.rfind("__cra_dbg:", 0) == 0) { CraDevToolsLog(@"%s", m.c_str()); return true; }
        if (m.rfind(kDocked, 0) == 0) {
            BOOL docked = m.size() > kDocked.size() && m[kDocked.size()] == '1';
            CraDevToolsLog(@"docked=%d", docked);
            if (CraBrowser* o = owner_) [o.delegate browser:o devToolsDocked:docked];
            return true;
        }
        return false;
    }
    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        g_liveBrowsers++;
        if (CraBrowser* o = owner_) [o devToolsBrowserCreated:browser];
        NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
        if (host_) {
            if (browser->GetHost()->HasView()) {
                // Chrome-style (Views) DevTools: CraDevToolsWindowDelegate reports the
                // window once it exists. The frontend may already be loaded by now.
                CefRefPtr<CefFrame> main = browser->GetMainFrame();
                CraDevToolsLog(@"OnAfterCreated (Views) url=%s loading=%d", main ? main->GetURL().ToString().c_str() : "",
                               browser->IsLoading());
                if (main && !browser->IsLoading()) Prepare(browser, main);
                return;
            }
            // Alloy: CEF owns a hidden window; the shell attaches it as a child window
            // over the dock area. (A child *browser* for DevTools trips a CHECK in CEF
            // 154, and re-parenting the view is unsafe because CEF closes `view.window`
            // when DevTools closes.)
            if (CraBrowser* o = owner_) [o.delegate browser:o didCreateDevToolsView:view];
            return;
        }
        // CEF sizes its own DevTools window with a default; put it where we want it.
        NSWindow* w = view.window;
        if (w && frame_.size.width > 0) {
            [w setFrame:frame_ display:YES];
            [w makeKeyAndOrderFront:nil];
        }
    }
    bool DoClose(CefRefPtr<CefBrowser> browser) override { return false; }
    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
        g_liveBrowsers--;
        CraDevToolsLog(@"OnBeforeClose");
        if (CraBrowser* o = owner_) { [o devToolsBrowserClosed]; [o.delegate browserDidCloseDevTools:o]; }
        if (g_quitting && g_liveBrowsers <= 0) CraQuitMessageLoop();
    }
private:
    NSRect frame_;
    __weak CraBrowser* owner_;
    NSView* host_;
    bool reloaded_ = false;
    IMPLEMENT_REFCOUNTING(DevToolsClient);
};

/// The page area before a page reports its own background: Arc fills it black while websites
/// are dark and white while they are light (measured on Arc 1.171, also for a tab it restores
/// unloaded). Pages follow the app's appearance; Cra sets no colour scheme of its own.
static BOOL PagesAreDark() {
    if (g_websiteAppearance) return g_websiteAppearance == 2;
    return [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
        isEqualToString:NSAppearanceNameDarkAqua];
}
static cef_color_t CraCanvasColor() {
    return PagesAreDark() ? CefColorSetARGB(255, 0, 0, 0) : CefColorSetARGB(255, 255, 255, 255);
}

// "rgb(r, g, b)" / "rgba(r, g, b, a)" from getComputedStyle as "#RRGGBB"; "" when
// unparsable or mostly transparent.
static NSString* HexFromCSSColor(const std::string& css) {
    int r = 0, g = 0, b = 0; float a = 1;
    if (sscanf(css.c_str(), "rgba(%d, %d, %d, %f)", &r, &g, &b, &a) == 4 || sscanf(css.c_str(), "rgb(%d, %d, %d)", &r, &g, &b) == 3) {
        if (a > 0.5f) return [NSString stringWithFormat:@"#%02X%02X%02X", r, g, b];
    }
    return @"";
}

// What the page paints behind its content: the root's background, else the body's
// (CSS propagates it to the canvas), else the canvas colour of the page's color
// scheme ('' before the document has a root).
#define CRA_PAGE_BACKGROUND_FN \
    "function(){var r=document.documentElement;if(!r)return '';" \
    "var bg=function(e){var c=e?getComputedStyle(e).backgroundColor:'';return c&&c!=='transparent'&&c!=='rgba(0, 0, 0, 0)'?c:'';};" \
    "var c=bg(r)||bg(document.body);" \
    "if(!c){var d=document.createElement('div');d.style.color='Canvas';r.appendChild(d);c=getComputedStyle(d).color;d.remove();}" \
    "return c;}"

// Runs a page script through Cra Helper's renderer handler (Sources/CraHelper/main.cc), never
// through the page's console: Cra writes nothing to a site's DevTools and adds no globals.
// `script` is a function expression that takes `send(string)`, whose strings come back as
// "Cra.page" messages (CraClient::HandlePageMessage). A named script runs once per document:
// later runs call the function it returned instead, if it returned one.
static void RunPageScript(CefRefPtr<CefFrame> frame, const std::string& name, const CefString& script) {
    if (!frame || !frame->IsValid()) return;
    CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create("Cra.run");
    message->GetArgumentList()->SetString(0, name);
    message->GetArgumentList()->SetString(1, script);
    frame->SendProcessMessage(PID_RENDERER, message);
}

// Answers "bg:<css colour>"; installed once per document, re-run on load, after late
// stylesheets and when the OS appearance flips.
static const char kBackgroundProbe[] =
    "(function(send){var color=" CRA_PAGE_BACKGROUND_FN ";"
    "var probe=function(){try{var c=color();if(c)send('bg:'+c);}catch(e){}};"
    "matchMedia('(prefers-color-scheme: dark)').addEventListener('change',function(){setTimeout(probe,50);});"
    "setTimeout(probe,1500);probe();return probe;})";

// While a page is parsed, the same colour on every frame (only changes are sent). CEF draws a
// new renderer's first page transparent (chromiumembedded/cef#3891), so the view's canvas showed
// through a page with no background of its own until its load ended: black text on black while
// a slow image loaded. Frames wait for render-blocking stylesheets, so the first answer already
// has the page's styles; the probe above takes over once the document is parsed.
static const char kLoadingBackgroundProbe[] =
    "(function(send){var color=" CRA_PAGE_BACKGROUND_FN ",last='',n=0;"
    "function tick(){try{var c=color();if(c&&c!==last){last=c;send('bg:'+c);}}catch(e){}"
    "if(document.readyState==='loading'&&++n<600)requestAnimationFrame(tick);}"
    "requestAnimationFrame(tick);})";

// MARK: - Content blocking and app links

// What a blocked request gets instead of the network: no bytes and Chromium's
// ERR_BLOCKED_BY_CLIENT, the error Chrome's own blockers give. The page sees a request that
// failed (XMLHttpRequest's `error`, a rejected fetch), as from an unreachable server.
class CraBlockedRequestHandler : public CefResourceHandler {
public:
    bool Open(CefRefPtr<CefRequest> request, bool& handle_request, CefRefPtr<CefCallback> callback) override {
        handle_request = true;
        return true;
    }
    void GetResponseHeaders(CefRefPtr<CefResponse> response, int64_t& response_length, CefString& redirectUrl) override {
        response->SetError(ERR_BLOCKED_BY_CLIENT);
        response_length = 0;
    }
    bool Read(void* data_out, int bytes_to_read, int& bytes_read, CefRefPtr<CefResourceReadCallback> callback) override {
        bytes_read = 0;
        return false;
    }
    void Cancel() override {}

private:
    IMPLEMENT_REFCOUNTING(CraBlockedRequestHandler);
};

// Stops third-party requests to listed ad and tracker domains (CraContentBlocker.h):
// a frame is cancelled, anything else fails (CraBlockedRequestHandler).
// Runs on the IO thread; stateless, the list and the switch are global atomics.
//
// Also lets links with a scheme Chromium can't load (macappstore:, mailto:, zoommtg:,
// slack:, …) reach the app registered for it. CEF only asks a resource request handler,
// so without this every such link failed with ERR_UNKNOWN_URL_SCHEME. Allowing it hands
// the link to Chrome's ExternalProtocolHandler, which blocks dangerous schemes and asks
// "Open <app>?" with "Always allow" like Chrome and Arc.
class CraContentBlockingHandler : public CefResourceRequestHandler {
public:
    explicit CraContentBlockingHandler(bool external = true) : external_(external) {}
    // A blocked frame is cancelled and stays empty: failing it would draw Chromium's
    // "blocked" error page where the ad was.
    ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                     CefRefPtr<CefRequest> request, CefRefPtr<CefCallback> callback) override {
        return request->GetResourceType() == RT_SUB_FRAME && Blocks(browser, request) ? RV_CANCEL : RV_CONTINUE;
    }

    // Everything else a page asks a blocked host for fails instead. A cancelled request is
    // one the page called off: an XMLHttpRequest reports `abort`, which scripts that wait for
    // load, error or timeout never hear. Adobe Target 2.9 to 2.10 kept the page hidden
    // (`body {opacity: 0}`) on ziplyfiber.com, fidelity.com and allstate.com for that reason.
    CefRefPtr<CefResourceHandler> GetResourceHandler(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                                     CefRefPtr<CefRequest> request) override {
        if (request->GetResourceType() == RT_SUB_FRAME || !Blocks(browser, request)) return nullptr;
        return new CraBlockedRequestHandler();
    }

    void OnProtocolExecution(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                             bool& allow_os_execution) override {
        // cra:// is Cra's own scripting scheme; a page must not drive it.
        std::string url = request->GetURL().ToString();
        allow_os_execution = external_ && url.compare(0, 4, "cra:") != 0;
    }

private:
    // Whether the blocker stops this request of the tab's top-level page (IO thread).
    static bool Blocks(CefRefPtr<CefBrowser> browser, CefRefPtr<CefRequest> request) {
        if (!cra_blocker::Enabled().load(std::memory_order_relaxed)) return false;
        if (!browser || request->GetResourceType() == RT_MAIN_FRAME) return false;
        CefRefPtr<CefFrame> top = browser->GetMainFrame();
        if (!top) return false;
        std::string pageHost = cra_blocker::WebHost(top->GetURL().ToString());
        std::string requestHost = cra_blocker::WebHost(request->GetURL().ToString());
        return cra_blocker::ShouldBlock(requestHost, pageHost);
    }

    const bool external_;
    IMPLEMENT_REFCOUNTING(CraContentBlockingHandler);
};

// MARK: - Browser client

// Chrome's permission request types as CraCEF's `kinds` bits (CraCEF.h), so the sheet can say
// what a page asks for. A type CEF adds later, not in this table, comes through as 16.
static const struct { uint32_t cef; NSUInteger kind; } kPermissionKinds[] = {
    {CEF_PERMISSION_TYPE_CAMERA_STREAM | CEF_PERMISSION_TYPE_CAMERA_PAN_TILT_ZOOM, 1},
    {CEF_PERMISSION_TYPE_MIC_STREAM, 2},
    {CEF_PERMISSION_TYPE_GEOLOCATION, 4},
    {CEF_PERMISSION_TYPE_NOTIFICATIONS, 8},
    {CEF_PERMISSION_TYPE_CLIPBOARD, 1 << 5},
    {CEF_PERMISSION_TYPE_WINDOW_MANAGEMENT, 1 << 6},
    {CEF_PERMISSION_TYPE_LOCAL_NETWORK_ACCESS_DEPRECATED | CEF_PERMISSION_TYPE_LOCAL_NETWORK, 1 << 7},
    {CEF_PERMISSION_TYPE_LOOPBACK_NETWORK, 1 << 8},
    {CEF_PERMISSION_TYPE_STORAGE_ACCESS, 1 << 9},
    {CEF_PERMISSION_TYPE_TOP_LEVEL_STORAGE_ACCESS, 1 << 10},
    {CEF_PERMISSION_TYPE_LOCAL_FONTS, 1 << 11},
    {CEF_PERMISSION_TYPE_IDLE_DETECTION, 1 << 12},
    {CEF_PERMISSION_TYPE_MIDI_SYSEX, 1 << 13},
    {CEF_PERMISSION_TYPE_MULTIPLE_DOWNLOADS, 1 << 14},
    {CEF_PERMISSION_TYPE_KEYBOARD_LOCK, 1 << 15},
    {CEF_PERMISSION_TYPE_POINTER_LOCK, 1 << 16},
    {CEF_PERMISSION_TYPE_PROTECTED_MEDIA_IDENTIFIER, 1 << 17},
    {CEF_PERMISSION_TYPE_REGISTER_PROTOCOL_HANDLER, 1 << 18},
    {CEF_PERMISSION_TYPE_AR_SESSION, 1 << 19},
    {CEF_PERMISSION_TYPE_VR_SESSION, 1 << 20},
    {CEF_PERMISSION_TYPE_HAND_TRACKING, 1 << 21},
    {CEF_PERMISSION_TYPE_SENSORS, 1 << 22},
    {CEF_PERMISSION_TYPE_DISK_QUOTA, 1 << 23},
    {CEF_PERMISSION_TYPE_IDENTITY_PROVIDER, 1 << 24},
    {CEF_PERMISSION_TYPE_CAPTURED_SURFACE_CONTROL, 1 << 25},
    {CEF_PERMISSION_TYPE_WEB_APP_INSTALLATION, 1 << 26},
    {CEF_PERMISSION_TYPE_FILE_SYSTEM_ACCESS, 1 << 27},
    {CEF_PERMISSION_TYPE_AMBIENT_LOGIN, 1 << 28},
};

static NSUInteger CraPermissionKinds(uint32_t requested) {
    NSUInteger kinds = 0;
    for (const auto& k : kPermissionKinds) {
        if (requested & k.cef) kinds |= k.kind;
        requested &= ~k.cef;
    }
    return requested ? kinds | 16 : kinds;
}

// Continue must run after CEF attaches the prompt; it is synchronous inside this task.
// Snapshot and restore within one UI task, so another user decision cannot interleave.
class CraIgnoreAgentPermission : public CefTask {
public:
    CraIgnoreAgentPermission(CefRefPtr<CefRequestContext> context, CefString origin,
                             CefRefPtr<CefPermissionPromptCallback> callback)
        : context_(context), origin_(origin), callback_(callback) {}
    void Execute() override {
        CEF_REQUIRE_UI_THREAD();
        if (completed_) return;
        completed_ = true;
        auto previous = context_->GetWebsiteSetting(origin_, CefString(), CEF_CONTENT_SETTING_TYPE_PERMISSION_AUTOBLOCKER_DATA);
        if (previous) previous = previous->Copy();
        callback_->Continue(CEF_PERMISSION_RESULT_IGNORE);
        context_->SetWebsiteSetting(origin_, CefString(), CEF_CONTENT_SETTING_TYPE_PERMISSION_AUTOBLOCKER_DATA, previous);
    }
private:
    bool completed_ = false;
    CefRefPtr<CefRequestContext> context_;
    CefString origin_;
    CefRefPtr<CefPermissionPromptCallback> callback_;
    IMPLEMENT_REFCOUNTING(CraIgnoreAgentPermission);
};

class CraClient : public CefClient,
                  public CefLifeSpanHandler,
                  public CefLoadHandler,
                  public CefDisplayHandler,
                  public CefRequestHandler,
                  public CefContextMenuHandler,
                  public CefKeyboardHandler,
                  public CefDownloadHandler,
                  public CefFocusHandler,
                  public CefPermissionHandler,
                  public CefFindHandler,
                  public CefCommandHandler,
                  public CefRenderHandler,
                  public CefJSDialogHandler,
                  public CefDialogHandler {
public:
    CraBrowser* owner() { return owner_; }
    /// Cra closed this page (-[CraBrowser close]). Kept here rather than read from the owner:
    /// the CraBrowser can be gone before Chromium asks.
    void SetCloseRequested() { close_requested_ = true; }
    explicit CraClient(CraBrowser* owner) : windowless_(owner.isAgent), owner_(owner), ownerless_(owner == nil), blocker_(new CraContentBlockingHandler(!owner.isAgent)) { CraClientRegistry().insert(static_cast<const void*>(static_cast<CefClient*>(this))); }
    ~CraClient() override { CraClientRegistry().erase(static_cast<const void*>(static_cast<CefClient*>(this))); }

    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
    CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override { return this; }
    CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
    CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
    CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }
    CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return this; }
    CefRefPtr<CefFindHandler> GetFindHandler() override { return this; }
    CefRefPtr<CefCommandHandler> GetCommandHandler() override { return this; }
    CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }

    // JS dialogs ----------------------------------------------------------

    // Cra closes pages with CloseBrowser(true), which skips beforeunload. With DevTools docked
    // Chromium still asked "Leave site?" (a shop with something in its cart): DevTools close
    // first and the page's beforeunload ran anyway. The tab was already gone, so its page window
    // stayed over the next tab, and after Cancel it never closed. A page Cra closes leaves.
    // Normal pages keep Chrome's prompts for everything else; windowless agents never show them.
    bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser, const CefString& message_text, bool is_reload,
                              CefRefPtr<CefJSDialogCallback> callback) override {
        if (!windowless_ && !close_requested_) return false;
        callback->Continue(true, CefString());
        return true;
    }

    CefRefPtr<CefRenderHandler> GetRenderHandler() override { return windowless_ ? this : nullptr; }
    void GetViewRect(CefRefPtr<CefBrowser>, CefRect& rect) override { rect = CefRect(0, 0, 1280, 800); }
    void OnPaint(CefRefPtr<CefBrowser>, PaintElementType, const RectList&, const void*, int, int) override {
        // Chromium owns the surface; MCP captures it through Page.captureScreenshot.
    }

    CefRefPtr<CefDialogHandler> GetDialogHandler() override { return windowless_ ? this : nullptr; }
    bool OnJSDialog(CefRefPtr<CefBrowser>, const CefString&, JSDialogType, const CefString&,
                    const CefString&, CefRefPtr<CefJSDialogCallback>, bool& suppress) override {
        if (windowless_) suppress = true;
        return false;
    }
    bool OnFileDialog(CefRefPtr<CefBrowser>, FileDialogMode, const CefString&, const CefString&,
                      const std::vector<CefString>&, const std::vector<CefString>&,
                      const std::vector<CefString>&, CefRefPtr<CefFileDialogCallback> callback) override {
        callback->Cancel(); return true;
    }

    // Life span -----------------------------------------------------------

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        CEF_REQUIRE_UI_THREAD();
        g_liveBrowsers++;
        if (CraBrowser* o = owner_) [o adoptBrowser:browser];
        // Document PiP deliberately has no owner; a tab whose weak owner vanished must close.
        else if (!ownerless_) browser->GetHost()->CloseBrowser(true);
        if (ownerless_) FloatDocumentPictureInPicture(browser, 0);
    }

    void FinishAgentPermission() {
        if (!agent_permission_) return;
        auto pending = agent_permission_;
        agent_permission_ = nullptr;
        pending->Execute();
    }

    bool DoClose(CefRefPtr<CefBrowser> browser) override { FinishAgentPermission(); return false; }

    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
        CEF_REQUIRE_UI_THREAD();
        g_liveBrowsers--;
        if (CraBrowser* o = owner_) [o browserClosed];
        if (g_quitting && g_liveBrowsers <= 0) CraQuitMessageLoop();
    }

    void OnBeforeDevToolsPopup(CefRefPtr<CefBrowser> browser, CefWindowInfo& windowInfo, CefRefPtr<CefClient>& client,
                               CefBrowserSettings& settings, CefRefPtr<CefDictionaryValue>& extra_info,
                               bool* use_default_window) override {
        CraBrowser* o = owner_;
        if (!o) return;
        client = new DevToolsClient(NSZeroRect, o, o.containerView);
        *use_default_window = false;
    }

    bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int popup_id,
                       const CefString& target_url, const CefString& target_frame_name,
                       WindowOpenDisposition target_disposition, bool user_gesture,
                       const CefPopupFeatures& popupFeatures, CefWindowInfo& windowInfo,
                       CefRefPtr<CefClient>& client, CefBrowserSettings& settings,
                       CefRefPtr<CefDictionaryValue>& extra_info, bool* no_javascript_access) override {
        CEF_REQUIRE_UI_THREAD();
        CraBrowser* o = owner_;
        // An extension's chrome.tabs.create, offered through the page that is its current window
        // (extension-tabs-create.patch): the tab goes where the extension's pages go, whatever this
        // page is (a tab, a Little Window, a side panel), and the extension keeps its id (#292).
        // The patch marks it in extra_info, which a page can't set (it can pick a frame name).
        if (extra_info && extra_info->HasKey("cra_extension_tab")) {
            extra_info = nullptr;
            if (!g_extensionTabHandler || !g_chromeHosting) return true;
            CraBrowser* host = g_extensionTabHandler(NSStringFromCef(target_url), ProfileFolderName(browser),
                                                     target_disposition == CEF_WOD_NEW_BACKGROUND_TAB, o);
            if (!host) return true;
            client = [host cefClient];
            CraPageSettings(settings);
            return false;
        }
        if (!o || !o.delegate) return true;
        // Document Picture in Picture (documentPictureInPicture.requestWindow: Google Meet's call
        // window): CEF always makes Chrome's own Picture in Picture window for it. It is not a
        // tab, so it gets a client with no CraBrowser rather than a new tab to host it, which
        // showed up in the sidebar, was selected and took the window off the tab the user picked
        // (GitHub #198). The page that opened it keeps it, and Chrome closes it with that page.
        if (target_disposition == CEF_WOD_NEW_PICTURE_IN_PICTURE) {
            client = new CraClient(nil);
            CraPageSettings(settings);
            return false;
        }
        // Another app's address (spotify:) opens no tab: Cra asks "Open <app>?" over this page.
        if (g_appLinkHandler && g_appLinkHandler(o, NSStringFromCef(target_url), user_gesture)) return true;
        if (OpensLittleWindow(o, target_url, target_disposition, user_gesture)) return true;
        if (OpensSplitPane(o, target_url, target_disposition, user_gesture)) return true;
        // A target=_blank link the user clicked (Shift-clicked: a new window) may open in a
        // Peek; window.open with features (a sign-in popup) is CEF_WOD_NEW_POPUP and stays one.
        if (user_gesture && (target_disposition == CEF_WOD_NEW_FOREGROUND_TAB || target_disposition == CEF_WOD_NEW_WINDOW)
            && [o.delegate respondsToSelector:@selector(browser:opensPeekForURL:shiftClick:newTab:)]
            && [o.delegate browser:o opensPeekForURL:NSStringFromCef(target_url)
                        shiftClick:target_disposition == CEF_WOD_NEW_WINDOW
                           newTab:target_disposition == CEF_WOD_NEW_FOREGROUND_TAB]) return true;
        BOOL background = (target_disposition == CEF_WOD_NEW_BACKGROUND_TAB);
        CraBrowser* host = [o.delegate browser:o popupHostForURL:NSStringFromCef(target_url) inBackground:background];
        if (!host) return true;  // blocked
        client = [host cefClient];
        CraPageSettings(settings);
        if (g_chromeHosting) return false;  // Views path: CraChromeViewDelegate hosts the popup view
        NSView* view = host.containerView;
        NSRect b = view.bounds;
        windowInfo.SetAsChild((__bridge void*)view, CefRect(0, 0, (int)b.size.width, (int)b.size.height));
        if (g_useChromeStyle) windowInfo.runtime_style = CEF_RUNTIME_STYLE_CHROME;
        return false;  // allow, CEF creates it into our view with the opener kept
    }

    // Load ----------------------------------------------------------------

    void OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool isLoading, bool canGoBack,
                              bool canGoForward) override {
        CraBrowser* o = owner_;
        if (!o) return;
        if (isLoading && !o.isLoading) o.hasCommittedLoad = NO;
        o.isLoading = isLoading;
        o.canGoBack = canGoBack;
        o.canGoForward = canGoForward;
        [o.delegate browser:o didChangeLoading:isLoading canGoBack:canGoBack canGoForward:canGoForward];
    }

    void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, TransitionType transition_type) override {
        // The last page's colour must not show under the next one while it loads: the canvas
        // does until this one reports its own.
        CraBrowser* o = owner_;
        if (!o || !frame->IsMain()) return;
        o.pageBackgroundColor = 0;
        if (CefRefPtr<CefBrowserView> view = CefBrowserView::GetForBrowser(browser)) view->SetBackgroundColor(o.pageFill);
        if ([o.delegate respondsToSelector:@selector(browser:didReportBackgroundColor:)])
            [o.delegate browser:o didReportBackgroundColor:@""];
        RunPageScript(frame, "", kLoadingBackgroundProbe);
        SetCommittedLoad(o, YES);
        [o keepAudioMuted];
    }

    void SetCommittedLoad(CraBrowser* o, BOOL committed) {
        if (o.hasCommittedLoad == committed) return;
        o.hasCommittedLoad = committed;
        if ([o.delegate respondsToSelector:@selector(browser:didChangeCommittedLoad:)])
            [o.delegate browser:o didChangeCommittedLoad:committed];
    }

    void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int httpStatusCode) override {
        // Every frame reports Picture in Picture changes (the events don't bubble, hence capture).
        // Every frame reports Picture in Picture changes (the events don't bubble, hence capture).
        RunPageScript(frame, "pip",
            "(function(send){"
            "var cur=null;function playing(v){send('pip:play'+(v.paused||v.ended?0:1));}"
            // "pip:time:<seconds>:<duration>" feeds the scrubber; duration 0 is a stream with no end.
            "function time(v){send('pip:time:'+v.currentTime+':'+(isFinite(v.duration)?v.duration:0));}"
            "function watch(v){cur=v;playing(v);time(v);v.addEventListener('play',function(){if(cur===v)playing(v);});"
            "v.addEventListener('pause',function(){if(cur===v)playing(v);});v.addEventListener('ended',function(){if(cur===v)playing(v);});"
            "['timeupdate','durationchange','seeked','loadedmetadata'].forEach(function(n){v.addEventListener(n,function(){if(cur===v)time(v);});});}"
            "document.addEventListener('enterpictureinpicture',function(e){send('pip:1');watch(e.target);},true);"
            "document.addEventListener('leavepictureinpicture',function(){cur=null;send('pip:0');},true);"
            "if(document.pictureInPictureElement){send('pip:1');watch(document.pictureInPictureElement);}})");
        if (!frame->IsMain()) return;
        CraBrowser* o = owner_;
        if (!o) return;
        [o.delegate browser:o didFinishLoadingURL:NSStringFromCef(frame->GetURL()) title:o.currentTitle
                 statusCode:httpStatusCode];
        // The toolbar takes the page's pixels, not its theme-color (ToolbarSampler, #629).
        RunPageScript(frame, "bg", kBackgroundProbe);
    }

    // What the page scripts above send(): "pip:…", "bg:<css colour>" or "theme:<css colour>".
    void HandlePageMessage(CefRefPtr<CefBrowser> browser, const std::string& m) {
        if (m.compare(0, 4, "pip:") == 0) {
            CraBrowser* o = owner_;
            if (!o) return;
            std::string v = m.substr(4);
            if (v == "1" || v == "0") {
                BOOL active = (v == "1");
                if (o.isInPictureInPicture != active) {
                    o.isInPictureInPicture = active;
                    if (!active) o.isPictureInPicturePlaying = NO;
                    if ([o.delegate respondsToSelector:@selector(browser:didChangePictureInPicture:)])
                        [o.delegate browser:o didChangePictureInPicture:active];
                }
            } else if (v == "play1" || v == "play0") {
                BOOL playing = (v == "play1");
                o.isPictureInPicturePlaying = playing;
                if ([o.delegate respondsToSelector:@selector(browser:didChangePictureInPicturePlayback:)])
                    [o.delegate browser:o didChangePictureInPicturePlayback:playing];
            } else if (v == "want") {
                // A frame has a video to put in Picture in Picture: only now does the page get
                // the key press that lends it user activation (see PictureInPictureScript).
                if (!o.isInPictureInPicture) [o nudgeUserActivation];
            } else if (v.compare(0, 5, "time:") == 0) {
                double position = 0, duration = 0;
                if (sscanf(v.c_str() + 5, "%lf:%lf", &position, &duration) == 2 &&
                    [o.delegate respondsToSelector:@selector(browser:didChangePictureInPictureTime:duration:)])
                    [o.delegate browser:o didChangePictureInPictureTime:position duration:duration];
            } else if (v.compare(0, 3, "err") == 0) {
                NSLog(@"CraCEF: Picture in Picture %s", v.c_str());
            }
            return;
        }
        const std::string bgPrefix = "bg:";
        if (m.compare(0, bgPrefix.size(), bgPrefix) == 0) {
            CraBrowser* o = owner_;
            NSString* hex = HexFromCSSColor(m.substr(bgPrefix.size()));
            if (o && hex.length) {
                // Under the page (CraChromeViewDelegate::OnThemeChanged).
                o.pageBackgroundColor = 0xFF000000 | (cef_color_t)strtoul(hex.UTF8String + 1, nullptr, 16);
                if (CefRefPtr<CefBrowserView> view = CefBrowserView::GetForBrowser(browser))
                    view->SetBackgroundColor(o.pageBackgroundColor);
            }
            if (o && hex.length && [o.delegate respondsToSelector:@selector(browser:didReportBackgroundColor:)])
                [o.delegate browser:o didReportBackgroundColor:hex];
            return;
        }
    }

    void OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, ErrorCode errorCode,
                     const CefString& errorText, const CefString& failedUrl) override {
        if (!frame->IsMain()) return;
        // A tab left blank is often a navigation that failed or was cut off; Help ▸ Export
        // Diagnostics sends this log, so the line names the site only.
        LOG(WARNING) << "Cra: loading " << LogHost(browser, failedUrl) << " failed: " << errorText.ToString() << " ("
                     << (int)errorCode << ")";
        if ((int)errorCode == -3 /* ERR_ABORTED */) return;
        ReportProcessEvent(browser, @"loadError", [NSString stringWithFormat:@"%d", (int)errorCode], failedUrl);
        CraBrowser* o = owner_;
        if (o && [o.delegate respondsToSelector:@selector(browser:didFailLoadingURL:errorCode:)])
            [o.delegate browser:o didFailLoadingURL:NSStringFromCef(failedUrl) errorCode:(NSInteger)errorCode];
        // Chrome-style pages get Chrome's own error page: Reload retries the site and it
        // reloads by itself when the network returns. Ours, a data: URL loaded on top,
        // made Reload reload the error and added a history entry.
        if (browser->GetHost()->GetRuntimeStyle() == CEF_RUNTIME_STYLE_CHROME) return;
        // Chrome fails a navigation that hits an auth challenge with this error, commits a
        // blank page and asks for the password over it. Our page would replace both.
        if ((int)errorCode == -338 /* ERR_INVALID_AUTH_CREDENTIALS */) return;
        std::string url = failedUrl.ToString();
        std::string err = errorText.ToString();
        std::string html =
            "<!doctype html><html><head><meta charset=utf-8><title>Can’t reach this page</title>"
            "<style>html{background:#f5f5f7;color:#1d1d1f;font:15px -apple-system,system-ui}"
            "@media(prefers-color-scheme:dark){html{background:#1c1c1e;color:#f5f5f7}}"
            "body{display:flex;min-height:90vh;align-items:center;justify-content:center;margin:0}"
            "main{max-width:420px;padding:32px}h1{font-size:22px;margin:0 0 8px}p{opacity:.7;margin:0 0 6px}"
            "code{font:13px ui-monospace,Menlo;opacity:.6;word-break:break-all}</style></head><body><main>"
            "<h1>Cra can’t reach this page</h1><p>" + err + " (" + std::to_string((int)errorCode) + ")</p>"
            "<code>" + url + "</code></main></body></html>";
        CefString encoded = CefBase64Encode(html.data(), html.size());
        frame->LoadURL("data:text/html;base64," + encoded.ToString());
    }

    // Display -------------------------------------------------------------

    void OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& url) override {
        if (!frame->IsMain()) return;
        CraBrowser* o = owner_;
        if (!o) return;
        // A source page (View Source, a typed view-source: address) reports the address it shows the
        // source of. Chrome and Arc show view-source: in front of it, and the tab keeps it, so a
        // relaunch opens the source again rather than the page (#348).
        std::string address = url.ToString();
        if (CefRefPtr<CefNavigationEntry> entry = browser->GetHost()->GetVisibleNavigationEntry()) {
            std::string shown = entry->GetDisplayURL().ToString();
            if (shown.rfind("view-source:", 0) == 0) address = shown;
        }
        o.currentURL = [NSString stringWithUTF8String:address.c_str()] ?: @"";
        [o.delegate browser:o didChangeURL:o.currentURL];
    }

    void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString& title) override {
        CraBrowser* o = owner_;
        if (!o) return;
        o.currentTitle = NSStringFromCef(title);
        [o.delegate browser:o didChangeTitle:o.currentTitle];
    }

    // Arc's recording indicator ("This tab is using your camera or microphone").
    void OnMediaAccessChange(CefRefPtr<CefBrowser> browser, bool has_video_access, bool has_audio_access) override {
        CraBrowser* o = owner_;
        if (!o) return;
        o.cefMediaAccess = has_video_access || has_audio_access;
        [o updateCapture];
    }

    // Chromium's audible state, which CEF has no callback for: the engine sends it as a
    // "Cra.audible" message (scripts/cef-patches/audible-state.patch). "Cra.activate": an
    // extension asked for this tab to be in front (scripts/cef-patches/extension-tab-activate.patch),
    // or with true the page did (scripts/cef-patches/page-activate.patch).
    bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                  CefProcessId source_process, CefRefPtr<CefProcessMessage> message) override {
        if (source_process == PID_RENDERER && message->GetName() == "Cra.page") {
            HandlePageMessage(browser, message->GetArgumentList()->GetString(0).ToString());
            return true;
        }
        if (source_process != PID_BROWSER) return false;
        CraBrowser* o = owner_;
        if (message->GetName() == "Cra.audible") {
            CefRefPtr<CefListValue> args = message->GetArgumentList();
            // The second argument, whether the media session is controllable, is new in
            // cef-156.0.27-codecs7; an older CEF leaves every sound controllable.
            if (o) o.hasUncontrollableSound = args->GetSize() > 1 && !args->GetBool(1);
            if (o) [o audibleChanged:args->GetBool(0)];
            return true;
        }
        // Camera and microphone use as Chrome's tab recording indicator counts it, which a
        // Chrome-style page's media never reaches OnMediaAccessChange with (Arc's
        // didChangeCameraState / didChangeMicrophoneState; scripts/cef-patches/
        // media-capture-and-session.patch).
        if (message->GetName() == "Cra.capture") {
            CefRefPtr<CefListValue> args = message->GetArgumentList();
            if (o) {
                o.chromeCapture = (args->GetSize() > 0 && args->GetBool(0)) || (args->GetSize() > 1 && args->GetBool(1));
                [o updateCapture];
            }
            return true;
        }
        // The page's translate state, as JSON (scripts/cef-patches/translate-ui.patch).
        if (message->GetName() == "Cra.translate") {
            CefRefPtr<CefListValue> args = message->GetArgumentList();
            NSString* state = args->GetSize() > 0 ? NSStringFromCef(args->GetString(0)) : @"{}";
            if (o && [o.delegate respondsToSelector:@selector(browser:didChangeTranslateState:)])
                [o.delegate browser:o didChangeTranslateState:state];
            return true;
        }
        // Pop-ups Chromium's blocker holds back: ids and URLs (scripts/cef-patches/blocked-popups.patch).
        if (message->GetName() == "Cra.popups") {
            CefRefPtr<CefListValue> args = message->GetArgumentList();
            NSMutableArray<NSNumber*>* ids = [NSMutableArray array];
            NSMutableArray<NSString*>* urls = [NSMutableArray array];
            if (args->GetSize() > 1 && args->GetType(0) == VTYPE_LIST && args->GetType(1) == VTYPE_LIST) {
                CefRefPtr<CefListValue> idList = args->GetList(0), urlList = args->GetList(1);
                for (size_t i = 0; i < idList->GetSize() && i < urlList->GetSize(); i++) {
                    [ids addObject:@(idList->GetInt(i))];
                    [urls addObject:NSStringFromCef(urlList->GetString(i))];
                }
            }
            if (o && [o.delegate respondsToSelector:@selector(browser:didChangeBlockedPopups:urls:)])
                [o.delegate browser:o didChangeBlockedPopups:ids urls:urls];
            return true;
        }
        if (message->GetName() == "Cra.activate") {
            CefRefPtr<CefListValue> args = message->GetArgumentList();
            BOOL byPage = args->GetSize() > 0 && args->GetBool(0);
            if (o && [o.delegate respondsToSelector:@selector(browserRequestsActivation:byPage:)])
                [o.delegate browserRequestsActivation:o byPage:byPage];
            return true;
        }
        return false;
    }

    void OnFaviconURLChange(CefRefPtr<CefBrowser> browser, const std::vector<CefString>& icon_urls) override {
        CraBrowser* o = owner_;
        if (!o || icon_urls.empty()) return;
        // Prefer PNG/ICO-looking URLs over SVG, which CEF can't decode.
        CefString chosen = icon_urls.front();
        for (const auto& u : icon_urls) {
            std::string s = u.ToString();
            if (s.find(".svg") == std::string::npos) { chosen = u; break; }
        }
        std::string chosenStr = chosen.ToString();
        // Skip only an icon that arrived: Chromium drops a download without calling back when the
        // page replaces its frame while loading (YouTube does), and the next change retries it.
        if (chosenStr == favicon_->downloaded) return;
        browser->GetHost()->DownloadImage(chosen, true, 64, false, new FaviconCallback(o, favicon_, chosenStr));
    }

    void OnFullscreenModeChange(CefRefPtr<CefBrowser> browser, bool fullscreen) override {
        if (CraBrowser* o = owner_) [o.delegate browser:o didChangeFullscreen:fullscreen];
    }

    void OnStatusMessage(CefRefPtr<CefBrowser> browser, const CefString& value) override {
        if (CraBrowser* o = owner_) [o.delegate browser:o didChangeStatusMessage:NSStringFromCef(value)];
    }

    // Find ------------------------------------------------------------------

    void OnFindResult(CefRefPtr<CefBrowser> browser, int identifier, int count, const CefRect& selectionRect,
                      int activeMatchOrdinal, bool finalUpdate) override {
        CEF_REQUIRE_UI_THREAD();
        CraBrowser* o = owner_;
        // Capture at native entry. A later dispatch must never borrow a newer query's tag.
        NSUUID* generation = o.findGeneration;
        BOOL quote = o.findQuote;
        if (generation && [o.delegate respondsToSelector:@selector(browser:didFindMatches:activeMatch:generation:quote:identifier:finalUpdate:)])
            [o.delegate browser:o didFindMatches:count activeMatch:activeMatchOrdinal generation:generation
                        quote:quote identifier:identifier finalUpdate:finalUpdate];
    }

    bool OnChromeCommand(CefRefPtr<CefBrowser> browser, int command_id,
                         cef_window_open_disposition_t disposition) override {
        CraFindAction action;
        if (command_id == cef_id_for_command_id_name("IDC_FIND")) action = CraFindActionShow;
        else if (command_id == cef_id_for_command_id_name("IDC_FIND_NEXT")) action = CraFindActionNext;
        else if (command_id == cef_id_for_command_id_name("IDC_FIND_PREVIOUS")) action = CraFindActionPrevious;
        else return false;
        CraBrowser* o = owner_;
        if (![o.delegate respondsToSelector:@selector(browser:requestsFindAction:)]) return false;
        [o.delegate browser:o requestsFindAction:action];
        return true;
    }

    void OnLoadingProgressChange(CefRefPtr<CefBrowser> browser, double progress) override {
        if (CraBrowser* o = owner_) [o.delegate browser:o didChangeProgress:progress];
    }

    // Request -------------------------------------------------------------

    // Content blocking and app links (IO thread). Top-level navigations and downloads always
    // load; navigations always get the handler so app links work with blocking off.
    CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
        CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request, bool is_navigation,
        bool is_download, const CefString& request_initiator, bool& disable_default_handling) override {
        if (is_download) return nullptr;
        if (!is_navigation && !cra_blocker::Enabled().load(std::memory_order_relaxed)) return nullptr;
        return blocker_;
    }

    bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                        bool user_gesture, bool is_redirect) override {
        FinishAgentPermission();
        CraBrowser* o = owner_;
        if (!o || !frame->IsMain()) return false;
        // The boost gallery's and a shared easel's Open in Cra (cra-boost:, cra-easel:) in a same-tab link: Cra asks about the boost
        // itself (BoostInstall) instead of Chrome's "Open Cra?" handing it to whichever Cra macOS picks.
        std::string target = request->GetURL().ToString();
        if (g_appLinkHandler && (target.compare(0, 10, "cra-boost:") == 0 || target.compare(0, 10, "cra-easel:") == 0)) {
            g_appLinkHandler(o, NSStringFromCef(request->GetURL()), user_gesture && !is_redirect);
            return true;
        }
        if (OpensPeek(o, request, user_gesture, is_redirect)) return true;
        // A page Cra shows in another engine (ProtectedMediaSites, WebKit for DRM services):
        // cancelled before the request goes out, so a sign-in's one-time code isn't spent here.
        if ([o.delegate respondsToSelector:@selector(browser:handsOffNavigationToURL:method:)]
            && [o.delegate browser:o handsOffNavigationToURL:NSStringFromCef(request->GetURL())
                            method:NSStringFromCef(request->GetMethod())]) return true;
        // A new page, also one started while the last is still loading: the loading bar waits
        // for its answer again.
        o.navigatingURL = NSStringFromCef(request->GetURL());
        if (!is_redirect) {
            o.navigationStarts += 1;
            SetCommittedLoad(o, NO);
        }
        return false;
    }

    // Arc's ⌥⌘-click opens the link in a Little Window (Settings ▸ Links). Chromium 156 reports a ⌘⌥-click
    // as its split view click (and an older one as a ⌘-click, a background tab) after the click, so the
    // keys are the click's own, as an Option-click's download reads them (#298); the keys held when this
    // callback arrives may already be up, or held for the next click. LittleWindowTrigger decides.
    static bool OpensLittleWindow(CraBrowser* o, const CefString& target_url, WindowOpenDisposition disposition,
                                  bool user_gesture) {
        if (!user_gesture || (disposition != CEF_WOD_NEW_SPLIT_VIEW && disposition != CEF_WOD_NEW_BACKGROUND_TAB)
            || ![o.delegate respondsToSelector:@selector(browser:opensLittleWindowForURL:clickModifiers:clickAge:)]) return false;
        NSEventModifierFlags modifiers = 0;
        NSTimeInterval age = CraLastPressInPage(o, &modifiers);
        if (![o.delegate browser:o opensLittleWindowForURL:NSStringFromCef(target_url)
                  clickModifiers:modifiers clickAge:age]) return false;
        g_lastPressTime = -1;  // one click, one window
        return true;
    }

    bool OpensPeek(CraBrowser* o, CefRefPtr<CefRequest> request, bool user_gesture, bool is_redirect) {
        if (!user_gesture || is_redirect) return false;
        cef_transition_type_t tt = request->GetTransitionType();
        if ((tt & TT_SOURCE_MASK) != TT_LINK || (tt & TT_FORWARD_BACK_FLAG)) return false;
        if (![o.delegate respondsToSelector:@selector(browser:opensPeekForURL:shiftClick:newTab:)]) return false;
        return [o.delegate browser:o opensPeekForURL:NSStringFromCef(request->GetURL()) shiftClick:NO newTab:NO];
    }

    bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& target_url,
                          WindowOpenDisposition target_disposition, bool user_gesture) override {
        CraBrowser* o = owner_;
        if (!o) return false;
        if (OpensLittleWindow(o, target_url, target_disposition, user_gesture)) return true;
        if (OpensSplitPane(o, target_url, target_disposition, user_gesture)) return true;
        // Shift-click (Chrome: a new window).
        if (user_gesture && target_disposition == CEF_WOD_NEW_WINDOW
            && [o.delegate respondsToSelector:@selector(browser:opensPeekForURL:shiftClick:newTab:)]
            && [o.delegate browser:o opensPeekForURL:NSStringFromCef(target_url) shiftClick:YES newTab:NO]) return true;
        BOOL background = (target_disposition == CEF_WOD_NEW_BACKGROUND_TAB);
        [o.delegate browser:o requestsNewTabWithURL:NSStringFromCef(target_url) inBackground:background];
        return true;
    }

    // "Aw, Snap!" and "Page Unresponsive" leave no trace otherwise: Cra ships no crash
    // reporter. One line in chromium.log tells a report of a site that "keeps crashing"
    // apart: crashed, killed, out of memory or hung. Only the host: the log gets shared.
    void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser, TerminationStatus status, int error_code,
                                   const CefString& error_string) override {
        static const char* kStatus[] = {"abnormal termination", "killed", "crashed", "out of memory",
                                        "launch failed", "integrity failure"};
        const char* what = status >= 0 && status < TS_NUM_VALUES ? kStatus[status] : "unknown";
        LOG(ERROR) << "Cra: renderer for " << LogHost(browser) << " ended: " << what << " (code " << error_code
                   << ", " << error_string.ToString() << ")";
        ReportProcessEvent(browser, @"terminated", @(what));
    }

    bool OnRenderProcessUnresponsive(CefRefPtr<CefBrowser> browser,
                                     CefRefPtr<CefUnresponsiveProcessCallback> callback) override {
        LOG(ERROR) << "Cra: renderer for " << LogHost(browser) << " is unresponsive";
        ReportProcessEvent(browser, @"unresponsive", @"");
        return false;  // Chrome's "Page Unresponsive" dialog
    }

    void OnRenderProcessResponsive(CefRefPtr<CefBrowser> browser) override {
        ReportProcessEvent(browser, @"responsive", @"");
    }

    /// To the performance recorder: the host only, and none for incognito or Cra's own pages.
    void ReportProcessEvent(CefRefPtr<CefBrowser> browser, NSString* kind, NSString* detail, const CefString& url = CefString()) {
        void (^handler)(NSString*, NSString*, NSString*) = g_processEventHandler;
        if (!handler) return;
        CraBrowser* o = owner_;
        NSString* site = nil;
        if (o && !o.isIncognito) {
            CefString u = url;
            if (u.empty()) {
                CefRefPtr<CefFrame> frame = browser->GetMainFrame();
                if (frame) u = frame->GetURL();
            }
            CefURLParts parts;
            if (!u.empty() && CefParseURL(u, parts)) {
                std::string scheme = CefString(&parts.scheme).ToString();
                std::string host = CefString(&parts.host).ToString();
                if ((scheme == "http" || scheme == "https") && !host.empty()) site = @(host.c_str());
            }
        }
        handler(kind, detail, site);
    }

    /// The site for chromium.log, which Help ▸ Export Diagnostics sends: never an incognito one
    /// (nor one whose tab is already gone, when that can't be told).
    std::string LogHost(CefRefPtr<CefBrowser> browser, const CefString& url = CefString()) {
        CraBrowser* o = owner_;
        if (!o) return "(closed tab)";
        if (o.isIncognito) return "(incognito)";
        if (!url.empty()) return UrlHost(url);
        CefRefPtr<CefFrame> frame = browser->GetMainFrame();
        return frame ? UrlHost(frame->GetURL()) : "(no page)";
    }

    static std::string UrlHost(const CefString& url) {
        CefURLParts parts;
        if (!CefParseURL(url, parts)) return "(no page)";
        std::string host = CefString(&parts.host).ToString();
        return host.empty() ? CefString(&parts.scheme).ToString() + ":" : host;
    }

    // Context menu --------------------------------------------------------

    // Windowless agents must never open native menus; normal pages use Chromium's menu.
    bool RunContextMenu(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>,
                        CefRefPtr<CefContextMenuParams>, CefRefPtr<CefMenuModel>,
                        CefRefPtr<CefRunContextMenuCallback> callback) override {
        CraBrowser* o = owner_;
        if (g_nextPageMenuCommand >= 0 && !windowless_) {
            int command = g_nextPageMenuCommand;
            g_nextPageMenuCommand = -1;
            NSLog(@"Cra page menu runs command %d", command);
            callback->Continue(command, EVENTFLAG_NONE);
            return true;
        }
        if (!windowless_ && !o.suppressesContextMenu) return false;
        callback->Cancel();
        return true;
    }

    // Chrome-style pages get Chrome's own context menu, shown by Chrome as in Chrome and Arc:
    // extension icons, Look Up, Speech, Services, Writing Tools and AutoFill come with it. A page
    // embedded in Cra's window (EmbeddedPages.swift) got none until
    // cef-patches/context-menu-embedded-view.patch, so Cra drew its own from the model then.
    // Alloy-style pages (Chrome engine off) get CEF's short menu with Cra's few items added.
    void OnBeforeContextMenu(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                             CefRefPtr<CefContextMenuParams> params, CefRefPtr<CefMenuModel> model) override {
        if (browser->GetHost()->GetRuntimeStyle() == CEF_RUNTIME_STYLE_CHROME) MakeArcMenu(params, model);
        else AddAlloyItems(params, model);
    }

    // Arc's page menus are Chrome's with a few changes (Arc 1.172, 6 Nov 2026):
    // - link: Open Link in New Tab, New Window, Split View, Little Arc, Incognito Window (Arc 1.172,
    //   9 Nov 2026). New Tab opens behind the page unless the setting says to switch (LinkMenu, #276).
    // - page: no QR code item; Translate sits with Save As…, Print… and Cast….
    // - selected text: Search <engine> for "…" comes before Copy (not with a link).
    // - image: Capture Image… after Save Image As…, and Search <engine> for Image where Chromium
    //   156 has Google Lens's "Search image with <engine>"; video: no frame search.
    void MakeArcMenu(CefRefPtr<CefContextMenuParams> params, CefRefPtr<CefMenuModel> model) {
        int newTab = model->GetIndexOf(IDC_CONTENT_CONTEXT_OPENLINKNEWTAB);
        if (newTab >= 0) {
            model->RemoveAt(newTab);
            model->InsertItemAt(newTab, kMenuOpenLinkNewTab, g_linkMenuTitle.UTF8String);
        }
        // Arc's order under New Window: Split View, then Little Arc (#276).
        CraBrowser* o = owner_;
        int newWindow = model->GetIndexOf(IDC_CONTENT_CONTEXT_OPENLINKNEWWINDOW);
        if (newWindow >= 0 && [o.delegate respondsToSelector:@selector(browser:requestsSplitPaneWithURL:)])
            model->InsertItemAt(++newWindow, kMenuOpenLinkSplitView, "Open Link in Split View");
        // Little Windows load in the normal profile: none from an incognito page.
        if (newWindow >= 0 && !o.isIncognito) model->InsertItemAt(newWindow + 1, kMenuOpenLinkLittleWindow, "Open Link in Little Window");
        for (int id : {IDC_CONTENT_CONTEXT_GENERATE_QR_CODE, IDC_CONTENT_CONTEXT_OPENLINKINPROFILE,
                       IDC_CONTENT_CONTEXT_OPENLINKSPLITVIEW, IDC_CONTENT_CONTEXT_OPENLINKBOOKMARKAPP,
                       IDC_CONTENT_CONTEXT_SEARCHLENSFORVIDEOFRAME, IDC_CONTENT_CONTEXT_SEARCHWEBFORVIDEOFRAME}) {
            while (model->Remove(id)) {}
        }
        CraTidySeparators(model);  // the QR code item's group is gone: one separator before Translate
        int translate = model->GetIndexOf(IDC_CONTENT_CONTEXT_TRANSLATE);
        int before = translate - 1;
        while (before >= 0 && model->GetTypeAt(before) != MENUITEMTYPE_SEPARATOR && !model->IsVisibleAt(before)) before--;
        if (translate > 0 && before >= 0 && model->GetTypeAt(before) == MENUITEMTYPE_SEPARATOR) model->RemoveAt(before);
        int search = model->GetIndexOf(IDC_CONTENT_CONTEXT_SEARCHWEBFOR), copy = model->GetIndexOf(IDC_CONTENT_CONTEXT_COPY);
        if (params->GetLinkUrl().empty() && !params->IsEditable() && search > copy && copy >= 0) {
            CefString label = model->GetLabelAt(search);
            model->RemoveAt(search);
            model->InsertItemAt(copy, IDC_CONTENT_CONTEXT_SEARCHWEBFOR, label);
        }
        int lens = model->GetIndexOf(IDC_CONTENT_CONTEXT_SEARCHLENSFORIMAGE);
        // "Search Image with Google" → "Search Google for Image", Chrome's own item for it, in
        // Chromium's language (CraCore's PageMenuLabels, #276).
        NSString* imageSearch = lens >= 0 && g_imageSearchTitle ? g_imageSearchTitle(NSStringFromCef(model->GetLabelAt(lens))) : nil;
        if (imageSearch) {
            model->RemoveAt(lens);
            model->InsertItemAt(lens, IDC_CONTENT_CONTEXT_SEARCHWEBFORIMAGE, CefStringFromNS(imageSearch));
        }
        int saveImage = model->GetIndexOf(IDC_CONTENT_CONTEXT_SAVEIMAGEAS);
        if (saveImage >= 0 && params->GetMediaType() == CM_MEDIATYPE_IMAGE &&
            [o.delegate respondsToSelector:@selector(browser:requestsCaptureOfImageAt:)]) {
            model->InsertItemAt(saveImage + 1, kMenuCaptureImage, "Capture Image…");
        }
        CraTidySeparators(model);
    }

    void AddAlloyItems(CefRefPtr<CefContextMenuParams> params, CefRefPtr<CefMenuModel> model) {
        size_t index = 0;
        if (!params->GetLinkUrl().empty()) {
            model->InsertItemAt(index++, kMenuOpenLinkNewTab, g_linkMenuTitle.UTF8String);
            CraBrowser* o = owner_;
            if ([o.delegate respondsToSelector:@selector(browser:requestsSplitPaneWithURL:)])
                model->InsertItemAt(index++, kMenuOpenLinkSplitView, "Open Link in Split View");
            model->InsertItemAt(index++, kMenuCopyLink, ChromiumLabel(IDS_CONTENT_CONTEXT_COPYLINKLOCATION, "Copy Link Address"));
            model->InsertSeparatorAt(index++);
        }
        if ((params->GetTypeFlags() & CM_TYPEFLAG_MEDIA) && !params->GetSourceUrl().empty()) {
            model->InsertItemAt(index++, kMenuOpenImageInNewTab, ChromiumLabel(IDS_CONTENT_CONTEXT_OPENIMAGENEWTAB, "Open Image in New Tab"));
            model->InsertItemAt(index++, kMenuCopyImageURL, ChromiumLabel(IDS_CONTENT_CONTEXT_COPYIMAGELOCATION, "Copy Image Address"));
            model->InsertSeparatorAt(index++);
        }
        if (params->GetMediaType() == CM_MEDIATYPE_VIDEO && (params->GetMediaStateFlags() & CM_MEDIAFLAG_CAN_PICTURE_IN_PICTURE)) {
            bool inPiP = params->GetMediaStateFlags() & CM_MEDIAFLAG_PICTURE_IN_PICTURE;
            model->InsertItemAt(index++, kMenuPictureInPicture, inPiP ? "Exit Picture in Picture" : "Picture in Picture");
            model->InsertSeparatorAt(index++);
        }
        if (model->GetCount() > 0) model->AddSeparator();
        model->AddItem(kMenuInspectElement, ChromiumLabel(IDS_CONTENT_CONTEXT_INSPECTELEMENT, "Inspect"));
    }

    bool OnContextMenuCommand(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                              CefRefPtr<CefContextMenuParams> params, int command_id,
                              EventFlags event_flags) override {
        CraBrowser* o = owner_;
        if (!o) return false;
        switch (command_id) {
            case kMenuOpenLinkNewTab:
                [o.delegate browser:o requestsNewTabWithURL:NSStringFromCef(params->GetLinkUrl())
                       inBackground:g_linkMenuBackground];
                return true;
            case kMenuOpenImageInNewTab:
                [o.delegate browser:o requestsNewTabWithURL:NSStringFromCef(params->GetSourceUrl()) inBackground:NO];
                return true;
            case kMenuOpenLinkSplitView:
                if ([o.delegate respondsToSelector:@selector(browser:requestsSplitPaneWithURL:)])
                    [o.delegate browser:o requestsSplitPaneWithURL:NSStringFromCef(params->GetLinkUrl())];
                return true;
            case kMenuCopyLink:
            case kMenuCopyImageURL: {
                NSString* s = NSStringFromCef(command_id == kMenuCopyLink ? params->GetUnfilteredLinkUrl()
                                                                           : params->GetSourceUrl());
                NSPasteboard* pb = [NSPasteboard generalPasteboard];
                [pb clearContents];
                [pb setString:s forType:NSPasteboardTypeString];
                return true;
            }
            // Chrome's New Window and Incognito Window items would open Chrome windows: Cra's own.
            case IDC_CONTENT_CONTEXT_OPENLINKNEWWINDOW:
            case IDC_CONTENT_CONTEXT_OPENLINKOFFTHERECORD:
            case kMenuOpenLinkLittleWindow: {
                NSString* url = NSStringFromCef(params->GetLinkUrl());
                if (![o.delegate respondsToSelector:@selector(browser:requestsWindowWithURL:kind:)]) {
                    [o.delegate browser:o requestsNewTabWithURL:url inBackground:NO];
                    return true;
                }
                CraLinkWindow kind = command_id == kMenuOpenLinkLittleWindow ? CraLinkWindowLittle
                    : command_id == IDC_CONTENT_CONTEXT_OPENLINKOFFTHERECORD ? CraLinkWindowIncognito : CraLinkWindowNew;
                [o.delegate browser:o requestsWindowWithURL:url kind:kind];
                return true;
            }
            case kMenuCaptureImage:
                if ([o.delegate respondsToSelector:@selector(browser:requestsCaptureOfImageAt:)])
                    [o.delegate browser:o requestsCaptureOfImageAt:NSMakePoint(params->GetXCoord(), params->GetYCoord())];
                return true;
            // View Page Source and View Frame Source: Chrome's own command made a tab of the page itself
            // (or none) in Cra, so both go where ⌥⌘U goes, a view-source: tab in front (#348).
            case IDC_VIEW_SOURCE:
            case IDC_CONTENT_CONTEXT_VIEWFRAMESOURCE:
                if (!g_viewSourceHandler) return false;
                g_viewSourceHandler(o, NSStringFromCef(command_id == IDC_VIEW_SOURCE ? params->GetPageUrl()
                                                                                     : params->GetFrameUrl()));
                return true;
            // Chrome's Inspect: Cra's DevTools (docked in the card, DevToolsToggle) on that element.
            case IDC_CONTENT_CONTEXT_INSPECTELEMENT:
            case kMenuInspectElement:
                [o showDevToolsInspectingPoint:NSMakePoint(params->GetXCoord(), params->GetYCoord())];
                return true;
            case kMenuPictureInPicture:
                [o requestPictureInPictureInFrame:frame automatic:NO x:params->GetXCoord() y:params->GetYCoord()];
                return true;
            default:
                return false;
        }
    }

    // Keyboard ------------------------------------------------------------

    bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser, const CefKeyEvent& event, CefEventHandle os_event,
                       bool* is_keyboard_shortcut) override {
        if (event.type != KEYEVENT_RAWKEYDOWN || !os_event) return false;
        CraBrowser* o = owner_;
        if (!o) return false;
        NSEvent* e = (__bridge NSEvent*)os_event;
        if (e.type != NSEventTypeKeyDown) return false;  // modifier-only presses arrive as flagsChanged
        return [o.delegate browser:o handleKeyEvent:e] ? true : false;
    }

    bool OnKeyEvent(CefRefPtr<CefBrowser> browser, const CefKeyEvent& event, CefEventHandle os_event) override {
        if (event.type != KEYEVENT_RAWKEYDOWN || !os_event) return false;
        CraBrowser* o = owner_;
        if (!o) return false;
        NSEvent* e = (__bridge NSEvent*)os_event;
        if (e.type != NSEventTypeKeyDown) return false;
        return [o.delegate browser:o handleUnhandledKeyEvent:e] ? true : false;
    }

    // Downloads -----------------------------------------------------------

    // Chromium makes an Option-clicked link a download of it; Arc opens it in Split View (#298).
    // The click that asked is the last one in this page, a moment ago.
    bool CanDownload(CefRefPtr<CefBrowser> browser, const CefString& url, const CefString& request_method) override {
        CraBrowser* o = owner_;
        if (!o || ![o.delegate respondsToSelector:@selector(browser:opensSplitForDownloadURL:clickModifiers:clickAge:)])
            return true;
        NSEventModifierFlags modifiers = 0;
        NSTimeInterval age = CraLastPressInPage(o, &modifiers);
        if (![o.delegate browser:o opensSplitForDownloadURL:NSStringFromCef(url)
                  clickModifiers:modifiers clickAge:age]) return true;
        g_lastPressTime = -1;  // one click, one pane
        return false;
    }

    // ⌘⌥-click: Chromium's split view, a pane beside this page as an Option-click opens (#298).
    // After Chromium's call returns: the pane makes a page of its own.
    static bool OpensSplitPane(CraBrowser* o, const CefString& target_url, WindowOpenDisposition disposition,
                               bool user_gesture) {
        if (!user_gesture || disposition != CEF_WOD_NEW_SPLIT_VIEW
            || ![o.delegate respondsToSelector:@selector(browser:requestsSplitPaneWithURL:)]) return false;
        NSString* url = NSStringFromCef(target_url);
        NSString* scheme = [NSURL URLWithString:url].scheme.lowercaseString;
        if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return false;
        __weak CraBrowser* weak = o;
        dispatch_async(dispatch_get_main_queue(), ^{
            CraBrowser* b = weak;
            if (b) [b.delegate browser:b requestsSplitPaneWithURL:url];
        });
        return true;
    }

    bool OnBeforeDownload(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDownloadItem> download_item,
                          const CefString& suggested_name, CefRefPtr<CefBeforeDownloadCallback> callback) override {
        if (windowless_) {
            if (CraBrowser* o = owner_) return [o agentDownloadBefore:download_item callback:callback];
            return true; // Owner closed: never fall through to the user's Downloads folder.
        }
        NSString* name = NSStringFromCef(suggested_name);
        if (name.length == 0) name = @"download";
        // Cra picks the profile's folder, or asks with a save panel; the callback waits for it.
        if (auto handler = g_downloadDestinationHandler) {
            CraBrowser* o = owner_;
            NSString* profile = o && !o.isIncognito ? o.profilePath : nil;
            __block CefRefPtr<CefBeforeDownloadCallback> cb = callback;
            uint32_t downloadID = download_item->GetId();
            handler(profile, name, ^(NSString* path) {
                if (!cb) return;
                if (path.length) cb->Continue(CefStringFromNS(path), false);
                // Dropping the callback unanswered cancels in CEF; the next update makes sure.
                else g_cancelledDownloads.insert(downloadID);
                cb = nullptr;
            });
            return true;
        }
        NSString* dir = [NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory, NSUserDomainMask, YES) firstObject];
        NSString* path = [dir stringByAppendingPathComponent:name];
        NSFileManager* fm = [NSFileManager defaultManager];
        NSString* base = [name stringByDeletingPathExtension];
        NSString* ext = [name pathExtension];
        int n = 1;
        while ([fm fileExistsAtPath:path]) {
            NSString* candidate = ext.length ? [NSString stringWithFormat:@"%@ (%d).%@", base, n, ext]
                                             : [NSString stringWithFormat:@"%@ (%d)", base, n];
            path = [dir stringByAppendingPathComponent:candidate];
            n++;
        }
        callback->Continue(CefStringFromNS(path), false);
        return true;
    }

    void OnDownloadUpdated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDownloadItem> item,
                           CefRefPtr<CefDownloadItemCallback> callback) override {
        CraBrowser* o = owner_;
        if (windowless_) {
            if (o) [o agentDownloadUpdated:item callback:callback];
            else callback->Cancel();
            return;
        }
        // Save-panel cancellations belong to ordinary downloads, never agent transfers.
        if (g_cancelledDownloads.count(item->GetId())) {
            if (item->IsInProgress()) callback->Cancel();
            else g_cancelledDownloads.erase(item->GetId());
            return;
        }
        if (item->IsInProgress()) g_downloadCallbacks[item->GetId()] = callback;
        else g_downloadCallbacks.erase(item->GetId());
        if (!o) return;
        CraDownloadInfo* info = [CraDownloadInfo new];
        info.identifier = item->GetId();
        info.paused = item->IsPaused();
        info.url = NSStringFromCef(item->GetURL());
        info.fullPath = NSStringFromCef(item->GetFullPath());
        info.suggestedName = NSStringFromCef(item->GetSuggestedFileName());
        info.receivedBytes = item->GetReceivedBytes();
        info.totalBytes = item->GetTotalBytes();
        info.percent = item->GetPercentComplete();
        if (item->IsComplete()) info.state = CraDownloadStateComplete;
        else if (item->IsCanceled()) info.state = CraDownloadStateCancelled;
        else if (item->IsInterrupted()) info.state = CraDownloadStateInterrupted;
        else info.state = CraDownloadStateInProgress;
        [o downloadUpdated:info];
    }

    // Focus ---------------------------------------------------------------

    void OnGotFocus(CefRefPtr<CefBrowser> browser) override {
        if (CraBrowser* o = owner_) [o.delegate browserDidReceiveFocus:o];
    }

    // Permissions ---------------------------------------------------------

    bool OnRequestMediaAccessPermission(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                        const CefString& requesting_origin, uint32_t requested_permissions,
                                        CefRefPtr<CefMediaAccessCallback> callback) override {
        CraBrowser* o = owner_;
        if (windowless_) { callback->Continue(CEF_MEDIA_PERMISSION_NONE); return true; }
        if (!o || !o.delegate) return false;
        // Chrome-style pages use Chrome's permission flow: camera and microphone come back
        // through OnShowPermissionPrompt and Chrome remembers the answer per site (answered
        // here, every getUserMedia asked again). Screen sharing goes to Chrome's own picker:
        // tabs, windows or a screen, with "Also share tab audio".
        if (browser->GetHost()->GetRuntimeStyle() == CEF_RUNTIME_STYLE_CHROME) return false;
        NSUInteger kinds = 0;
        if (requested_permissions & (CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE | CEF_MEDIA_PERMISSION_DESKTOP_VIDEO_CAPTURE)) kinds |= 1;
        if (requested_permissions & (CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE | CEF_MEDIA_PERMISSION_DESKTOP_AUDIO_CAPTURE)) kinds |= 2;
        CefRefPtr<CefMediaAccessCallback> cb = callback;
        uint32_t requested = requested_permissions;
        [o.delegate browser:o requestsPermissionForOrigin:NSStringFromCef(requesting_origin) kinds:kinds
                 completion:^(BOOL allowed) {
            cb->Continue(allowed ? requested : CEF_MEDIA_PERMISSION_NONE);
        }];
        return true;
    }

    bool OnShowPermissionPrompt(CefRefPtr<CefBrowser> browser, uint64_t prompt_id,
                                const CefString& requesting_origin, uint32_t requested_permissions,
                                CefRefPtr<CefPermissionPromptCallback> callback) override {
        CraBrowser* o = owner_;
        if (windowless_) {
            // IGNORE alone increments embargo counters in the user's shared profile.
            FinishAgentPermission();
            agent_permission_ = new CraIgnoreAgentPermission(browser->GetHost()->GetRequestContext(), requesting_origin, callback);
            CefPostTask(TID_UI, agent_permission_);
            return true;
        }
        if (!o || !o.delegate) return false;
        // A page's <usermedia> or <permission> element (Meet's "Use microphone and camera")
        // asks again for the requests just allowed, from inside Continue, when macOS has not
        // yet given Cra the camera or microphone: Chrome's own prompt shows a macOS step
        // there. Those requests are decided, so a second answer hits a CHECK in Chromium
        // (#111). Close the step like Chrome's close button; Chrome's media code asks macOS
        // itself when the page opens the device. CEF runs this Continue after we return.
        if (answering_prompt_) {
            callback->Continue(CEF_PERMISSION_RESULT_DISMISS);
            return true;
        }
        CefRefPtr<CefPermissionPromptCallback> cb = callback;
        open_prompts_.insert(prompt_id);
        CefRefPtr<CraClient> me = this;
        [o.delegate browser:o requestsPermissionForOrigin:NSStringFromCef(requesting_origin)
                      kinds:CraPermissionKinds(requested_permissions)
                 completion:^(BOOL allowed) {
            me->open_prompts_.erase(prompt_id);
            answering_prompt_ = true;
            cb->Continue(allowed ? CEF_PERMISSION_RESULT_ACCEPT : CEF_PERMISSION_RESULT_DENY);
            answering_prompt_ = false;
        }];
        return true;
    }

    // Runs for every prompt that ends, Cra's answers included. One Cra hasn't answered was
    // dropped by Chromium: the page navigated or closed, or a newer request took its place.
    // Cra's sheet for it goes, or it stops waiting for its tab (#286).
    void OnDismissPermissionPrompt(CefRefPtr<CefBrowser> browser, uint64_t prompt_id,
                                   cef_permission_request_result_t result) override {
        if (open_prompts_.erase(prompt_id) == 0) return;
        CraBrowser* o = owner_;
        if (o && [o.delegate respondsToSelector:@selector(browserWithdrewPermissionRequest:)])
            [o.delegate browserWithdrewPermissionRequest:o];
    }

private:
    // True while a prompt's answer runs (UI thread only).
    static inline bool answering_prompt_ = false;
    CefRefPtr<CraIgnoreAgentPermission> agent_permission_;
    const bool windowless_;
    // Chrome-style prompts shown to Cra and not yet answered (UI thread only).
    std::set<uint64_t> open_prompts_;
    __weak CraBrowser* owner_;
    // Made without a CraBrowser: Document Picture in Picture's client (owner_ is weak, so it can't say).
    const bool ownerless_;
    bool close_requested_ = false;
    CefRefPtr<FaviconState> favicon_ = new FaviconState();
    CefRefPtr<CefResourceRequestHandler> blocker_;
    IMPLEMENT_REFCOUNTING(CraClient);
};

// MARK: - CraBrowser

// MARK: - Chrome-style hosting (Views). One frameless Chrome window per page; the
// shell attaches it as a child window over the content card.

// Where and how Chromium showed each new page or DevTools window, before Cra attached it:
// cra://debug?pageWindows= (#354). `away` counts the ones shown off every Cra window on screen,
// `animated` the ones macOS animates in and out.
static NSInteger g_pageWindowsShown = 0, g_pageWindowsShownAway = 0, g_pageWindowsShownAnimated = 0;

static void NotePageWindowShown(NSWindow* page) {
    if (!page) return;
    g_pageWindowsShown++;
    if (page.animationBehavior != NSWindowAnimationBehaviorNone) g_pageWindowsShownAnimated++;
    NSPoint centre = NSMakePoint(NSMidX(page.frame), NSMidY(page.frame));
    BOOL anyCraWindow = NO;
    for (NSWindow* w in NSApp.windows) {
        // Not another page's own window, a panel attached to a window, or a stray one made unseeable.
        if (w == page || !w.isVisible || w.parentWindow || w.alphaValue == 0 || [CraCEFRuntime isPageWindow:w]) continue;
        if (NSPointInRect(centre, w.frame)) return;
        anyCraWindow = YES;
    }
    if (anyCraWindow) g_pageWindowsShownAway++;
}

// Chromium makes a page's window in the top left corner of the primary display and would show it
// there. A window shown on a display brings that display to a desktop, so with Cra on a second
// display, each new page pulled the primary one off another app's full-screen Space (#354). The
// app says where it starts instead: on the Cra window in use.
static void PlaceNewPageWindow(CefRefPtr<CefWindow> window) {
    NSWindow* page = ((__bridge NSView*)window->GetWindowHandle()).window;
    if (!page) return;
    NSRect frame = g_pageWindowStartHandler ? g_pageWindowStartHandler(page.frame.size) : NSZeroRect;
    if (!NSIsEmptyRect(frame)) [page setFrame:frame display:NO];
    // Ordered out as soon as it shows (a tab opened behind), a window plays macOS's closing
    // animation, which the window server draws beside the primary display: that switched it too.
    page.animationBehavior = NSWindowAnimationBehaviorNone;
}

class CraDevToolsWindowDelegate : public CefWindowDelegate {
public:
    CraDevToolsWindowDelegate(CraBrowser* owner, CefRefPtr<CefBrowserView> view) : owner_(owner), view_(view) {}
    void OnWindowCreated(CefRefPtr<CefWindow> window) override {
        window->AddChildView(view_);
        PlaceNewPageWindow(window);
        window->Show();
        NSView* v = (__bridge NSView*)window->GetWindowHandle();
        NotePageWindowShown(v.window);
        if (CraBrowser* o = owner_) [o.delegate browser:o didCreateDevToolsView:v];
    }
    bool IsFrameless(CefRefPtr<CefWindow> window) override { return true; }
    bool WithStandardWindowButtons(CefRefPtr<CefWindow> window) override { return false; }
    // Docked, the shell sizes it; a resizable window's edge zone (a few points outside
    // its frame) would swallow drags meant for the frontend's splitter. Undocking makes
    // it resizable again (MainWindowController.detachDevToolsWindow).
    bool CanResize(CefRefPtr<CefWindow> window) override { return false; }
    cef_runtime_style_t GetWindowRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }
    CefRect GetInitialBounds(CefRefPtr<CefWindow> window) override { return CefRect(0, 0, 10, 10); }
private:
    __weak CraBrowser* owner_;
    CefRefPtr<CefBrowserView> view_;
    IMPLEMENT_REFCOUNTING(CraDevToolsWindowDelegate);
};

class CraChromeViewDelegate : public CefBrowserViewDelegate {
public:
    explicit CraChromeViewDelegate(CraBrowser* owner, bool devtools = false) : owner_(owner), devtools_(devtools) {}
    // Pages carry Chrome's toolbar, hidden (CraChromeWindowDelegate): extension popups need
    // its extensions container as their anchor, and Extensions.triggerAction crashes without
    // one. CRA_NO_CHROME_TOOLBAR=1 turns it off (toolbar extension buttons then do nothing).
    ChromeToolbarType GetChromeToolbarType(CefRefPtr<CefBrowserView> browser_view) override {
        return devtools_ || getenv("CRA_NO_CHROME_TOOLBAR") ? CEF_CTT_NONE : CEF_CTT_NORMAL;
    }
    cef_runtime_style_t GetBrowserRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }
    // CEF hides Chrome's web contents background, which makes the first page of each renderer
    // transparent (chromiumembedded/cef#3891): a page with no background of its own showed this
    // view's dark-mode fill (#1F1F1F) until a reload gave it a renderer CEF paints white. The
    // view takes the page's own colour instead; CEF resets it on every theme change.
    void OnThemeChanged(CefRefPtr<CefView> view) override {
        CraBrowser* o = owner_;
        if (!devtools_) view->SetBackgroundColor(o ? o.pageFill : CraCanvasColor());
    }
    CefRefPtr<CefBrowserViewDelegate> GetDelegateForPopupBrowserView(CefRefPtr<CefBrowserView> browser_view,
                                                                     const CefBrowserSettings& settings,
                                                                     CefRefPtr<CefClient> client, bool is_devtools) override {
        if (is_devtools) return new CraChromeViewDelegate(owner_, true);
        CraClient* cc = AsCraClient(client.get());
        return new CraChromeViewDelegate(cc ? cc->owner() : nil);
    }
    bool OnPopupBrowserViewCreated(CefRefPtr<CefBrowserView> browser_view, CefRefPtr<CefBrowserView> popup_browser_view,
                                   bool is_devtools) override {
        if (is_devtools) {
            // Chrome's DevTools for a Chrome-style page: host it in a frameless
            // window of ours; the shell docks it beside the page like before.
            CraBrowser* o = owner_;
            if (!o) return false;
            CefWindow::CreateTopLevelWindow(new CraDevToolsWindowDelegate(o, popup_browser_view));
            return true;
        }
        CefRefPtr<CefBrowser> b = popup_browser_view->GetBrowser();
        CraClient* cc = b ? AsCraClient(b->GetHost()->GetClient().get()) : nullptr;
        if (!cc) CraDevToolsLog(@"popup with a non-page client (url %s): CEF default window", b ? b->GetMainFrame()->GetURL().ToString().c_str() : "");
        CraBrowser* host = cc ? cc->owner() : nil;
        if (!host) return false;
        [host hostPopupBrowserView:popup_browser_view];
        return true;
    }
private:
    __weak CraBrowser* owner_;
    bool devtools_;
    IMPLEMENT_REFCOUNTING(CraChromeViewDelegate);
};

// Chromium brings the app to the front whenever it shows one of its windows
// (NativeWidgetNSWindowBridge::SetVisibilityState, kShowAndActivateWindow), and every page is one:
// the hidden page that reads a Calendar favorite every 5 minutes, a tab opened behind, a popup, a
// tab restored at launch. Cra came to the front over the app in use each time (#274). Whether Cra
// comes forward is the app's to decide (the Dock, a link from another app, a notification's
// page), so while a page window is shown CraApplication refuses Chromium's request.
static int g_showingPageWindow = 0;

class CraChromeWindowDelegate : public CefWindowDelegate {
public:
    CraChromeWindowDelegate(CraBrowser* owner, CefRefPtr<CefBrowserView> view) : owner_(owner), view_(view) {}
    void OnWindowCreated(CefRefPtr<CefWindow> window) override {
        window->AddChildView(view_);
        if (CefRefPtr<CefView> toolbar = view_->GetChromeToolbar()) toolbar->SetVisible(false);
        PlaceNewPageWindow(window);
        g_showingPageWindow++;
        window->Show();
        g_showingPageWindow--;
        NSView* v = (__bridge NSView*)window->GetWindowHandle();
        NotePageWindowShown(v.window);
        if (CraBrowser* o = owner_) [o hostWindowCreated:v.window];
    }
    bool IsFrameless(CefRefPtr<CefWindow> window) override { return true; }
    bool WithStandardWindowButtons(CefRefPtr<CefWindow> window) override { return false; }
    // The shell sizes page windows; a resizable one grabs drags just outside its edge
    // (the DevTools splitter, the sidebar edge) and resizes itself instead.
    bool CanResize(CefRefPtr<CefWindow> window) override { return false; }
    cef_runtime_style_t GetWindowRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }
    CefRect GetInitialBounds(CefRefPtr<CefWindow> window) override { return CefRect(0, 0, 10, 10); }
private:
    __weak CraBrowser* owner_;
    CefRefPtr<CefBrowserView> view_;
    IMPLEMENT_REFCOUNTING(CraChromeWindowDelegate);
};

/// Routes DevTools protocol results back to the completion blocks of
/// -sendDevToolsMethod: (one observer per browser, registered on first use).
class CraDevToolsObserver : public CefDevToolsMessageObserver {
   public:
    __weak CraBrowser* owner;
    void OnDevToolsEvent(CefRefPtr<CefBrowser>, const CefString& method, const void* params, size_t size) override {
        if (method != "Input.dragIntercepted") {
            CraBrowser* o = owner;
            void (^handler)(NSString*, NSString*) = o.devToolsEventHandler;
            if (!handler || size > 262144) return;
            NSString* body = [[NSString alloc] initWithBytes:params length:size encoding:NSUTF8StringEncoding] ?: @"{}";
            handler(NSStringFromCef(method), body);
            return;
        }
        if (size > 65536) { owner.interceptedDragData = @"{\"oversized\":true}"; return; }
        NSData* data = [NSData dataWithBytes:params length:size];
        NSDictionary* payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary* drag = [payload isKindOfClass:NSDictionary.class] ? payload[@"data"] : nil;
        if (![drag isKindOfClass:NSDictionary.class]) return;
        NSData* encoded = [NSJSONSerialization dataWithJSONObject:drag options:0 error:nil];
        owner.interceptedDragData = [[NSString alloc] initWithData:encoded encoding:NSUTF8StringEncoding];
    }
    NSMutableDictionary<NSNumber*, void (^)(NSString*, NSString*)>* pending = [NSMutableDictionary dictionary];
    void OnDevToolsMethodResult(CefRefPtr<CefBrowser>, int message_id, bool success, const void* result,
                                size_t result_size) override {
        NSString* json = [[NSString alloc] initWithBytes:result length:result_size encoding:NSUTF8StringEncoding] ?: @"";
        NSNumber* key = @(message_id);
        // Capture the table, not `this`: the tab can close before this block runs, and
        // CraBrowser's dealloc then frees the observer (read freed memory, crashed 29 Oct).
        NSMutableDictionary<NSNumber*, void (^)(NSString*, NSString*)>* table = pending;
        dispatch_async(dispatch_get_main_queue(), ^{
            void (^done)(NSString*, NSString*) = table[key];
            [table removeObjectForKey:key];
            if (done) success ? done(json, nil) : done(nil, json);
        });
    }
    IMPLEMENT_REFCOUNTING(CraDevToolsObserver);
};

@implementation CraBrowser {
    CefRefPtr<CraDevToolsObserver> _cdpObserver;
    CefRefPtr<CefRegistration> _cdpRegistration;
    int _cdpNextID;
    CefRefPtr<CefBrowser> _devToolsBrowser;
    CefRefPtr<CefBrowser> _browser;
    CefRefPtr<CraClient> _client;
    NSString* _pendingURL;
    /// A side panel page, loaded once the page is marked as one (-adoptBrowser:).
    NSString* _sidePanelURL;
    // The saved back and forward list a new page opens with (#273), until it has gone in.
    NSDictionary<NSString*, id>* _pendingHistory;
    // An address was asked for while the list was going in: a failed restore doesn't load over it.
    BOOL _historySuperseded;
    BOOL _pendingFocus;
    // Muted before Chromium made the browser (a muted tab's page coming back): applied in -adoptBrowser: (#387).
    BOOL _audioMuted;
    BOOL _isPopupHost;
    BOOL _isSpare;
    /// Taken before Chromium had made the page: -adoptBrowser: loads its address.
    BOOL _spareTakenEarly;
    NSMutableSet<NSNumber*>* _activeDownloads;
    BOOL _parked;
    NSUInteger _audibleChanges;
    NSString* _agentDownloadURL;
    NSString* _agentDownloadPath;
    uint32_t _agentDownloadID;
    std::set<uint32_t> _agentFinishedDownloadIDs;
    BOOL _agentDownloadCancelled;
    BOOL _agentDownloadActive;
    void (^_agentDownloadUpdate)(CraDownloadInfo*);
    CefRefPtr<CefDownloadItemCallback> _agentDownloadCallback;
}

- (instancetype)initWithFrame:(NSRect)frame url:(NSString*)url delegate:(id<CraBrowserDelegate>)delegate {
    return [self initWithFrame:frame url:url delegate:delegate incognito:NO];
}

- (instancetype)initWithFrame:(NSRect)frame url:(NSString*)url delegate:(id<CraBrowserDelegate>)delegate incognito:(BOOL)incognito {
    return [self initWithFrame:frame url:url delegate:delegate incognito:incognito profilePath:nil];
}

- (instancetype)initWithFrame:(NSRect)frame url:(NSString*)url delegate:(id<CraBrowserDelegate>)delegate
                    incognito:(BOOL)incognito profilePath:(NSString*)profilePath {
    return [self initWithFrame:frame url:url delegate:delegate incognito:incognito profilePath:profilePath history:nil];
}

- (instancetype)initAgentWithURL:(NSString*)url profilePath:(NSString*)profilePath {
    return [self initWithFrame:NSMakeRect(0, 0, 1280, 800) url:url sidePanelURL:nil history:nil delegate:nil incognito:NO profilePath:profilePath agent:YES];
}

- (instancetype)initWithFrame:(NSRect)frame url:(NSString*)url delegate:(id<CraBrowserDelegate>)delegate
                    incognito:(BOOL)incognito profilePath:(NSString*)profilePath
                      history:(NSDictionary<NSString*, id>*)history {
    return [self initWithFrame:frame url:url sidePanelURL:nil history:history delegate:delegate incognito:incognito profilePath:profilePath agent:NO];
}

/// Set around a spare's init: CEF makes a views-hosted page, window and all, inside it
/// (createNow), so -adoptBrowser: and -hostWindowCreated: run before the init returns.
static BOOL g_makingSpare = NO;

- (instancetype)initSpareWithFrame:(NSRect)frame profilePath:(NSString*)profilePath {
    // No address (CEF then doesn't navigate), as a page that gets a saved history starts.
    g_makingSpare = YES;
    self = [self initWithFrame:frame url:@"" sidePanelURL:nil history:nil delegate:nil incognito:NO profilePath:profilePath agent:NO];
    g_makingSpare = NO;
    return self;
}

- (BOOL)isSpare { return _isSpare; }

- (void)takeSpareWithURL:(NSString*)url history:(NSDictionary<NSString*, id>*)history {
    if (!_isSpare) return;
    _isSpare = NO;
    _currentURL = url;
    _pendingURL = url;
    _pendingHistory = [history[@"history"] isKindOfClass:NSString.class] ? [history copy] : nil;
    if (!_browser) { _spareTakenEarly = YES; return; }
    [self sendDevToolsMethod:@"Cra.setSpare" params:@"{\"spare\":false}" completion:^(NSString*, NSString*) {}];
    [self loadTakenSpare];
}

- (void)loadTakenSpare {
    if (_pendingHistory) [self restorePendingHistory];
    else if (_browser && _pendingURL.length) _browser->GetMainFrame()->LoadURL(CefStringFromNS(_pendingURL));
}

- (instancetype)initWithFrame:(NSRect)frame extensionSidePanelURL:(NSString*)url
                     delegate:(id<CraBrowserDelegate>)delegate profilePath:(NSString*)profilePath {
    // Created with no page (CEF then doesn't navigate), so no script of the panel runs as a tab.
    return [self initWithFrame:frame url:@"" sidePanelURL:url history:nil delegate:delegate incognito:NO profilePath:profilePath agent:NO];
}

- (instancetype)initWithFrame:(NSRect)frame url:(NSString*)url sidePanelURL:(NSString*)sidePanelURL
                      history:(NSDictionary<NSString*, id>*)history
                     delegate:(id<CraBrowserDelegate>)delegate incognito:(BOOL)incognito profilePath:(NSString*)profilePath
                        agent:(BOOL)agent {
    self = [super init];
    if (!self) return nil;
    _pendingHistory = url && !incognito && [history[@"history"] isKindOfClass:NSString.class] ? [history copy] : nil;
    _delegate = delegate;
    _isIncognito = incognito;
    _isAgent = agent;
    _profilePath = incognito ? nil : [profilePath copy];
    _currentURL = sidePanelURL ?: url ?: @"";
    _currentTitle = @"";
    _pendingURL = url;
    _sidePanelURL = [sidePanelURL copy];
    _isPopupHost = (url == nil);
    _isSpare = g_makingSpare;
    _containerView = [[NSView alloc] initWithFrame:frame];
    _containerView.wantsLayer = YES;
    _containerView.autoresizesSubviews = YES;
    _client = new CraClient(self);
    if (!g_allBrowsers) g_allBrowsers = [NSHashTable weakObjectsHashTable];
    [g_allBrowsers addObject:self];
    if (!_isPopupHost) {
        if (g_contextInitialized) {
            [self createNow];
        } else {
            if (!g_pendingCreation) g_pendingCreation = [NSMutableArray array];
            [g_pendingCreation addObject:self];
        }
    }
    return self;
}

- (void)createNow {
    // Closing pages at quit changes the sidebar, and the window's refresh then asked for a
    // page Chromium could no longer make: Cra crashed at quit in CreateBrowserView or
    // CreateTopLevelWindow.
    if (_isClosed || _browser || g_quitting) return;
    if (!_isIncognito && !ProfileReady(_profilePath, self)) return;
    if (_isAgent) {
        CefWindowInfo info;
        info.SetAsWindowless(nullptr);
        CefBrowserSettings settings;
        CraPageSettings(settings);
        settings.windowless_frame_rate = 30;
        CefBrowserHost::CreateBrowser(info, _client, CefStringFromNS(_pendingURL), settings, nullptr, [self requestContext]);
        return;
    }
    if (g_chromeHosting) {
        CefBrowserSettings settings;
        CraPageSettings(settings);
        CefRefPtr<CefBrowserView> view = CefBrowserView::CreateBrowserView(
            _client, CefStringFromNS([self initialURL]), settings, nullptr,
            [self requestContext], new CraChromeViewDelegate(self));
        CefWindow::CreateTopLevelWindow(new CraChromeWindowDelegate(self, view));
        return;
    }
    CefWindowInfo windowInfo;
    NSRect b = _containerView.bounds;
    windowInfo.SetAsChild((__bridge void*)_containerView,
                          CefRect(0, 0, (int)MAX(b.size.width, 1), (int)MAX(b.size.height, 1)));
    if (g_useChromeStyle) windowInfo.runtime_style = CEF_RUNTIME_STYLE_CHROME;
    CefBrowserSettings settings;
    CraPageSettings(settings);
    CefBrowserHost::CreateBrowser(windowInfo, _client, CefStringFromNS([self initialURL]), settings,
                                  nullptr, [self requestContext]);
}

/// What a new page is made with: no address when a saved history goes in first, which CEF
/// makes without navigating at all.
- (NSString*)initialURL {
    return _pendingHistory ? @"" : (_pendingURL ?: @"about:blank");
}

/// The saved list goes in once the page exists, after the document start scripts (the
/// protocol runs messages in order), and loads its current entry (Cra.restoreHistory in
/// freezing-vote.patch). An engine without the method, or a list it can't read, loads the
/// address instead.
- (void)restorePendingHistory {
    NSDictionary* history = _pendingHistory;
    _pendingHistory = nil;
    if (!history) return;
    NSData* body = [NSJSONSerialization dataWithJSONObject:@{@"history": history[@"history"] ?: @"",
                                                             @"index": history[@"index"] ?: @0} options:0 error:nil];
    __weak CraBrowser* weakSelf = self;
    __block BOOL done = NO;
    void (^finish)(NSInteger, NSString*) = ^(NSInteger count, NSString* error) {
        CraBrowser* s = weakSelf;
        if (!s || done) return;
        done = YES;
        if (count <= 0 && s->_browser && !s->_historySuperseded) s->_browser->GetMainFrame()->LoadURL(CefStringFromNS(s->_pendingURL ?: @"about:blank"));
        if ([s.delegate respondsToSelector:@selector(browser:didRestoreHistoryEntries:error:)])
            [s.delegate browser:s didRestoreHistoryEntries:count error:count > 0 ? nil : (error ?: @"nothing restored")];
    };
    [self sendDevToolsMethod:@"Cra.restoreHistory" params:[[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding]
                  completion:^(NSString* result, NSString* error) {
        NSDictionary* reply = result ? [NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        finish([reply isKindOfClass:NSDictionary.class] ? [reply[@"restored"] integerValue] : 0, error);
    }];
    // A CEF without the method never answers (Chromium hands a method it doesn't know to the
    // page's renderer, and a page made without an address has none): the address loads.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        finish(0, @"no answer");
    });
}

- (CefRefPtr<CefRequestContext>)requestContext {
    return _isIncognito ? IncognitoContext() : ProfileContext(_profilePath);
}

- (void)updateCapture {
    BOOL capturing = self.cefMediaAccess || self.chromeCapture;
    if (capturing == self.isCapturingMedia) return;
    self.isCapturingMedia = capturing;
    if ([self.delegate respondsToSelector:@selector(browser:didChangeMediaCapture:)])
        [self.delegate browser:self didChangeMediaCapture:capturing];
}

- (CefRefPtr<CefBrowser>)cefBrowser { return _browser; }
- (CefRefPtr<CefClient>)cefClient { return _client; }

- (void)hostWindowCreated:(NSWindow*)window {
    self.hostWindow = window;
    // A spare's window stays out of sight until a tab takes it (its delegate then places it).
    if (_isSpare) { [window orderOut:nil]; return; }
    [self.delegate browser:self didCreateHostWindow:window];
}

- (void)hostPopupBrowserView:(CefRefPtr<CefBrowserView>)view {
    CefWindow::CreateTopLevelWindow(new CraChromeWindowDelegate(self, view));
}

- (void)adoptBrowser:(CefRefPtr<CefBrowser>)browser {
    _browser = browser;
    if (_isClosed || _closeRequested) { browser->GetHost()->CloseBrowser(true); return; }
    self.isCreated = YES;
    if (_isAgent) {
        browser->GetHost()->WasHidden(false);
        browser->GetHost()->SetFocus(true);
        browser->GetHost()->SetAudioMuted(true);
    }
    // The page agent runs new-document scripts only while its domain is enabled.
    if (g_documentStartParams.count) [self sendDevToolsMethod:@"Page.enable" params:@"{}" completion:^(NSString*, NSString*) {}];
    for (NSString* params in g_documentStartParams)
        [self sendDevToolsMethod:@"Page.addScriptToEvaluateOnNewDocument" params:params
                      completion:^(NSString*, NSString* error) {
                          if (error) NSLog(@"Cra: document start script not installed: %@", error);
                      }];
    if (_sidePanelURL) {
        // DevTools messages run in order, so the document start scripts are in place as well.
        __weak CraBrowser* weakSelf = self;
        void (^load)(NSString*) = ^(NSString* why) {
            CraBrowser* me = weakSelf;
            if (!me || !me->_sidePanelURL) return;
            if (why) NSLog(@"Cra: side panel not marked: %@", why);
            NSString* url = me->_sidePanelURL;
            me->_sidePanelURL = nil;
            if (me->_browser) me->_browser->GetMainFrame()->LoadURL(CefStringFromNS(url));
        };
        [self sendDevToolsMethod:@"Cra.extensionSidePanel" params:@"{}"
                      completion:^(NSString*, NSString* error) { load(error); }];
        // A CEF without the method never answers: Chromium hands a method it doesn't know to the
        // page's renderer, and a browser with no page has none. The panel then loads as a tab.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            load(@"no answer");
        });
    }
    if (_isSpare) {
        // Hidden from extensions until a tab takes it; messages run in order, so before any load.
        [self sendDevToolsMethod:@"Cra.setSpare" params:@"{\"spare\":true}" completion:^(NSString*, NSString*) {}];
    } else if (_spareTakenEarly) {
        _spareTakenEarly = NO;
        if (!_pendingHistory && _pendingURL.length) browser->GetMainFrame()->LoadURL(CefStringFromNS(_pendingURL));
    }
    [self restorePendingHistory];
    if (_pendingFocus) {
        _pendingFocus = NO;
        browser->GetHost()->SetFocus(true);
    }
    if (_audioMuted) browser->GetHost()->SetAudioMuted(true);
}

- (void)keepAudioMuted {
    if (!_audioMuted) return;
    // After the navigation's other observers, SoundContentSettingObserver among them.
    __weak CraBrowser* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        CraBrowser* me = weakSelf;
        if (me && me->_audioMuted && me->_browser && !me->_browser->GetHost()->IsAudioMuted())
            me->_browser->GetHost()->SetAudioMuted(true);
    });
}

- (void)browserClosed {
    _browser = nullptr;
    _agentDownloadCallback = nullptr;
    _agentDownloadUpdate = nil;
    _agentDownloadActive = NO;
    _agentDownloadURL = nil;
    _agentDownloadPath = nil;
    // Closing during asynchronous creation can reach this method again from OnBeforeClose.
    if (_isClosed) return;
    self.isClosed = YES;
    self.closedByPage = !self.closeRequested && !g_quitting;
    [g_allBrowsers removeObject:self];
    if (_parked) {
        // Already reported closed when it was parked. Last: this may release self.
        [g_parkedBrowsers removeObject:self];
        return;
    }
    id<CraBrowserDelegate> d = self.delegate;
    [d browserDidClose:self];
}

- (void)downloadUpdated:(CraDownloadInfo*)download {
    if (!_activeDownloads) _activeDownloads = [NSMutableSet set];
    if (download.state == CraDownloadStateInProgress) [_activeDownloads addObject:@(download.identifier)];
    else [_activeDownloads removeObject:@(download.identifier)];
    [self.delegate browser:self didUpdateDownload:download];
    if (_parked && _activeDownloads.count == 0 && _browser) _browser->GetHost()->CloseBrowser(true);
}

/// Hides the page and reports it closed, but keeps the browser on about:blank until its
/// downloads end: Chromium cancels a download when the browser that started it closes
/// (Chrome keeps it going), and only that browser hears how the download goes.
- (void)park {
    _parked = YES;
    if (!g_parkedBrowsers) g_parkedBrowsers = [NSMutableSet set];
    [g_parkedBrowsers addObject:self];
    [g_allBrowsers removeObject:self];
    _browser->GetHost()->SetAudioMuted(true);
    _browser->GetMainFrame()->LoadURL("about:blank");
    if (NSWindow* host = self.hostWindow) {
        [host.parentWindow removeChildWindow:host];
        [host orderOut:nil];
    }
    [self.delegate browserDidClose:self];
}

- (BOOL)hasDevTools { return _browser ? _browser->GetHost()->HasDevTools() : NO; }
- (NSWindow*)devToolsWindow {
    if (!_devToolsBrowser) return nil;
    return ((__bridge NSView*)_devToolsBrowser->GetHost()->GetWindowHandle()).window;
}

- (void)resumeInitialLoad {
  // The CEF bridge has no initial-load hold; the Chromium engine implements this.
}

- (void)loadURL:(NSString*)url {
    // An address asked for now wins over the saved list still waiting to go in.
    _pendingHistory = nil;
    _historySuperseded = YES;
    if (_sidePanelURL) {
        _sidePanelURL = [url copy];  // still being marked: load this one instead
    } else if (_browser) {
        _browser->GetMainFrame()->LoadURL(CefStringFromNS(url));
    } else {
        _pendingURL = url;
    }
}

- (void)goBack { if (_browser) _browser->GoBack(); }
- (void)goForward { if (_browser) _browser->GoForward(); }
- (void)reload { if (_browser) _browser->Reload(); }

// Chrome keys the setting by the page that opens the pop-up (PopupBlocker's opener URL).
- (BOOL)popupsAllowed {
    if (!_browser) return NO;
    CefRefPtr<CefRequestContext> context = _browser->GetHost()->GetRequestContext();
    CefString url = _browser->GetMainFrame()->GetURL();
    return context && context->GetContentSetting(url, url, CEF_CONTENT_SETTING_TYPE_POPUPS) == CEF_CONTENT_SETTING_VALUE_ALLOW;
}

- (void)setPopupsAllowed:(BOOL)allowed {
    if (!_browser) return;
    CefRefPtr<CefRequestContext> context = _browser->GetHost()->GetRequestContext();
    CefString url = _browser->GetMainFrame()->GetURL();
    if (!context || url.empty()) return;
    context->SetContentSetting(url, url, CEF_CONTENT_SETTING_TYPE_POPUPS,
                               allowed ? CEF_CONTENT_SETTING_VALUE_ALLOW : CEF_CONTENT_SETTING_VALUE_DEFAULT);
}
- (void)reloadIgnoringCache { if (_browser) _browser->ReloadIgnoreCache(); }
- (void)stopLoading { if (_browser) _browser->StopLoad(); }
- (void)exitFullscreen { if (_browser) _browser->GetHost()->ExitFullscreen(true); }
- (BOOL)holdsEscapeKey { return NO; }

- (NSArray<NSDictionary<NSString*, id>*>*)infoBars { return @[]; }  // Chrome draws its own bars in CEF's views
- (void)infoBar:(NSInteger)identifier action:(NSString*)action {}

- (void)setFocused:(BOOL)focused {
    if (_browser) _browser->GetHost()->SetFocus(focused);
    else if (focused) _pendingFocus = YES;
}

- (void)showDevToolsInspectingPoint:(NSPoint)point {
    if (!_browser) return;
    if (self.hostWindow) {
        // Chrome-style: Chrome docks DevTools inside the page window itself.
        BOOL open = _browser->GetHost()->HasDevTools();
        _browser->GetHost()->ShowDevTools(CefWindowInfo(), nullptr, CefBrowserSettings(), CefPoint((int)point.x, (int)point.y));
        // Open DevTools take the action now; new ones when DevToolsClient prepares the frontend.
        if (open && _devToolsBrowser && !_devToolsBrowser->IsLoading()) [self runDevToolsAction];
        return;
    }
    if (_browser->GetHost()->HasDevTools()) {
        _browser->GetHost()->ShowDevTools(CefWindowInfo(), nullptr, CefBrowserSettings(),
                                          CefPoint((int)point.x, (int)point.y));
        // A frontend still loading takes the action when DevToolsClient prepares it.
        if (_devToolsBrowser && !_devToolsBrowser->IsLoading()) [self runDevToolsAction];
        return;
    }
    NSView* host = [self.delegate devToolsHostViewForBrowser:self];
    CefWindowInfo windowInfo;
    NSRect target = NSZeroRect;
    if (host) {
        NSRect b = host.bounds;
        windowInfo.bounds = CefRect(0, 0, (int)MAX(b.size.width, 1), (int)MAX(b.size.height, 1));
        windowInfo.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
        windowInfo.hidden = true;
        CefString(&windowInfo.window_name) = "DevTools";
    } else {
        // No parent view: CEF creates its own top-level DevTools window (what
        // cefclient does on macOS); we resize it once it exists.
        NSWindow* w = _containerView.window;
        NSRect f = w ? w.frame : NSMakeRect(100, 100, 1100, 760);
        CGFloat width = MIN(1100, MAX(700, f.size.width * 0.8));
        CGFloat height = MIN(800, MAX(500, f.size.height * 0.8));
        target = NSMakeRect(NSMidX(f) - width / 2 + 40, NSMidY(f) - height / 2 - 20, width, height);
        CefString(&windowInfo.window_name) = "DevTools";
    }
    CefBrowserSettings settings;
    _browser->GetHost()->ShowDevTools(windowInfo, new DevToolsClient(target, self, host), settings,
                                      CefPoint((int)point.x, (int)point.y));
}

- (void)showDevTools { [self showDevToolsInspectingPoint:NSZeroPoint]; }
- (void)closeDevTools { if (_browser) _browser->GetHost()->CloseDevTools(); }
- (void)applyDevToolsAction {
    // A frontend still loading takes the action when DevToolsClient prepares it.
    if (_devToolsBrowser && !_devToolsBrowser->IsLoading()) [self runDevToolsAction];
}
// The frontend's own API, which Chrome's DevToolsWindow::DoAction calls through DevToolsAPI.
- (void)runDevToolsAction {
    NSString* action = _devToolsAction;
    if (!action || !_devToolsBrowser) return;
    _devToolsAction = nil;
    NSString* call;
    if ([action isEqualToString:@"inspect"]) call = @"enterInspectElementMode()";
    else if ([@[@"console", @"network", @"elements"] containsObject:action]) call = [NSString stringWithFormat:@"showPanel('%@')", action];
    else return;
    CraDevToolsLog(@"frontend %@", call);
    // Hooked frontends run it on loadCompleted (or at once once loaded); one loaded before the
    // hooks went in never reports it, so the call goes out after 3 s regardless.
    NSString* js = [NSString stringWithFormat:@"(function(){var h=window.InspectorFrontendHost,done=false;"
                    "function run(){if(done)return;done=true;var a=window.InspectorFrontendAPI;if(a)a.%@;}"
                    "if(!h||h.__craLoaded){run();return;}(h.__craRun=h.__craRun||[]).push(run);setTimeout(run,3000);})();", call];
    CefRefPtr<CefFrame> f = _devToolsBrowser->GetMainFrame();
    if (f) f->ExecuteJavaScript(CefStringFromNS(js), f->GetURL(), 0);
}

- (void)devToolsBrowserCreated:(CefRefPtr<CefBrowser>)browser { _devToolsBrowser = browser; }
- (void)devToolsBrowserClosed { _devToolsBrowser = nullptr; }
- (void)executeJavaScript:(NSString*)script inDevTools:(BOOL)inDevTools {
    if (!inDevTools) { [self executeJavaScript:script]; return; }
    if (!_devToolsBrowser) return;
    CefRefPtr<CefFrame> f = _devToolsBrowser->GetMainFrame();
    if (f) f->ExecuteJavaScript(CefStringFromNS(script), f->GetURL(), 0);
}

- (CraSSLStatus*)sslStatus {
    if (!_browser) return nil;
    CefRefPtr<CefNavigationEntry> entry = _browser->GetHost()->GetVisibleNavigationEntry();
    CefRefPtr<CefSSLStatus> ssl = entry ? entry->GetSSLStatus() : nullptr;
    if (!ssl) return nil;
    CraSSLStatus* status = [CraSSLStatus new];
    status.secureConnection = ssl->IsSecureConnection();
    status.certStatus = (NSUInteger)ssl->GetCertStatus();
    status.contentStatus = (NSUInteger)ssl->GetContentStatus();
    NSMutableArray<NSData*>* certificates = [NSMutableArray array];
    auto add = [&](CefRefPtr<CefBinaryValue> der) {
        if (!der || !der->GetSize()) return;
        NSMutableData* data = [NSMutableData dataWithLength:der->GetSize()];
        der->GetData(data.mutableBytes, data.length, 0);
        [certificates addObject:data];
    };
    if (CefRefPtr<CefX509Certificate> cert = ssl->GetX509Certificate()) {
        add(cert->GetDEREncoded());
        CefX509Certificate::IssuerChainBinaryList chain;
        cert->GetDEREncodedIssuerChain(chain);
        for (auto& der : chain) add(der);
    }
    status.certificates = certificates;
    return status;
}

- (double)zoomLevel { return _browser ? _browser->GetHost()->GetZoomLevel() : 0; }
- (void)setZoomLevel:(double)level { if (_browser) _browser->GetHost()->SetZoomLevel(level); }
- (BOOL)chromeZoomBubbleShowing { return NO; }

- (void)findText:(NSString*)text forward:(BOOL)forward matchCase:(BOOL)matchCase findNext:(BOOL)findNext
    generation:(NSUUID*)generation quote:(BOOL)quote {
    CEF_REQUIRE_UI_THREAD();
    if (!CefCurrentlyOn(TID_UI)) return;
    if (!_browser) return;
    if (![self.findGeneration isEqual:generation] || self.findQuote != quote) {
        // Pinned CEF's FindTabHelper installs the next session ID synchronously and filters
        // older replies. Stop forces a new engine session even for A→B→A or reopened A.
        self.findGeneration = nil;
        _browser->GetHost()->StopFinding(false);
        self.findQuote = quote;
        self.findGeneration = generation;
    }
    _browser->GetHost()->Find(CefStringFromNS(text), forward, matchCase, findNext);
}
- (void)stopFinding:(BOOL)clearSelection {
    CEF_REQUIRE_UI_THREAD();
    if (!CefCurrentlyOn(TID_UI)) return;
    self.findGeneration = nil;
    if (_browser) _browser->GetHost()->StopFinding(clearSelection);
}
- (void)setBoostTint:(NSString *)tint {}
- (void)setAudioMuted:(BOOL)muted {
    _audioMuted = muted;
    if (_browser) _browser->GetHost()->SetAudioMuted(muted);
}
- (BOOL)isAudioMuted { return _browser && _browser->GetHost()->IsAudioMuted(); }

// Chrome's RecentlyAudibleHelper: quiet only once the page stayed quiet for 2 s, so the
// gap between two tracks doesn't blink the speaker.
// CEF has no media session callback: the sidebar player follows the audible state (#411).
- (BOOL)reportsMediaSession {
    return NO;
}

// Tab sharing lives in Chrome's TabSharingUI, which CEF has no tab strip for: a CEF page is never marked.
- (BOOL)isBeingShared {
    return NO;
}

- (BOOL)canShareInstead {
    return NO;
}

- (BOOL)shareInstead {
    return NO;
}

- (void)audibleChanged:(BOOL)audible {
    NSUInteger change = ++_audibleChanges;
    if ([self.delegate respondsToSelector:@selector(browser:didChangeSoundPlaying:)])
        [self.delegate browser:self didChangeSoundPlaying:audible];
    if (audible) { [self updateAudible:YES]; return; }
    __weak CraBrowser* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        CraBrowser* s = weakSelf;
        if (s && s->_audibleChanges == change) [s updateAudible:NO];
    });
}

- (void)updateAudible:(BOOL)audible {
    if (audible == self.isAudible) return;
    self.isAudible = audible;
    if ([self.delegate respondsToSelector:@selector(browser:didChangeAudible:)])
        [self.delegate browser:self didChangeAudible:audible];
}

// MARK: Picture in Picture
//
// Chromium only lets a page enter Picture in Picture while it holds a user
// activation, which clicks in Cra's own UI never give the page. Cra therefore
// sends the page a harmless key (F19: no page or Chromium shortcut listens to
// it), which the renderer counts as an interaction, and the frame runs the
// request once `navigator.userActivation` reports active. The key goes only to
// a page that may have a video to show: one making sound when its tab is left,
// or one whose frame reports a video ("pip:want"). The activation also lets
// the page open pop-ups for a few seconds (#357). `x`/`y` (view DIPs,
// -1 for none) pick the video under a context-menu click; otherwise the
// playing, largest video wins. Automatic requests (leaving the tab) take only
// an audible, playing video of some size: muted ones are hover previews
// (YouTube's thumbnails play muted on hover) or GIF-like loops.
static NSString* PictureInPictureScript(BOOL automatic, int x, int y) {
    return [NSString stringWithFormat:
        @"(function(send){var auto=%d,x=%d,y=%d;try{"
        "if(document.pictureInPictureElement){if(!auto){document.exitPictureInPicture().catch(function(){});}return;}"
        "var area=function(v){var r=v.getBoundingClientRect();return r.width*r.height;};"
        "var c=Array.prototype.slice.call(document.querySelectorAll('video')).filter(function(v){return !v.disablePictureInPicture&&v.readyState>=1&&v.videoWidth>0;});"
        "if(auto){c=c.filter(function(v){return !v.paused&&!v.ended&&!v.muted&&v.volume>0&&area(v)>=20000;});}"
        "if(!c.length){send('pip:none');return;}"
        "var v=null;"
        "if(x>=0){v=c.filter(function(e){var r=e.getBoundingClientRect();return x>=r.left&&x<=r.right&&y>=r.top&&y<=r.bottom;}).sort(function(a,b){return area(a)-area(b);})[0]||null;}"
        "if(!v){c.sort(function(a,b){return ((b.paused?0:1)-(a.paused?0:1))||(area(b)-area(a));});v=c[0];}"
        "var go=function(){v.requestPictureInPicture().then(function(){send('pip:ok');}).catch(function(e){send('pip:err '+e.name+': '+e.message);});};"
        "send('pip:want');"
        "var n=0;var t=setInterval(function(){if((navigator.userActivation&&navigator.userActivation.isActive)||++n>20){clearInterval(t);go();}},50);"
        "}catch(e){send('pip:err '+e);}})", automatic ? 1 : 0, x, y];
}

// Chromium's own NSView for the page (RenderWidgetHostViewCocoa), the one
// AppKit hands real key presses to. CefBrowserHost::SendKeyEvent does not
// reach the page in Chrome-style hosting, so the nudge goes straight to it.
static NSView* FindRenderWidgetHostView(NSView* root) {
    if (!root) return nil;
    if ([NSStringFromClass([root class]) hasPrefix:@"RenderWidgetHostViewCocoa"]) return root;
    for (NSView* v in root.subviews) {
        if (NSView* found = FindRenderWidgetHostView(v)) return found;
    }
    return nil;
}

- (void)nudgeUserActivation {
    if (!_browser) return;
    NSView* root = self.hostWindow ? self.hostWindow.contentView : _containerView;
    NSView* target = FindRenderWidgetHostView(root);
    if (target) {
        NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;
        NSInteger win = target.window.windowNumber;
        NSEvent* down = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:now
                                      windowNumber:win context:nil characters:@"\uF716" charactersIgnoringModifiers:@"\uF716"
                                         isARepeat:NO keyCode:0x50];
        NSEvent* up = [NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint modifierFlags:0 timestamp:now + 0.01
                                    windowNumber:win context:nil characters:@"\uF716" charactersIgnoringModifiers:@"\uF716"
                                       isARepeat:NO keyCode:0x50];
        [target keyDown:down];
        [target keyUp:up];
        return;
    }
    CefKeyEvent key;
    key.windows_key_code = 0x82;  // VK_F19
    key.native_key_code = 0x50;   // kVK_F19
    key.modifiers = 0;
    key.character = 0xF716;
    key.unmodified_character = 0xF716;
    key.is_system_key = 0;
    key.type = KEYEVENT_RAWKEYDOWN;
    _browser->GetHost()->SendKeyEvent(key);
    key.type = KEYEVENT_KEYUP;
    _browser->GetHost()->SendKeyEvent(key);
}

- (void)requestPictureInPictureInFrame:(CefRefPtr<CefFrame>)frame automatic:(BOOL)automatic x:(int)x y:(int)y {
    if (!_browser) return;
    if (self.isInPictureInPicture) {
        if (!automatic) [self exitPictureInPicture];
        return;
    }
    // Leaving a tab takes only a video that plays aloud, so the key press goes at once to a page
    // making sound, while it is still on screen to get it. Any other page gets it only when one
    // of its frames reports a video to show ("pip:want", HandlePageMessage): the activation also
    // lets a page open pop-ups for a few seconds, and leaving any tab handed one out (#357).
    if (automatic && self.isAudible) [self nudgeUserActivation];
    double zoom = pow(1.2, _browser->GetHost()->GetZoomLevel());  // view DIPs → CSS px
    NSString* hit = PictureInPictureScript(automatic, x < 0 ? -1 : (int)(x / zoom), y < 0 ? -1 : (int)(y / zoom));
    NSString* any = PictureInPictureScript(automatic, -1, -1);
    if (frame) {
        // Click coordinates are relative to the top-level view, so only the main frame can hit-test.
        RunPageScript(frame, "", CefStringFromNS(frame->IsMain() ? hit : any));
        return;
    }
    // Every frame looks for a video: embedded players live in iframes.
    std::vector<CefString> ids;
    _browser->GetFrameIdentifiers(ids);
    for (const auto& id : ids) RunPageScript(_browser->GetFrameByIdentifier(id), "", CefStringFromNS(any));
}

- (void)requestPictureInPictureAutomatic:(BOOL)automatic {
    [self requestPictureInPictureInFrame:nullptr automatic:automatic x:-1 y:-1];
}

- (void)skipPictureInPictureBy:(double)seconds {
    if (!_browser) return;
    NSString* js = [NSString stringWithFormat:@"(function(){var v=document.pictureInPictureElement;if(!v)return;"
                    "var t=v.currentTime+(%f);if(isFinite(v.duration))t=Math.min(t,v.duration);v.currentTime=Math.max(0,t);})();", seconds];
    std::vector<CefString> ids;
    _browser->GetFrameIdentifiers(ids);
    for (const auto& id : ids) {
        CefRefPtr<CefFrame> f = _browser->GetFrameByIdentifier(id);
        if (f && f->IsValid()) f->ExecuteJavaScript(CefStringFromNS(js), f->GetURL(), 0);
    }
}

- (void)seekPictureInPictureTo:(double)seconds {
    if (!_browser) return;
    NSString* js = [NSString stringWithFormat:@"(function(){var v=document.pictureInPictureElement;if(!v||!isFinite(v.duration))return;"
                    "v.currentTime=Math.max(0,Math.min(%f,v.duration));})();", seconds];
    std::vector<CefString> ids;
    _browser->GetFrameIdentifiers(ids);
    for (const auto& id : ids) {
        CefRefPtr<CefFrame> f = _browser->GetFrameByIdentifier(id);
        if (f && f->IsValid()) f->ExecuteJavaScript(CefStringFromNS(js), f->GetURL(), 0);
    }
}

- (void)togglePictureInPicturePlayback {
    if (!_browser) return;
    std::vector<CefString> ids;
    _browser->GetFrameIdentifiers(ids);
    for (const auto& id : ids) {
        CefRefPtr<CefFrame> f = _browser->GetFrameByIdentifier(id);
        if (f && f->IsValid()) {
            f->ExecuteJavaScript("(function(){var v=document.pictureInPictureElement;if(!v)return;"
                                 "if(v.paused||v.ended){v.play().catch(function(){});}else{v.pause();}})();", f->GetURL(), 0);
        }
    }
}

- (void)exitPictureInPicture { [self exitPictureInPicturePausing:NO]; }
- (void)closePictureInPicture { [self exitPictureInPicturePausing:YES]; }

- (void)exitPictureInPicturePausing:(BOOL)pause {
    if (!_browser) return;
    CefString js = pause ? "(function(){var v=document.pictureInPictureElement;if(!v)return;v.pause();"
                           "document.exitPictureInPicture().catch(function(){});})();"
                         : "if(document.pictureInPictureElement){document.exitPictureInPicture().catch(function(){});}";
    std::vector<CefString> ids;
    _browser->GetFrameIdentifiers(ids);
    for (const auto& id : ids) {
        CefRefPtr<CefFrame> f = _browser->GetFrameByIdentifier(id);
        if (f && f->IsValid()) f->ExecuteJavaScript(js, f->GetURL(), 0);
    }
}
- (void)print { if (_browser) _browser->GetHost()->Print(); }
// Extension shortcuts' own commands are the engine's (#701); CEF builds don't deliver them.
- (BOOL)runExtensionCommand:(NSString*)command extension:(NSString*)extensionID { return NO; }
- (NSArray<NSDictionary<NSString*, id>*>*)extensionActionMenuItems:(NSString*)extensionID { return @[]; }
- (BOOL)runExtensionMenuItem:(NSString*)itemID extension:(NSString*)extensionID { return NO; }
- (NSDictionary<NSString*, id>*)extensionSiteAccess:(NSString*)extensionID { return nil; }
- (BOOL)setExtensionSiteAccess:(NSString*)access extension:(NSString*)extensionID { return NO; }
- (BOOL)uninstallExtension:(NSString*)extensionID { return NO; }
- (void)prepareAppInstall:(void (^)(NSDictionary<NSString*, id>*))completion {
  completion(nil);
}
- (void)finishAppInstallNamed:(NSString*)name completion:(void (^)(NSString*))completion {
  completion(nil);
}
- (void)allowAppLinkScheme:(NSString*)scheme fromOrigin:(NSString*)origin {}
- (BOOL)runChromeCommand:(NSString*)name {
    if (!_browser) return NO;
    int command = cef_id_for_command_id_name(name.UTF8String);
    if (command <= 0 || !_browser->GetHost()->CanExecuteChromeCommand(command)) return NO;
    _browser->GetHost()->ExecuteChromeCommand(command, CEF_WOD_CURRENT_TAB);
    return YES;
}
- (void)executeJavaScript:(NSString*)script {
    if (_browser) _browser->GetMainFrame()->ExecuteJavaScript(CefStringFromNS(script), _browser->GetMainFrame()->GetURL(), 0);
}
- (cef_color_t)pageFill { return _pageBackgroundColor ?: CraCanvasColor(); }
+ (NSColor*)pageCanvasColor { return PagesAreDark() ? NSColor.blackColor : NSColor.whiteColor; }
- (void)probeBackgroundColor {
    if (_browser) RunPageScript(_browser->GetMainFrame(), "bg", kBackgroundProbe);
}

// Scenarios disconnect the host on the Chromium engine only.
- (void)disconnectDevToolsHost:(void (^)(NSString*))completion {
  completion(@"not on CEF");
}

- (void)sendDevToolsMethod:(NSString*)method params:(NSString*)params
                completion:(void (^)(NSString* _Nullable, NSString* _Nullable))completion {
    if (!_browser) { completion(nil, @"no browser"); return; }
    if (!_cdpObserver) {
        _cdpObserver = new CraDevToolsObserver();
        _cdpObserver->owner = self;
        _cdpRegistration = _browser->GetHost()->AddDevToolsMessageObserver(_cdpObserver);
    }
    int messageID = ++_cdpNextID + 100000;  // clear of ids Chromium's own clients use
    _cdpObserver->pending[@(messageID)] = [completion copy];
    // Method names are plain identifiers ("Domain.method"), so no escaping is needed.
    NSString* message = [NSString stringWithFormat:@"{\"id\":%d,\"method\":\"%@\",\"params\":%@}", messageID, method,
                         params.length ? params : @"{}"];
    NSData* data = [message dataUsingEncoding:NSUTF8StringEncoding];
    if (!_browser->GetHost()->SendDevToolsMessage(data.bytes, data.length)) {
        [_cdpObserver->pending removeObjectForKey:@(messageID)];
        completion(nil, @"SendDevToolsMessage failed");
    }
}
// The isolated world the document start script made: the main frame's id, then that world's
// execution context (createIsolatedWorld returns the existing world of that name), then evaluate.
- (void)evaluateInIsolatedWorld:(NSString*)world params:(NSString*)params
                     completion:(void (^)(NSString* _Nullable, NSString* _Nullable))completion {
    [self evaluateInIsolatedWorld:world params:params ifCurrent:^BOOL { return YES; } completion:completion];
}

- (void)evaluateInIsolatedWorld:(NSString*)world params:(NSString*)params ifCurrent:(BOOL (^)(void))ifCurrent
                     completion:(void (^)(NSString* _Nullable, NSString* _Nullable))completion {
    CEF_REQUIRE_UI_THREAD();
    if (!CefCurrentlyOn(TID_UI) || !ifCurrent()) { completion(nil, @"retired evaluation"); return; }
    __weak CraBrowser* weakSelf = self;
    id (^parse)(NSString*) = ^id(NSString* json) {
        return json ? [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    };
    [self sendDevToolsMethod:@"Page.getFrameTree" params:@"{}" completion:^(NSString* tree, NSString* error) {
        NSString* frameID = [parse(tree) valueForKeyPath:@"frameTree.frame.id"];
        CraBrowser* s = weakSelf;
        if (!s || !ifCurrent()) { completion(nil, @"retired evaluation"); return; }
        if (![frameID isKindOfClass:NSString.class]) { completion(nil, error ?: @"no frame"); return; }
        NSData* body = [NSJSONSerialization dataWithJSONObject:@{@"frameId": frameID, @"worldName": world} options:0 error:nil];
        [s sendDevToolsMethod:@"Page.createIsolatedWorld" params:[[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding]
                   completion:^(NSString* made, NSString* error) {
            NSNumber* context = [parse(made) valueForKey:@"executionContextId"];
            NSMutableDictionary* evaluate = [parse(params) mutableCopy];
            CraBrowser* s = weakSelf;
            if (!s || !ifCurrent()) { completion(nil, @"retired evaluation"); return; }
            if (![context isKindOfClass:NSNumber.class] || ![evaluate isKindOfClass:NSMutableDictionary.class]) {
                completion(nil, error ?: @"no isolated world");
                return;
            }
            evaluate[@"contextId"] = context;
            NSData* json = [NSJSONSerialization dataWithJSONObject:evaluate options:0 error:nil];
            if (!ifCurrent()) { completion(nil, @"retired evaluation"); return; }
            [s sendDevToolsMethod:@"Runtime.evaluate" params:[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]
                       completion:completion];
        }];
    }];
}


- (BOOL)startAgentDownload:(NSString*)url path:(NSString*)path update:(void (^)(CraDownloadInfo*))update {
    if (!_isAgent || !_browser || _isClosed || _agentDownloadActive) return NO;
    CefURLParts parts;
    if (!CefParseURL(CefStringFromNS(url), parts)) return NO;
    _agentDownloadActive = YES;
    _agentDownloadURL = NSStringFromCef(CefString(&parts.spec)); _agentDownloadPath = [path copy];
    if (_agentDownloadID) _agentFinishedDownloadIDs.insert(_agentDownloadID);
    _agentDownloadID = 0; _agentDownloadCancelled = NO; _agentDownloadCallback = nullptr;
    _agentDownloadUpdate = [update copy];
    _browser->GetHost()->StartDownload(CefStringFromNS(_agentDownloadURL));
    return YES;
}

- (BOOL)agentDownloadReady { return !_agentDownloadActive; }

- (void)cancelAgentDownload {
    if (_isClosed) return;
    _agentDownloadCancelled = YES;
    if (_agentDownloadCallback) _agentDownloadCallback->Cancel();
    _agentDownloadCallback = nullptr;
}

- (BOOL)agentDownloadBefore:(CefRefPtr<CefDownloadItem>)item callback:(CefRefPtr<CefBeforeDownloadCallback>)callback {
    if (!_agentFinishedDownloadIDs.count(item->GetId()) && !_agentDownloadCancelled && _agentDownloadURL &&
        [_agentDownloadURL isEqualToString:NSStringFromCef(item->GetOriginalUrl())] &&
        (!_agentDownloadID || _agentDownloadID == item->GetId())) {
        _agentDownloadID = item->GetId();
        callback->Continue(CefStringFromNS(_agentDownloadPath), false);
    }
    // Not continuing cancels unsolicited or already-cancelled agent downloads.
    return true;
}

- (void)agentDownloadUpdated:(CefRefPtr<CefDownloadItem>)item callback:(CefRefPtr<CefDownloadItemCallback>)callback {
    if (_agentFinishedDownloadIDs.count(item->GetId())) { if (item->IsInProgress()) callback->Cancel(); return; }
    if (!_agentDownloadURL || ![_agentDownloadURL isEqualToString:NSStringFromCef(item->GetOriginalUrl())] ||
        (_agentDownloadID && _agentDownloadID != item->GetId())) { callback->Cancel(); return; }
    _agentDownloadID = item->GetId();
    if (_agentDownloadCancelled || item->GetReceivedBytes() > 64 * 1024 * 1024 || item->GetTotalBytes() > 64 * 1024 * 1024) {
        _agentDownloadCancelled = YES;
        callback->Cancel();
    }
    _agentDownloadCallback = callback;
    CraDownloadInfo* info = [CraDownloadInfo new];
    info.identifier = item->GetId(); info.url = NSStringFromCef(item->GetURL());
    info.fullPath = NSStringFromCef(item->GetFullPath()); info.suggestedName = NSStringFromCef(item->GetSuggestedFileName());
    info.receivedBytes = item->GetReceivedBytes(); info.totalBytes = item->GetTotalBytes(); info.percent = item->GetPercentComplete();
    if (item->IsComplete() && !_agentDownloadCancelled) info.state = CraDownloadStateComplete;
    else if (item->IsCanceled() || _agentDownloadCancelled) info.state = CraDownloadStateCancelled;
    else if (item->IsInterrupted()) info.state = CraDownloadStateInterrupted;
    else info.state = CraDownloadStateInProgress;
    if (_agentDownloadUpdate) _agentDownloadUpdate(info);
    if (info.state != CraDownloadStateInProgress) { _agentDownloadActive = NO; _agentDownloadCallback = nullptr; _agentDownloadUpdate = nil; }
}

- (void)notifyMoveOrResizeStarted { if (_browser) _browser->GetHost()->NotifyMoveOrResizeStarted(); }

- (void)close {
    if (_isAgent) {
        if (_client) _client->FinishAgentPermission();
        [self cancelAgentDownload];
        for (NSMutableArray* waiting in g_waitingForProfile.allValues) [waiting removeObject:self];
    }
    if (_isClosed || _parked) return;
    self.closeRequested = YES;
    if (CraClient* c = _browser ? AsCraClient(_browser->GetHost()->GetClient().get()) : nullptr) c->SetCloseRequested();
    if (_browser && _activeDownloads.count && !g_quitting) {
        [self park];
    } else if (_browser) {
        _browser->GetHost()->CloseBrowser(true);
    } else {
        // Never created; drop it from the pending list and report closed.
        [g_pendingCreation removeObject:self];
        [self browserClosed];
    }
}

@end

// MARK: - Runtime

// MARK: - Chrome-style spike (extensions need Chrome style; on macOS that means a Views window)

static void (^g_spikeWindowHandler)(NSWindow*) = nil;

class SpikeBrowserViewDelegate : public CefBrowserViewDelegate {
public:
    ChromeToolbarType GetChromeToolbarType(CefRefPtr<CefBrowserView> browser_view) override { return CEF_CTT_NONE; }
    cef_runtime_style_t GetBrowserRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }
    IMPLEMENT_REFCOUNTING(SpikeBrowserViewDelegate);
};

class SpikeWindowDelegate : public CefWindowDelegate {
public:
    explicit SpikeWindowDelegate(CefRefPtr<CefBrowserView> view) : view_(view) {}
    void OnWindowCreated(CefRefPtr<CefWindow> window) override {
        window->AddChildView(view_);
        window->Show();
        NSView* v = (__bridge NSView*)window->GetWindowHandle();
        if (g_spikeWindowHandler && v.window) g_spikeWindowHandler(v.window);
    }
    bool IsFrameless(CefRefPtr<CefWindow> window) override { return true; }
    bool WithStandardWindowButtons(CefRefPtr<CefWindow> window) override { return false; }
    cef_runtime_style_t GetWindowRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }
    CefRect GetInitialBounds(CefRefPtr<CefWindow> window) override { return CefRect(300, 200, 900, 640); }
private:
    CefRefPtr<CefBrowserView> view_;
    IMPLEMENT_REFCOUNTING(SpikeWindowDelegate);
};

// Chrome's crash recovery: when the previous run did not quit cleanly (killed,
// crashed), the profile is left with profile.exit_type = "Crashed" and the
// Chrome runtime restores the last session (Default/Sessions) into a stock
// Chrome window (title bar, location bar) the moment the first browser is
// created. Cra restores its own tabs, so the saved session is dropped and the
// profile marked clean before Chromium reads it.
static void MarkProfileExitedCleanly(NSString* profileDir) {
    NSString* sessions = [profileDir stringByAppendingPathComponent:@"Sessions"];
    [[NSFileManager defaultManager] removeItemAtPath:sessions error:nil];
    NSString* prefs = [profileDir stringByAppendingPathComponent:@"Preferences"];
    NSData* data = [NSData dataWithContentsOfFile:prefs];
    if (!data) return;
    NSError* error = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:&error];
    if (![root isKindOfClass:[NSMutableDictionary class]]) return;
    NSMutableDictionary* profile = root[@"profile"];
    if (![profile isKindOfClass:[NSMutableDictionary class]]) return;
    if ([profile[@"exit_type"] isEqual:@"Normal"] && [profile[@"exited_cleanly"] boolValue]) return;
    profile[@"exit_type"] = @"Normal";
    profile[@"exited_cleanly"] = @YES;
    NSData* out = [NSJSONSerialization dataWithJSONObject:root options:0 error:&error];
    if (out) [out writeToFile:prefs atomically:YES];
}

@implementation CraCEFRuntime

+ (void)setChromeHosting:(BOOL)enabled { g_chromeHosting = enabled; }
+ (void)setLinkMenuTitle:(NSString*)title opensInBackground:(BOOL)background {
    g_linkMenuTitle = [title copy];
    g_linkMenuBackground = background;
}
+ (nullable NSString*)chromiumString:(CraChromiumString)string {
    int ids = string == CraChromiumStringOpenLinkInNewTab ? IDS_CONTENT_CONTEXT_OPENLINKNEWTAB
        : string == CraChromiumStringSearchLensForImage ? IDS_CONTENT_CONTEXT_SEARCHLENSFORIMAGE
        : IDS_CONTENT_CONTEXT_SEARCHWEBFORIMAGE;
    std::string label = ChromiumLabel(ids, "");
    return label.empty() ? nil : @(label.c_str());
}
+ (void)setImageSearchTitle:(NSString* _Nullable (^)(NSString*))block { g_imageSearchTitle = [block copy]; }
+ (void)setDocumentStartScript:(NSString*)script isolatedScript:(NSString*)isolatedScript world:(NSString*)world {
    NSMutableArray<NSString*>* all = [NSMutableArray array];
    for (NSDictionary* params in @[@{@"source": script ?: @"", @"runImmediately": @YES},
                                   @{@"source": isolatedScript ?: @"", @"worldName": world ?: @"", @"runImmediately": @YES}]) {
        if (![params[@"source"] length]) continue;
        NSData* json = [NSJSONSerialization dataWithJSONObject:params options:0 error:nil];
        if (json) [all addObject:[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]];
    }
    g_documentStartParams = all;
}
+ (BOOL)chromeHosting { return g_chromeHosting; }
+ (BOOL)supportsSparePages { return g_chromeHosting; }

// CEF uses the native domain filter.
+ (void)setBundledNetworkRulesExpected:(BOOL)expected {}
+ (void)synchronizeBundledNetworkFilter {}
+ (void)setContentBlockingEnabled:(BOOL)enabled { cra_blocker::Enabled().store(enabled); }
+ (BOOL)contentBlockingEnabled { return cra_blocker::Enabled().load(); }

/// Only contexts that finished loading take preferences (an uninitialised one is fatal);
/// the rest get it from ApplyProfilePreferences when they load. Every settings write calls
/// this, so an unchanged value does nothing. Once quitting starts the global context goes
/// away (GetGlobalContext returns null, #36); the setting is applied again at the next start.
+ (void)setWebsiteAppearance:(NSInteger)mode {
    if (mode == g_websiteAppearance) return;
    g_websiteAppearance = mode;
    if (!g_contextInitialized || g_quitting) return;
    ApplyWebsiteAppearance(CefRequestContext::GetGlobalContext());
    for (auto& [path, context] : g_profileContexts) {
        if ([g_readyProfiles containsObject:@(path.c_str())]) ApplyWebsiteAppearance(context);
    }
    if (g_incognitoContext && g_incognitoReady) ApplyWebsiteAppearance(g_incognitoContext);
}
+ (NSInteger)websiteAppearance { return g_websiteAppearance; }
// CEF's request-context preference is Cra's alone; only Cra's engine reports chrome://settings's Mode.
+ (void)setWebsiteAppearanceChangeHandler:(void (^)(NSInteger))handler {}
+ (void)setHttpsOnlyModeEnabled:(BOOL)enabled {
    if (enabled == g_httpsOnly) return;
    g_httpsOnly = enabled;
    if (!g_contextInitialized || g_quitting) return;
    ApplyHttpsOnly(CefRequestContext::GetGlobalContext());
    for (auto& [path, context] : g_profileContexts) {
        if ([g_readyProfiles containsObject:@(path.c_str())]) ApplyHttpsOnly(context);
    }
    if (g_incognitoContext && g_incognitoReady) ApplyHttpsOnly(g_incognitoContext);
}
+ (void)setFingerprintingProtectionEnabled:(BOOL)enabled {
    if (enabled == g_fingerprintingProtection) return;
    g_fingerprintingProtection = enabled;
    if (!g_contextInitialized || g_quitting) return;
    ApplyFingerprintingProtection(CefRequestContext::GetGlobalContext());
    for (auto& [path, context] : g_profileContexts) {
        if ([g_readyProfiles containsObject:@(path.c_str())]) ApplyFingerprintingProtection(context);
    }
    if (g_incognitoContext && g_incognitoReady) ApplyFingerprintingProtection(g_incognitoContext);
}
+ (void)setContentBlockingPausedHosts:(NSArray<NSString*>*)hosts {
    cra_blocker::DomainSet paused;
    for (NSString* host in hosts) paused.insert(host.UTF8String ?: "");
    cra_blocker::SetPausedHosts(std::move(paused));
}

+ (void)setBlockedDomains:(NSArray<NSString*>*)domains {
    auto* set = new cra_blocker::DomainSet();
    set->reserve(domains.count);
    for (NSString* d in domains) cra_blocker::AddListLine(*set, d.UTF8String ?: "");
    cra_blocker::Publish(set);
}
+ (void)loadBlockedDomainsFromFile:(NSString*)path completion:(void (^)(NSInteger))completion {
    void (^done)(NSInteger) = [completion copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSData* data = [NSData dataWithContentsOfFile:path];
        NSInteger count = 0;
        if (data.length) {
            cra_blocker::DomainSet* set =
                cra_blocker::ParseList(std::string_view(static_cast<const char*>(data.bytes), data.length));
            count = (NSInteger)set->size();
            cra_blocker::Publish(set);
        }
        if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(count); });
    });
}
+ (NSInteger)blockedDomainCount { return (NSInteger)cra_blocker::Count(); }
+ (BOOL)shouldBlockRequestURL:(NSString*)requestURL onPageURL:(NSString*)pageURL {
    return cra_blocker::ShouldBlock(cra_blocker::WebHost(requestURL.UTF8String ?: ""),
                                    cra_blocker::WebHost(pageURL.UTF8String ?: ""));
}

+ (void)spikeChromeWindowWithURL:(NSString*)url handler:(void (^)(NSWindow*))handler {
    g_spikeWindowHandler = [handler copy];
    CefBrowserSettings settings;
    CefRefPtr<CefBrowserView> view = CefBrowserView::CreateBrowserView(
        new DevToolsClient(NSZeroRect, nil, nil), CefStringFromNS(url), settings, nullptr, nullptr, new SpikeBrowserViewDelegate());
    CefWindow::CreateTopLevelWindow(new SpikeWindowDelegate(view));
}

+ (void)setExtensionPaths:(NSArray<NSString*>*)paths profiles:(NSString*)profiles {
    g_extensionPaths = [paths copy];
    g_extensionProfiles = [profiles copy];
}

+ (BOOL)initializeWithCachePath:(NSString*)cachePath
               userAgentProduct:(NSString*)product
                        logPath:(NSString*)logPath
                         locale:(NSString*)locale
                 useChromeStyle:(BOOL)useChromeStyle
                useMockKeychain:(BOOL)useMockKeychain {
    if (g_libraryLoader) return YES;
    g_useChromeStyle = useChromeStyle;
    g_useMockKeychain = useMockKeychain;
    g_libraryLoader = new CefScopedLibraryLoader();
    if (!g_libraryLoader->LoadInMain()) {
        NSLog(@"CraCEF: failed to load Chromium Embedded Framework");
        return NO;
    }
    // Make sure the CefAppProtocol NSApplication exists before CefInitialize.
    [CraApplication sharedApplication];

    // Safe Browsing's list updates need a Google API key. Chromium reads it from the
    // environment (unbranded builds only); one already set there wins, for testing.
    if (NSString* key = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CraGoogleAPIKey"]; key.length) {
        setenv("GOOGLE_API_KEY", key.UTF8String, 0);
    }

    CefMainArgs mainArgs(*_NSGetArgc(), *_NSGetArgv());
    CefSettings settings;
    // Renderer, GPU and utility processes run in Chromium's seatbelt sandbox
    // (CraHelper enters it before loading the framework).
    settings.no_sandbox = false;
    settings.windowless_rendering_enabled = true;
    CefString(&settings.cache_path) = CefStringFromNS(cachePath);
    CefString(&settings.root_cache_path) = CefStringFromNS(cachePath);
    settings.persist_session_cookies = true;
    CefString(&settings.user_agent_product) = CefStringFromNS(product);
    CefString(&settings.log_file) = CefStringFromNS(logPath);
    // Without it CEF passes --lang=en-US whatever macOS is set to (#167).
    if (locale.length) CefString(&settings.locale) = CefStringFromNS(locale);
    settings.log_severity = LOGSEVERITY_WARNING;
    settings.background_color = CefColorSetARGB(255, 255, 255, 255);

    // Default plus the spaces' own profiles ("Profile <id>").
    for (NSString* name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:cachePath error:nil]) {
        if ([name isEqualToString:@"Default"] || [name hasPrefix:@"Profile "]) {
            MarkProfileExitedCleanly([cachePath stringByAppendingPathComponent:name]);
        }
    }
    CefRefPtr<CraApp> app(new CraApp());
    if (!CefInitialize(mainArgs, settings, app.get(), nullptr)) {
        int code = CefGetExitCode();
        g_alreadyRunning = (code == CEF_RESULT_CODE_NORMAL_EXIT_PROCESS_NOTIFIED);
        NSLog(@"CraCEF: CefInitialize failed (exit code %d%@)", code, g_alreadyRunning ? @", another instance is running" : @"");
        return NO;
    }
    return YES;
}

+ (BOOL)anotherInstanceWasNotified { return g_alreadyRunning; }
+ (void)setRelaunchHandler:(void (^)(NSArray<NSString*>*))handler { g_relaunchHandler = [handler copy]; }
+ (void)setStrayPageHandler:(void (^)(NSString*, NSString*))handler { g_strayPageHandler = [handler copy]; }
+ (void)setPageWindowStartHandler:(NSRect (^)(NSSize))handler { g_pageWindowStartHandler = [handler copy]; }
+ (void)setExtensionTabHandler:(CraBrowser* (^)(NSString*, NSString*, BOOL, CraBrowser*))handler {
    g_extensionTabHandler = [handler copy];
}
+ (void)setAppLinkHandler:(BOOL (^)(CraBrowser*, NSString*, BOOL))handler { g_appLinkHandler = [handler copy]; }
+ (NSString*)appLinkInitiatingOrigin { return nil; }
+ (NSArray<NSDictionary<NSString*, id>*>*)linkHandlersForProfile:(NSString*)profilePath { return @[]; }
+ (BOOL)removeLinkHandler:(NSString*)scheme url:(NSString*)url blocked:(BOOL)blocked profilePath:(NSString*)profilePath {
  return NO;
}
+ (BOOL)appLinkOriginIsRememberable { return NO; }
+ (BOOL)appLinkAllowedWithoutAsking { return NO; }
+ (void)setViewSourceHandler:(void (^)(CraBrowser*, NSString*))handler { g_viewSourceHandler = [handler copy]; }
+ (BOOL)runNextPageMenuCommand:(NSString*)name {
    int command = cef_id_for_command_id_name(name.UTF8String);
    g_nextPageMenuCommand = command > 0 ? command : -1;
    return command > 0;
}
+ (void)setDownloadDestinationHandler:(void (^)(NSString*, NSString*, void (^)(NSString*)))handler { g_downloadDestinationHandler = [handler copy]; }

+ (BOOL)controlDownload:(uint32_t)identifier action:(CraDownloadControl)action {
    auto it = g_downloadCallbacks.find(identifier);
    if (it == g_downloadCallbacks.end()) return NO;
    switch (action) {
        case CraDownloadControlPause: it->second->Pause(); break;
        case CraDownloadControlResume: it->second->Resume(); break;
        case CraDownloadControlCancel: it->second->Cancel(); break;
    }
    return YES;
}
+ (void)setProcessEventHandler:(void (^)(NSString*, NSString*, NSString*))handler { g_processEventHandler = [handler copy]; }
+ (BOOL)isExtensionWindow:(NSWindow*)window { return window && [g_extensionWindows containsObject:window]; }
+ (BOOL)isPageWindow:(NSWindow*)window {
    for (CraBrowser* b in g_allBrowsers) if (window && b.hostWindow == window) return YES;
    return NO;
}

+ (void)floatOverFullScreenSpaces:(NSWindow*)window { FloatOverFullScreenSpaces(window); }
// CEF doesn't expose Chromium's password-field lock; cra://debug?secureInput= reads the system's on its own.
+ (BOOL)holdsSecureInput { return NO; }
+ (NSString*)pageHostBrowserViewReadout {
  return @"no engine";
}
+ (void)setPageHostBrowserViewsHidden:(BOOL)hidden {
}
+ (void)reuseRendererInsideExitNotice {
}
+ (NSString*)pageWindowsReadout {
    return [NSString stringWithFormat:@"shown=%ld away=%ld animated=%ld", (long)g_pageWindowsShown, (long)g_pageWindowsShownAway,
                                      (long)g_pageWindowsShownAnimated];
}

+ (void)setEnabledFeatures:(NSArray<NSString*>*)features {}
+ (void)runMessageLoop { CefRunMessageLoop(); }
+ (void)whenReady:(void (^)(void))block { block(); }
+ (void)quitMessageLoop { CraQuitMessageLoop(); }
+ (void)shutdown {
    g_quitting = true;
    g_incognitoContext = nullptr;
    g_profileContexts.clear();
    g_extensionSettingsObservers.clear();
    g_secureDNSObservers.clear();
    g_waitingForProfile = nil;
    CefShutdown();
}

+ (void)closeAllBrowsersAndQuit {
    g_quitting = true;
    if (g_strayClient) g_strayClient->CloseWindows();
    NSArray<CraBrowser*>* all = [g_allBrowsers allObjects];
    if ((all.count == 0 && g_parkedBrowsers.count == 0) || g_liveBrowsers <= 0) {
        CraQuitMessageLoop();
        return;
    }
    for (CraBrowser* b in all) [b close];
    for (CraBrowser* b in [g_parkedBrowsers allObjects]) if (CefRefPtr<CefBrowser> cef = [b cefBrowser]) cef->GetHost()->CloseBrowser(true);
}

+ (NSInteger)liveBrowserCount { return g_liveBrowsers; }
+ (void)endIncognitoSession { g_incognitoContext = nullptr; g_incognitoReady = false; }
+ (NSString*)chromiumVersion {
    return [NSString stringWithFormat:@"%d.%d.%d.%d", CHROME_VERSION_MAJOR, CHROME_VERSION_MINOR,
            CHROME_VERSION_BUILD, CHROME_VERSION_PATCH];
}
+ (NSString*)cefVersion { return @CEF_VERSION; }
+ (BOOL)hasBrowserDevTools { return g_cdpWriteFD >= 0; }
+ (void)setBrowserDevToolsEventHandler:(void (^)(NSString*, NSString*, NSString* _Nullable))handler {
    g_cdpEventHandler = [handler copy];
}
// Shared extensions (GitHub discussion #595) need Chrome's management policy, which CEF's runtime doesn't reach.
+ (void)setManagedExtensionIDs:(NSDictionary<NSString*, NSArray<NSString*>*>*)idsByProfile {}
+ (void)installWebStoreExtension:(NSString*)extensionID manifest:(NSString*)manifestJSON
                     profilePath:(NSString*)profilePath completion:(void (^)(NSString*))completion {
    completion(@"not on CEF");
}
+ (BOOL)uninstallExtension:(NSString*)extensionID profilePath:(NSString*)profilePath { return NO; }
+ (void)setSharedExtensionStorage:(NSDictionary<NSString*, NSDictionary<NSString*, id>*>*)homes {}
+ (BOOL)setExtensionEnabled:(NSString*)extensionID enabled:(BOOL)enabled profilePath:(NSString*)profilePath { return NO; }
+ (NSString*)debugFreeWhileDefaultZoneMoves {
  return @"CEF";
}
+ (NSString*)debugFileStreamCloseDropped {
  return @"CEF";
}
+ (NSInteger)pageHostTabAnimations {
  return 0;  // CEF has no Chrome tab strip
}
+ (NSString*)extensionSettingsForProfile:(NSString*)profilePath {
    // Quitting: the contexts are going away, and ProfileContext would make a new one.
    if (!g_contextInitialized || g_quitting) return nil;
    if (profilePath.length && ![g_readyProfiles containsObject:profilePath]) return nil;
    CefRefPtr<CefRequestContext> context = profilePath.length ? ProfileContext(profilePath) : CefRequestContext::GetGlobalContext();
    CefRefPtr<CefValue> value = context ? context->GetPreference("extensions.settings") : nullptr;
    if (!value || value->GetType() != VTYPE_DICTIONARY) return nil;
    return NSStringFromCef(CefWriteJSON(value, JSON_WRITER_DEFAULT));
}
+ (NSString*)preference:(NSString*)name forProfile:(NSString*)profilePath {
    if (!g_contextInitialized || g_quitting) return nil;
    if (profilePath.length && ![g_readyProfiles containsObject:profilePath]) return nil;
    CefRefPtr<CefRequestContext> context = profilePath.length ? ProfileContext(profilePath) : CefRequestContext::GetGlobalContext();
    CefRefPtr<CefValue> value = context ? context->GetPreference(CefStringFromNS(name)) : nullptr;
    if (!value) return nil;
    return NSStringFromCef(CefWriteJSON(value, JSON_WRITER_DEFAULT));
}
+ (BOOL)setPreference:(NSString*)name json:(NSString*)json forProfile:(NSString*)profilePath {
    if (!g_contextInitialized || g_quitting) return NO;
    if (profilePath.length && ![g_readyProfiles containsObject:profilePath]) return NO;
    CefRefPtr<CefRequestContext> context = profilePath.length ? ProfileContext(profilePath) : CefRequestContext::GetGlobalContext();
    CefRefPtr<CefValue> value = CefParseJSON(CefStringFromNS(json), JSON_PARSER_RFC);
    if (!context || !value) return NO;
    CefString cefName = CefStringFromNS(name);
    if (!context->CanSetPreference(cefName)) return NO;
    CefString error;
    if (!context->SetPreference(cefName, value, error)) {
        NSLog(@"CraCEF: %@: %s", name, error.ToString().c_str());
        return NO;
    }
    return YES;
}
+ (BOOL)resetPreference:(NSString*)name forProfile:(NSString*)profilePath {
    if (!g_contextInitialized || g_quitting) return NO;
    if (profilePath.length && ![g_readyProfiles containsObject:profilePath]) return NO;
    CefRefPtr<CefRequestContext> context = profilePath.length ? ProfileContext(profilePath) : CefRequestContext::GetGlobalContext();
    CefString cefName = CefStringFromNS(name);
    if (!context || !context->CanSetPreference(cefName)) return NO;
    CefString error;
    // No value: CEF clears the pref, so it reads as its registered default.
    if (!context->SetPreference(cefName, nullptr, error)) {
        NSLog(@"CraCEF: %@: %s", name, error.ToString().c_str());
        return NO;
    }
    return YES;
}
// Searching the profile's Chromium history is the engine's (#730); CEF builds find nothing there.
+ (void)searchHistory:(NSString*)text profilePath:(NSString*)profilePath maxCount:(NSInteger)maxCount
           completion:(void (^)(NSArray<NSDictionary<NSString*, id>*>*))completion {
    completion(@[]);
}
+ (BOOL)deleteHistoryURL:(NSString*)url profilePath:(NSString*)profilePath {
    return NO;
}
+ (NSInteger)loadStateOfProfile:(NSString*)profilePath {
    if (!profilePath.length) return g_contextInitialized ? 2 : 1;
    if ([g_readyProfiles containsObject:profilePath]) return 2;
    return g_profileContexts.count(profilePath.UTF8String) ? 1 : 0;
}
+ (NSArray<NSDictionary<NSString*, id>*>*)installedAppsForProfile:(NSString*)profilePath {
  return @[];
}
+ (void)uninstallApp:(NSString*)appID profilePath:(NSString*)profilePath completion:(void (^)(BOOL))completion {
  completion(NO);
}
+ (BOOL)launchApp:(NSString*)appID profilePath:(NSString*)profilePath {
  return NO;
}
+ (void)setInstalledAppLinkHandler:(BOOL (^)(NSString*, NSString*, NSString*))handler {}
+ (void)setProfileLoadedHandler:(void (^)(NSString*))handler {
    g_profileLoadedHandler = [handler copy];
}
// Scenarios load the System profile on the Chromium engine only.
+ (void)loadSystemProfile:(void (^)(NSString*))completion {
    completion(@"not on CEF");
}
+ (void)setExtensionSettingsChangeHandler:(void (^)(void))handler {
    g_extensionSettingsHandler = [handler copy];
}
+ (NSString*)secureDNSMode { return SecureDNSPreference("dns_over_https.mode"); }
+ (NSString*)secureDNSTemplates { return SecureDNSPreference("dns_over_https.templates"); }
+ (BOOL)setSecureDNSMode:(NSString*)mode templates:(NSString*)templates {
    if (!g_contextInitialized || g_quitting || [self secureDNSIsManaged]) return NO;
    CefRefPtr<CefPreferenceManager> local = CefPreferenceManager::GetGlobalPreferenceManager();
    if (!local) return NO;
    // Provider first when turning secure on, mode first otherwise, so the network service
    // never sees "secure" without a server in between.
    std::vector<std::pair<const char*, NSString*>> writes = {{"dns_over_https.mode", mode}, {"dns_over_https.templates", templates}};
    if ([mode isEqualToString:@"secure"]) std::swap(writes[0], writes[1]);
    for (const auto& [name, string] : writes) {
        CefRefPtr<CefValue> value = CefValue::Create();
        value->SetString(CefStringFromNS(string));
        CefString error;
        if (!local->SetPreference(name, value, error)) {
            NSLog(@"CraCEF: %s: %s", name, error.ToString().c_str());
            return NO;
        }
    }
    return YES;
}
+ (BOOL)secureDNSIsManaged {
    if (!g_contextInitialized || g_quitting) return NO;
    CefRefPtr<CefPreferenceManager> local = CefPreferenceManager::GetGlobalPreferenceManager();
    return local && !(local->CanSetPreference("dns_over_https.mode") && local->CanSetPreference("dns_over_https.templates"));
}
+ (void)setSecureDNSChangeHandler:(void (^)(void))handler {
    g_secureDNSHandler = [handler copy];
    if (g_contextInitialized) NotifySecureDNS();
}
+ (void)sendBrowserDevToolsMethod:(NSString*)method params:(NSString*)params
                       completion:(void (^)(NSString* _Nullable, NSString* _Nullable))completion {
    [self sendBrowserDevToolsMethod:method params:params sessionID:nil completion:completion];
}
+ (void)fetchURL:(NSString*)url headers:(NSDictionary<NSString*, NSString*>*)headers profilePath:(NSString*)profilePath
      completion:(void (^)(NSInteger, NSString*, NSString*, NSString*))completion {
    [self fetchURL:url headers:headers profilePath:profilePath restricted:NO attempt:0 completion:completion];
}
+ (void)fetchPluginURL:(NSString*)url headers:(NSDictionary<NSString*, NSString*>*)headers profilePath:(NSString*)profilePath
      completion:(void (^)(NSInteger, NSString*, NSString*, NSString*))completion {
    [self fetchURL:url headers:headers profilePath:profilePath restricted:YES attempt:0 completion:completion];
}
+ (void)fetchURL:(NSString*)url headers:(NSDictionary<NSString*, NSString*>*)headers profilePath:(NSString*)profilePath
         restricted:(BOOL)restricted attempt:(int)attempt completion:(void (^)(NSInteger, NSString*, NSString*, NSString*))completion {
    // Chromium's profiles load asynchronously; a fetch waits for its profile like a page does.
    BOOL ready = g_contextInitialized && (!profilePath.length || (ProfileContext(profilePath), [g_readyProfiles containsObject:profilePath]));
    if (!ready) {
        if (attempt >= 60) { completion(0, url, @"", @""); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self fetchURL:url headers:headers profilePath:profilePath restricted:restricted attempt:attempt + 1 completion:completion];
        });
        return;
    }
    CefRefPtr<CefRequest> request = CefRequest::Create();
    request->SetURL(CefStringFromNS(url));
    request->SetMethod("GET");
    // Sent like the page's own navigation: stored cookies, first party = the site itself.
    request->SetFlags(UR_FLAG_ALLOW_STORED_CREDENTIALS | UR_FLAG_SKIP_CACHE | (restricted ? UR_FLAG_STOP_ON_REDIRECT : 0));
    request->SetFirstPartyForCookies(CefStringFromNS(url));
    CefRequest::HeaderMap map;
    for (NSString* name in headers) map.insert({CefStringFromNS(name), CefStringFromNS(headers[name])});
    request->SetHeaderMap(map);
    CefRefPtr<CefRequestContext> context = profilePath.length ? ProfileContext(profilePath) : CefRequestContext::GetGlobalContext();
    CefRefPtr<CefURLRequest> r = CefURLRequest::Create(request, new FetchClient(completion, restricted), context);
    if (r) FetchClient::InFlight().insert(r); else completion(0, url, @"", @"");
    if (r && restricted) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (FetchClient::InFlight().count(r)) r->Cancel();
        });
    }
}
+ (void)cancelFetchesForProfile:(NSString*)profilePath {
    // The compatibility CEF bridge has no general fetch cancellation; proxy-test callers finish
    // logically and the bounded engine request ends on its own.
}

+ (void)sendBrowserDevToolsMethod:(NSString*)method params:(NSString*)params sessionID:(NSString*)sessionID
                       completion:(void (^)(NSString* _Nullable, NSString* _Nullable))completion {
    if (g_cdpWriteFD < 0) { completion(nil, @"no DevTools pipe"); return; }
    int messageID = ++g_cdpNextID;
    g_cdpPending[@(messageID)] = [completion copy];
    NSString* session = sessionID.length ? [NSString stringWithFormat:@",\"sessionId\":\"%@\"", sessionID] : @"";
    NSString* message = [NSString stringWithFormat:@"{\"id\":%d,\"method\":\"%@\",\"params\":%@%@}", messageID, method,
                         params.length ? params : @"{}", session];
    NSMutableData* data = [[message dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [data appendBytes:"" length:1];
    const char* bytes = (const char*)data.bytes;
    for (size_t sent = 0; sent < data.length;) {
        ssize_t n = write(g_cdpWriteFD, bytes + sent, data.length - sent);
        if (n <= 0) { [g_cdpPending removeObjectForKey:@(messageID)]; completion(nil, @"pipe write failed"); return; }
        sent += (size_t)n;
    }
}

@end

// MARK: - NSApplication subclass

@interface CraApplication () <CefAppProtocol>
@end

@implementation CraApplication {
    BOOL _handlingSendEvent;
    NSHashTable<NSEvent*>* _forwardedKeyEvents;
}

- (BOOL)isHandlingSendEvent { return _handlingSendEvent; }
- (void)setHandlingSendEvent:(BOOL)handlingSendEvent { _handlingSendEvent = handlingSendEvent; }

// A background test instance (CRA_TEST_BACKGROUND, HitchMonitor.swift) never takes the front:
// Chromium activates the app whenever it shows one of its windows.
static BOOL CraTestBackground(void) {
    static BOOL background = [NSProcessInfo.processInfo.environment[@"CRA_TEST_BACKGROUND"] isEqualToString:@"1"];
    return background;
}
// Requests to come to the front made while Cra was in the background that went through, counted
// before a background test copy refuses them all (cra://debug?activations=).
static NSInteger g_backgroundActivations = 0;
+ (NSInteger)backgroundActivations { return g_backgroundActivations; }
- (BOOL)allowsActivation {
    if (g_showingPageWindow > 0) return NO;
    if (!self.isActive) g_backgroundActivations++;
    return !CraTestBackground();
}
- (void)activateIgnoringOtherApps:(BOOL)flag {
    if ([self allowsActivation]) [super activateIgnoringOtherApps:flag];
}
- (void)activate {
    if ([self allowsActivation]) [super activate];
}

// A Chromium page view, wherever it lives: in its own window, or embedded in a Cra
// window's pane (EmbeddedPages.swift), where sendEvent's other two checks miss it.
static BOOL CraIsInPageView(NSView* v) {
    for (NSView* p = v; p; p = p.superview) {
        if ([NSStringFromClass([p class]) isEqualToString:@"WebContentsViewCocoa"]) return YES;
    }
    return NO;
}

// Whether a key is a shortcut that Chromium keeps from pages because it is enabled in System
// Settings ▸ Keyboard ▸ Shortcuts (EventIsReservedBySystem, content/browser/cocoa/
// system_hotkey_map.mm): ⌘Space set to switch input sources (#174), ⌘` for the next window.
// macOS acts on these inside -[NSApplication sendEvent:]. Same set as Chromium's map: the
// enabled "standard" entries of com.apple.symbolichotkeys, without 80 and 82, plus ⌘` and ⇧⌘`
// for 27 when the user hasn't changed it. Read live (a few µs) so a changed setting applies.
static BOOL CraIsSystemHotKey(NSEvent* event) {
    const NSEventModifierFlags relevant =
        NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl;
    NSEventModifierFlags mods = event.modifierFlags & relevant;
    NSDictionary* stored = CFBridgingRelease(
        CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"), CFSTR("com.apple.symbolichotkeys")));
    NSMutableDictionary* hotKeys = [@{@"27": @{@"enabled": @YES,
                                              @"value": @{@"type": @"standard", @"parameters": @[@96, @50, @(NSEventModifierFlagCommand)]}}}
                                       mutableCopy];
    if ([stored isKindOfClass:[NSDictionary class]]) [hotKeys addEntriesFromDictionary:stored];
    [hotKeys removeObjectsForKeys:@[@"80", @"82"]];
    for (NSString* identifier in hotKeys) {
        NSDictionary* hotKey = hotKeys[identifier];
        if (![hotKey isKindOfClass:[NSDictionary class]] || ![hotKey[@"enabled"] respondsToSelector:@selector(boolValue)] ||
            ![hotKey[@"enabled"] boolValue])
            continue;
        NSDictionary* value = hotKey[@"value"];
        if (![value isKindOfClass:[NSDictionary class]] || ![value[@"type"] isEqual:@"standard"]) continue;
        NSArray* parameters = value[@"parameters"];
        if (![parameters isKindOfClass:[NSArray class]] || parameters.count != 3 ||
            ![parameters[1] isKindOfClass:[NSNumber class]] || ![parameters[2] isKindOfClass:[NSNumber class]])
            continue;
        if ([parameters[1] unsignedShortValue] != event.keyCode) continue;
        NSEventModifierFlags hotKeyMods = [parameters[2] unsignedIntegerValue] & relevant;
        if (hotKeyMods == mods) return YES;
        if ([identifier isEqualToString:@"27"] && hotKeyMods == (mods & ~NSEventModifierFlagShift)) return YES;
    }
    return NO;
}

// Chrome's rule: when a web view has focus, ⌘-shortcuts go to the page
// first and only reach the menu bar if the page leaves them alone (so ⌘F in
// Google Docs or ⌘← in a text field keep working). Reserved shortcuts are
// taken in OnPreKeyEvent, the rest in OnKeyEvent. Keys the page leaves alone
// come back here from Chromium's CommandDispatcher (redispatchKeyEvent:), and
// those must take the normal path so the menu bar sees them: ⌘C/⌘V/⌘X/⌘A/⌘Z
// only exist as Edit menu items sent to the page's first responder. Enabled macOS
// shortcuts (CraIsSystemHotKey) always take the normal path, as in Chrome and Arc.
- (void)sendEvent:(NSEvent*)event {
    CefScopedSendingEvent sendingEventScoper;
    CraNoteLastPress(event);
    if ([_forwardedKeyEvents containsObject:event]) {
        [_forwardedKeyEvents removeObject:event];
        [super sendEvent:event];
        return;
    }
    if (event.type == NSEventTypeKeyDown && (event.modifierFlags & NSEventModifierFlagCommand) && !CraIsSystemHotKey(event)) {
        NSWindow* key = self.keyWindow;
        NSResponder* fr = key.firstResponder;
        if ([fr isKindOfClass:[NSView class]]) {
            NSView* v = (NSView*)fr;
            for (CraBrowser* b in [g_allBrowsers allObjects]) {
                if ([v isDescendantOf:b.containerView] || (b.hostWindow && key == b.hostWindow) || CraIsInPageView(v)) {
                    if (!_forwardedKeyEvents) _forwardedKeyEvents = [NSHashTable weakObjectsHashTable];
                    [_forwardedKeyEvents addObject:event];
                    [key sendEvent:event];
                    return;
                }
            }
        }
    }
    [super sendEvent:event];
}

// Window managers are handed the top-level window, not a docked page or panel, by
// DockedWindowAccessibility in the app (#391).

// Cmd-Q, the Dock, logout: give the delegate a say, then tear Chromium down
// in order (browsers first, then the message loop, then CefShutdown in main).
- (void)terminate:(id)sender {
    id<NSApplicationDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(applicationShouldTerminate:)]) {
        NSApplicationTerminateReply reply = [delegate applicationShouldTerminate:self];
        if (reply == NSTerminateCancel) return;
    }
    [CraCEFRuntime closeAllBrowsersAndQuit];
}

// Chromium sends this when "Stay" is picked on a "Leave site?" dialog, to stop a quit in
// progress (chrome_browser_application_mac::CancelTerminate). Cra's quit force-closes pages,
// which never asks, so there's nothing to cancel; without the method Cra crashed on "Stay".
- (void)cancelTerminate:(id)sender {}

@end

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
