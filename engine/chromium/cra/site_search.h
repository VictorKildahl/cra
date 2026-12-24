// Arc's site searches as rows of a profile's keywords (TemplateURLService), where Arc put them (GitHub #2563): the
// search engines page lists them, and its remove, deactivate and rename decide what Tab offers in Cra's command bar.
// Which rows go in is CraCore's SiteSearchSeed; this only carries its steps out.
#ifndef CRA_SITE_SEARCH_H_
#define CRA_SITE_SEARCH_H_

#import <Foundation/Foundation.h>

class Profile;

NS_ASSUME_NONNULL_BEGIN

namespace cra {

// `steps` are SiteSearchSeed.Step's fields: step "add" with name, keyword and url (Chromium's {searchTerms}), or step
// "activate" with keyword. Each is checked against the profile's keywords once they have loaded, so a step the table
// has overtaken does what fits it now: an add whose keyword Chromium has by now as its own inactive row activates
// that row, and otherwise does nothing when the keyword is there; an activate whose row is gone or is no longer one
// Chromium added by itself and left inactive does nothing. `done` on the main queue: YES once the steps are in the
// profile's keywords (Chromium writes them to Web Data a few seconds later), NO when the profile has no keywords
// service (try again later).
using SiteSearchSeedDone = void (^)(BOOL applied);
void SeedSiteSearches(Profile* _Nullable profile, NSArray<NSDictionary<NSString*, NSString*>*>* steps, SiteSearchSeedDone done);

}  // namespace cra

NS_ASSUME_NONNULL_END

#endif  // CRA_SITE_SEARCH_H_
