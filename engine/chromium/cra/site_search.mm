// site_search.h says what this is.

#include "cra/site_search.h"

#include <map>
#include <memory>
#include <string>

#include "base/callback_list.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_data.h"
#include "components/search_engines/template_url_service.h"
#include "components/search_engines/template_url_starter_pack_data.h"

namespace cra {
namespace {

// The subscriptions waiting for a profile's keywords to load, by profile folder, which must outlive the wait.
std::map<base::FilePath, base::CallbackListSubscription>& Waiting() {
  static base::NoDestructor<std::map<base::FilePath, base::CallbackListSubscription>> waiting;
  return *waiting;
}

// A row Chromium added by itself as the site was searched on and never activated, edited or deactivated.
bool AddedByChromiumInactive(const TemplateURL* row) {
  return row->type() == TemplateURL::NORMAL && row->safe_for_autoreplace() &&
         row->is_active() == TemplateURLData::ActiveStatus::kUnspecified && row->prepopulate_id() == 0 &&
         row->starter_pack_id() == template_url_starter_pack_data::StarterPackId::kNone;
}

void Apply(TemplateURLService* service, NSArray<NSDictionary<NSString*, NSString*>*>* steps, SiteSearchSeedDone done) {
  for (NSDictionary<NSString*, NSString*>* step in steps) {
    NSString* keyword = step[@"keyword"];
    if (keyword.length == 0) {
      continue;
    }
    TemplateURL* row = service->GetTemplateURLForKeyword(base::SysNSStringToUTF16(keyword));
    if (row) {
      // An add whose site Chromium has added by itself since the app read the table is activated instead.
      if (AddedByChromiumInactive(row)) {
        // Also clears safe_for_autoreplace, as the settings page's Activate does.
        service->SetIsActiveTemplateURL(row, true);
      }
      continue;
    }
    if (![step[@"step"] isEqualToString:@"add"] || step[@"name"].length == 0 || step[@"url"].length == 0) {
      continue;
    }
    TemplateURLData data;
    data.SetShortName(base::SysNSStringToUTF16(step[@"name"]));
    data.SetKeyword(base::SysNSStringToUTF16(keyword));
    data.SetURL(base::SysNSStringToUTF8(step[@"url"]));
    // Not Chromium's to replace: a row it may swap for one of its own when the site is visited would lose the user's
    // edits to it and come back after a removal.
    data.safe_for_autoreplace = false;
    data.is_active = TemplateURLData::ActiveStatus::kTrue;
    service->Add(std::make_unique<TemplateURL>(data));
  }
  done(YES);
}

}  // namespace

void SeedSiteSearches(Profile* profile, NSArray<NSDictionary<NSString*, NSString*>*>* steps, SiteSearchSeedDone done) {
  done = [done copy];
  steps = [steps copy];
  TemplateURLService* service = profile ? TemplateURLServiceFactory::GetForProfile(profile) : nullptr;
  if (!service) {
    done(NO);
    return;
  }
  base::FilePath dir = profile->GetPath();
  if (service->loaded()) {
    Waiting().erase(dir);  // One left by a profile at this folder that went before its keywords loaded.
    Apply(service, steps, done);
    return;
  }
  if (Waiting().count(dir)) {
    done(NO);  // A seed is already waiting for this profile's keywords.
    return;
  }
  Waiting()[dir] = service->RegisterOnLoadedCallback(base::BindOnce(^{
    Waiting().erase(dir);
    Apply(service, steps, done);
  }));
  service->Load();
}

}  // namespace cra
