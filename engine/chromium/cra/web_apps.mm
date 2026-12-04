#import "cra/web_apps.h"

#include <map>
#include <memory>

#include "base/apple/foundation_util.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/web_applications/mojom/user_display_mode.mojom.h"
#include "chrome/browser/web_applications/web_app_command_scheduler.h"
#include "chrome/browser/web_applications/web_app_filter.h"
#include "chrome/browser/web_applications/web_app_install_info.h"
#include "chrome/browser/web_applications/web_app_install_params.h"
#include "chrome/browser/web_applications/web_app_provider.h"
#include "chrome/browser/web_applications/web_app_registrar.h"
#include "components/webapps/browser/install_result_code.h"
#include "components/webapps/browser/installable/installable_metrics.h"
#include "components/webapps/browser/uninstall_result_code.h"
#include "components/webapps/common/web_app_id.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/web_applications/app_browser_controller.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/web_contents.h"
#include "ui/base/page_transition_types.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "ui/gfx/codec/png_codec.h"

namespace cra {
namespace {

// One install between Cra's sheet opening and closing. The install callback, which Chrome runs exactly once
// (success, failure, or the sheet's Cancel), owns it.
struct PendingInstall {
  WebAppInstallReady ready;
  WebAppInstallDone done;
  std::unique_ptr<web_app::WebAppInstallInfo> info;
  web_app::WebAppInstallationAcceptanceCallback accept;
  base::WeakPtr<Profile> profile;
};

std::map<content::WebContents*, PendingInstall*>& Pending() {
  static base::NoDestructor<std::map<content::WebContents*, PendingInstall*>> pending;
  return *pending;
}

web_app::WebAppProvider* ProviderFor(Profile* profile) {
  return profile ? web_app::WebAppProvider::GetForWebApps(profile) : nullptr;
}

NSData* LargestIconPNG(const web_app::WebAppInstallInfo& info) {
  const SkBitmap* largest = nullptr;
  for (const auto& [size, bitmap] : info.icon_bitmaps.any) {
    if (!largest || bitmap.width() > largest->width()) {
      largest = &bitmap;
    }
  }
  if (!largest) {
    return nil;
  }
  std::optional<std::vector<uint8_t>> png = gfx::PNGCodec::EncodeBGRASkBitmap(*largest, /*discard_transparency=*/false);
  return png ? [NSData dataWithBytes:png->data() length:png->size()] : nil;
}

// Says no to what Chrome read, which ends the install (kUserInstallDeclined).
void Decline(PendingInstall* pending) {
  if (pending->accept) {
    std::move(pending->accept).Run(false, std::move(pending->info), base::DoNothing());
  }
}

WebAppLinkHandler g_link_handler = nil;

// The app `contents` is a page of, when it is in an app's window (not a Cra tab, not a pop-up).
const web_app::AppBrowserController* AppWindowOf(content::WebContents* contents) {
  tabs::TabInterface* tab = tabs::TabInterface::MaybeGetFromContents(contents);
  BrowserWindowInterface* window = tab ? tab->GetBrowserWindowInterface() : nullptr;
  if (!window || !web_app::AppBrowserController::IsWebApp(window)) {
    return nullptr;
  }
  return web_app::AppBrowserController::From(window);
}

// A link clicked in an app's window that leaves the app's own pages (Discussion #470: "links stay in the app"
// is a setting, and by default another site opens in Cra). Only a click's own link: a redirect, a sign-in the
// page starts by itself or a form keeps the app working in its window, as in Chrome.
class WebAppLinkThrottle : public content::NavigationThrottle {
 public:
  explicit WebAppLinkThrottle(content::NavigationThrottleRegistry& registry)
      : content::NavigationThrottle(registry) {}

  ThrottleCheckResult WillStartRequest() override {
    content::NavigationHandle* handle = navigation_handle();
    content::WebContents* contents = handle->GetWebContents();
    ui::PageTransition transition = handle->GetPageTransition();
    if (!g_link_handler || !handle->IsInPrimaryMainFrame() || !handle->IsRendererInitiated() ||
        !handle->HasUserGesture() || handle->IsPost() || contents->GetController().IsInitialNavigation() ||
        !ui::PageTransitionCoreTypeIs(transition, ui::PAGE_TRANSITION_LINK) ||
        (transition & ui::PAGE_TRANSITION_FORWARD_BACK) || !handle->GetURL().SchemeIsHTTPOrHTTPS()) {
      return PROCEED;
    }
    const web_app::AppBrowserController* app = AppWindowOf(contents);
    Profile* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
    web_app::WebAppProvider* provider = ProviderFor(profile);
    if (!app || !provider) {
      return PROCEED;
    }
    GURL scope = provider->registrar_unsafe().GetAppScope(app->app_id());
    NSString* folder = base::SysUTF8ToNSString(profile->GetBaseName().value());
    if (g_link_handler(base::SysUTF8ToNSString(handle->GetURL().spec()), base::SysUTF8ToNSString(scope.spec()),
                       folder)) {
      return CANCEL_AND_IGNORE;
    }
    return PROCEED;
  }

  const char* GetNameForLogging() override { return "CraWebAppLinkThrottle"; }
};

}  // namespace

void SetWebAppLinkHandler(WebAppLinkHandler handler) {
  g_link_handler = [handler copy];
}

void AddWebAppNavigationThrottle(content::NavigationThrottleRegistry& registry) {
  if (AppWindowOf(registry.GetNavigationHandle().GetWebContents())) {
    registry.AddThrottle(std::make_unique<WebAppLinkThrottle>(registry));
  }
}

void PrepareWebAppInstall(content::WebContents* contents, WebAppInstallReady ready) {
  Profile* profile = contents ? Profile::FromBrowserContext(contents->GetBrowserContext()) : nullptr;
  web_app::WebAppProvider* provider = ProviderFor(profile);
  if (!provider || profile->IsOffTheRecord()) {
    ready(nil);
    return;
  }
  auto found = Pending().find(contents);
  if (found != Pending().end()) {
    Decline(found->second);
    Pending().erase(found);
  }
  auto* pending = new PendingInstall{.ready = ready, .profile = profile->GetWeakPtr()};
  Pending()[contents] = pending;
  provider->scheduler().FetchManifestAndInstall(
      webapps::WebappInstallSource::MENU_BROWSER_TAB, contents->GetWeakPtr(),
      base::BindOnce(
          [](PendingInstall* pending, base::WeakPtr<web_app::WebAppScreenshotFetcher>, content::WebContents*,
             std::unique_ptr<web_app::WebAppInstallInfo> info,
             web_app::WebAppInstallationAcceptanceCallback accept) {
            NSString* start = base::SysUTF8ToNSString(info->start_url().spec());
            NSString* scope = base::SysUTF8ToNSString(info->scope.spec());
            NSMutableDictionary* read = [@{
              @"name" : base::SysUTF16ToNSString(info->title.value()),
              @"startURL" : start,
              @"scope" : scope,
              @"hasManifest" : @(!info->is_diy_app),
            } mutableCopy];
            if (NSData* icon = LargestIconPNG(*info)) {
              read[@"icon"] = icon;
            }
            pending->info = std::move(info);
            pending->accept = std::move(accept);
            if (WebAppInstallReady ready = pending->ready) {
              pending->ready = nil;
              ready(read);
            }
          },
          pending),
      base::BindOnce(
          [](content::WebContents* contents, PendingInstall* pending, const webapps::AppId& app_id,
             webapps::InstallResultCode code) {
            auto found = Pending().find(contents);
            if (found != Pending().end() && found->second == pending) {
              Pending().erase(found);
            }
            bool installed = webapps::IsSuccess(code) && !app_id.empty();
            if (WebAppInstallReady ready = pending->ready) {
              ready(nil);
            }
            if (installed && pending->profile) {
              LaunchWebApp(pending->profile.get(), base::SysUTF8ToNSString(app_id));
            }
            if (WebAppInstallDone done = pending->done) {
              done(installed ? base::SysUTF8ToNSString(app_id) : nil);
            }
            delete pending;
          },
          contents, pending),
      web_app::FallbackBehavior::kUseFallbackInfoWhenNotInstallable);
}

void FinishWebAppInstall(content::WebContents* contents, NSString* name, WebAppInstallDone done) {
  auto found = Pending().find(contents);
  if (found == Pending().end() || !found->second->accept || !found->second->info) {
    done(nil);
    return;
  }
  PendingInstall* pending = found->second;
  pending->done = done;
  if (!name.length) {
    Decline(pending);
    return;
  }
  pending->info->title = base::SysNSStringToUTF16(name);
  // Always a window of its own: that is what installing a site is for here, and Gmail's manifest asks for a tab.
  pending->info->user_display_mode = web_app::mojom::UserDisplayMode::kStandalone;
  // Chrome's own flow moves the tab into the new window (the result's closure); Cra keeps its tab and opens the
  // app from the install callback instead.
  std::move(pending->accept).Run(true, std::move(pending->info), base::DoNothing());
}

NSArray<NSDictionary<NSString*, id>*>* InstalledWebApps(Profile* profile) {
  web_app::WebAppProvider* provider = ProviderFor(profile);
  if (!provider) {
    return @[];
  }
  NSMutableArray* apps = [NSMutableArray array];
  const web_app::WebAppRegistrar& registrar = provider->registrar_unsafe();
  for (const webapps::AppId& app_id : registrar.GetAppIds(web_app::WebAppFilter::InstalledInChrome())) {
    [apps addObject:@{
      @"id" : base::SysUTF8ToNSString(app_id),
      @"name" : base::SysUTF8ToNSString(registrar.GetAppShortName(app_id)),
      @"startURL" : base::SysUTF8ToNSString(registrar.GetAppStartUrl(app_id).spec()),
      @"scope" : base::SysUTF8ToNSString(registrar.GetAppScope(app_id).spec()),
    }];
  }
  return apps;
}

void UninstallWebApp(Profile* profile, NSString* app_id, void (^done)(BOOL removed)) {
  web_app::WebAppProvider* provider = ProviderFor(profile);
  if (!provider || !app_id.length) {
    done(NO);
    return;
  }
  provider->scheduler().RemoveUserUninstallableManagements(
      base::SysNSStringToUTF8(app_id), webapps::WebappUninstallSource::kAppMenu,
      base::BindOnce(^(webapps::UninstallResultCode result) {
        done(webapps::UninstallSucceeded(result));
      }));
}

bool LaunchWebApp(Profile* profile, NSString* app_id) {
  web_app::WebAppProvider* provider = ProviderFor(profile);
  std::string id = base::SysNSStringToUTF8(app_id);
  if (!provider || id.empty() ||
      !provider->registrar_unsafe().AppMatches(id, web_app::WebAppFilter::InstalledInChrome())) {
    return false;
  }
  provider->scheduler().LaunchApp(id, std::nullopt, base::DoNothing());
  return true;
}

}  // namespace cra
