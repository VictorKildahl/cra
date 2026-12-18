// A profile's Chromium history searched for the command bar, as Arc's searchHistory asks the profile's
// HistoryService (GitHub #730): ⌘T finds every page the profile has, not only the newest few thousand.
#ifndef CRA_HISTORY_H_
#define CRA_HISTORY_H_

#import <Foundation/Foundation.h>

class Profile;

namespace cra {

// Every page of `profile`'s history whose title or address has a word starting with each word of `text`
// (Chrome's History page search, every word a prefix), the most recently visited first, at most `max_count`.
// Each row: url, title, visitCount, typedCount, lastVisit (seconds since 1970). On the main queue; empty when
// the profile has no history service, or when a newer search started before this one reached the database.
using HistorySearchDone = void (^)(NSArray<NSDictionary<NSString*, id>*>* rows);
void SearchHistory(Profile* profile, NSString* text, NSInteger max_count, HistorySearchDone done);

// Deletes the page at `url` from `profile`'s history, all its visits, as Arc's command bar does for Delete
// Suggestion (GitHub #779) and Chrome's omnibox for a deleted history row (HistoryService::DeleteURLs). NO when
// the profile has no history service or `url` isn't a valid address.
bool DeleteHistoryURL(Profile* profile, NSString* url);

// Brings another browser's whole history into `profile`'s, as Arc's import fills its profiles' Chromium history
// (GitHub #1726, #1761): each row `query` returns from the SQLite file at `database` (a copy of that browser's
// History or places.sqlite) is url, title, visit_count, typed_count, last_visit_time in Chromium's microseconds since
// 1601, newest first. A batch per turn of the history thread, so ⌘T's searches run between them and nothing waits on
// the import. A page the history has already is left as it is, so an import run again, or resumed after a quit, adds
// nothing twice. `done` on the main queue with the pages added, or -1 when the profile has no history service or the
// file can't be read; never, when Cra quits before the last batch.
using HistoryImportDone = void (^)(NSInteger added);
void ImportHistory(Profile* profile, NSString* database, NSString* query, HistoryImportDone done);

}  // namespace cra

#endif  // CRA_HISTORY_H_
