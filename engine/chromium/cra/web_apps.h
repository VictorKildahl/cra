// Sites installed as apps (Discussion #470 in the Cra repository): Chrome's web apps, each with its own window,
// Dock icon and ⌘-Tab entry through the launcher Chrome writes to ~/Applications/Cra Apps (app_mode_loader). Any
// site installs, as with Safari's Add to Dock: the page's manifest when it has one, else its title, address and
// icon (Chrome's "universal install", kUseFallbackInfoWhenNotInstallable). Cra asks for the name in its own sheet.
#ifndef CRA_WEB_APPS_H_
#define CRA_WEB_APPS_H_

#import <Foundation/Foundation.h>

class Profile;

namespace content {
class NavigationThrottleRegistry;
class WebContents;
}

namespace cra {

// Reads what installing the page in `contents` would make: name (the manifest's, else the page's title), startURL,
// scope, hasManifest (NO for a site installed from its title and icon) and icon (PNG data, the largest), or nil when
// the page can't be installed (an internal page, a page still loading). The install waits for
// FinishWebAppInstall. On the main queue.
using WebAppInstallReady = void (^)(NSDictionary<NSString*, id>* info);
void PrepareWebAppInstall(content::WebContents* contents, WebAppInstallReady ready);

// Installs what PrepareWebAppInstall read for `contents` under `name` (nil: cancel), always in its own window
// (Gmail's manifest doesn't ask for one), and writes its launcher (the app opens it with LaunchWebApp). `done` gets the app's id, or nil.
using WebAppInstallDone = void (^)(NSString* app_id);
void FinishWebAppInstall(content::WebContents* contents, NSString* name, WebAppInstallDone done);

// The apps installed in `profile`: id, name, startURL, scope.
NSArray<NSDictionary<NSString*, id>*>* InstalledWebApps(Profile* profile);

// Removes the app and its launcher from `profile`. `done` says whether it went.
void UninstallWebApp(Profile* profile, NSString* app_id, void (^done)(BOOL removed));

// Whether `contents` is a page in an installed app's own window (not a Cra tab, not a pop-up).
bool IsWebAppPage(content::WebContents* contents);

// Opens the app in its window (its launcher starts with it). NO when `profile` has no such app.
bool LaunchWebApp(Profile* profile, NSString* app_id);

// A link clicked in an app's window, to another place than the app's own pages: the handler (the app's, deciding
// with Settings ▸ Links in Apps) gets its address, the app's scope and its profile folder, and says YES when it
// opened it in Cra, which ends the app's navigation. nil: every link stays in the app, as in Chrome.
using WebAppLinkHandler = BOOL (^)(NSString* url, NSString* scope, NSString* profile);
void SetWebAppLinkHandler(WebAppLinkHandler handler);

// Adds the throttle above to a navigation in an app's window. Cra's navigation throttle hook calls it.
void AddWebAppNavigationThrottle(content::NavigationThrottleRegistry& registry);

}  // namespace cra

#endif  // CRA_WEB_APPS_H_
