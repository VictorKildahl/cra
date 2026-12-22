// history.h says what this is.

#include "cra/history.h"

#include <algorithm>
#include <atomic>
#include <memory>
#include <string>

#include "base/files/file_path.h"
#include "base/location.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/cancelable_task_tracker.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/history/core/browser/history_backend.h"
#include "components/history/core/browser/history_database.h"
#include "components/history/core/browser/history_db_task.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_types.h"
#include "components/history/core/browser/url_row.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/query_parser/query_parser.h"
#include "sql/database.h"
#include "sql/statement.h"
#include "ui/base/page_transition_types.h"
#include "url/gurl.h"

namespace cra {
namespace {

// Each keystroke starts a search; one that a newer search overtook before the history thread reached it skips
// the scan, so fast typing doesn't queue a scan of the whole history per letter.
std::atomic<uint64_t> g_latest_search{0};

base::CancelableTaskTracker& Tracker() {
  static base::NoDestructor<base::CancelableTaskTracker> tracker;
  return *tracker;
}

// Runs on the history thread: the matching URL rows only (QueryHistory also reads every visit of every match,
// which on a long history and a short word takes seconds).
class SearchTask : public history::HistoryDBTask {
 public:
  SearchTask(std::u16string text, size_t max_count, uint64_t search, HistorySearchDone done)
      : text_(std::move(text)), max_count_(max_count), search_(search), done_([done copy]) {}

  bool RunOnDBThread(history::HistoryBackend* backend, history::HistoryDatabase* db) override {
    if (!db || search_ != g_latest_search.load()) {
      return true;
    }
    history::URLRows rows =
        db->GetTextMatchesWithAlgorithm(text_, query_parser::MatchingAlgorithm::ALWAYS_PREFIX_SEARCH);
    std::sort(rows.begin(), rows.end(), [](const history::URLRow& a, const history::URLRow& b) {
      return a.last_visit() > b.last_visit();
    });
    if (rows.size() > max_count_) {
      rows.resize(max_count_);
    }
    rows_ = std::move(rows);
    return true;
  }

  void DoneRunOnMainThread() override {
    NSMutableArray<NSDictionary<NSString*, id>*>* out = [NSMutableArray arrayWithCapacity:rows_.size()];
    for (const history::URLRow& row : rows_) {
      [out addObject:@{
        @"url" : base::SysUTF8ToNSString(row.url().spec()),
        @"title" : base::SysUTF16ToNSString(row.title()),
        @"visitCount" : @(row.visit_count()),
        @"typedCount" : @(row.typed_count()),
        @"lastVisit" : @(row.last_visit().InSecondsFSinceUnixEpoch()),
      }];
    }
    done_(out);
  }

 private:
  const std::u16string text_;
  const size_t max_count_;
  const uint64_t search_;
  HistorySearchDone done_;
  history::URLRows rows_;
};

// Runs on the history thread: one batch of the other browser's rows per turn, then it gives the thread back
// (RunOnDBThread returning false puts it behind the tasks queued meanwhile, a ⌘T search among them).
class ImportTask : public history::HistoryDBTask {
 public:
  // Rows per turn: a few milliseconds of inserts, so a search typed meanwhile waits no longer than that.
  static constexpr int kBatch = 500;

  ImportTask(base::FilePath database, std::string query, HistoryImportDone done)
      : database_(std::move(database)), query_(std::move(query)), done_([done copy]) {}

  bool RunOnDBThread(history::HistoryBackend* backend, history::HistoryDatabase* db) override {
    if (!db) {
      added_ = -1;
      return true;
    }
    if (!source_) {
      source_ = std::make_unique<sql::Database>(sql::DatabaseOptions().set_read_only(true).set_exclusive_locking(false),
                                                sql::Database::Tag("FirefoxImporter"));
      if (!source_->Open(database_)) {
        added_ = -1;
        return true;
      }
      rows_ = std::make_unique<sql::Statement>(source_->GetUniqueStatement(query_));
      if (!rows_->is_valid()) {
        added_ = -1;
        return true;
      }
    }
    for (int i = 0; i < kBatch; ++i) {
      if (!rows_->Step()) {
        return true;
      }
      GURL url(rows_->ColumnStringView(0));
      int64_t last = rows_->ColumnInt64(4);
      if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS() || last <= 0) {
        continue;
      }
      history::URLRow known;
      if (db->GetRowForURL(url, &known)) {
        continue;
      }
      base::Time visited = base::Time::FromDeltaSinceWindowsEpoch(base::Microseconds(last));
      history::URLRow row(url);
      row.set_title(rows_->ColumnString16(1));
      row.set_visit_count(std::max(1, rows_->ColumnInt(2)));
      row.set_typed_count(std::max(0, rows_->ColumnInt(3)));
      row.set_last_visit(visited);
      history::URLID id = db->AddURL(row);
      if (!id) {
        continue;
      }
      // One visit at the last visit, as Chrome's own importers make (HistoryBackend::AddPagesWithDetails).
      history::VisitRow visit(id, visited, /*arg_referring_visit=*/0,
                              ui::PageTransitionFromInt(ui::PAGE_TRANSITION_LINK | ui::PAGE_TRANSITION_CHAIN_START |
                                                        ui::PAGE_TRANSITION_CHAIN_END),
                              /*arg_segment_id=*/0, /*arg_incremented_omnibox_typed_score=*/false,
                              /*arg_opener_visit=*/0);
      visit.source = history::SOURCE_FIREFOX_IMPORTED;
      db->AddVisit(&visit);
      ++added_;
    }
    return false;
  }

  void DoneRunOnMainThread() override { done_(added_); }

 private:
  const base::FilePath database_;
  const std::string query_;
  HistoryImportDone done_;
  std::unique_ptr<sql::Database> source_;
  std::unique_ptr<sql::Statement> rows_;
  NSInteger added_ = 0;
};

}  // namespace

void SearchHistory(Profile* profile, NSString* text, NSInteger max_count, HistorySearchDone done) {
  HistorySearchDone answer = [done copy];
  history::HistoryService* service =
      profile ? HistoryServiceFactory::GetForProfile(profile, ServiceAccessType::EXPLICIT_ACCESS) : nullptr;
  std::u16string query = base::SysNSStringToUTF16(text ?: @"");
  if (!service || query.empty() || max_count <= 0) {
    answer(@[]);
    return;
  }
  uint64_t search = ++g_latest_search;
  service->ScheduleDBTask(FROM_HERE,
                          std::make_unique<SearchTask>(std::move(query), static_cast<size_t>(max_count), search, answer),
                          &Tracker());
}

bool DeleteHistoryURL(Profile* profile, NSString* url) {
  history::HistoryService* service =
      profile ? HistoryServiceFactory::GetForProfile(profile, ServiceAccessType::EXPLICIT_ACCESS) : nullptr;
  GURL page(base::SysNSStringToUTF8(url ?: @""));
  if (!service || !page.is_valid()) {
    return false;
  }
  service->DeleteURLs({page});
  return true;
}

void ImportHistory(Profile* profile, NSString* database, NSString* query, HistoryImportDone done) {
  HistoryImportDone answer = [done copy];
  history::HistoryService* service =
      profile ? HistoryServiceFactory::GetForProfile(profile, ServiceAccessType::EXPLICIT_ACCESS) : nullptr;
  if (!service || database.length == 0 || query.length == 0) {
    answer(-1);
    return;
  }
  base::FilePath path(base::SysNSStringToUTF8(database));
  service->ScheduleDBTask(
      FROM_HERE,
      std::make_unique<ImportTask>(path, base::SysNSStringToUTF8(query), ^(NSInteger added) {
        // The rows went into the history's open transaction: an empty AddPagesWithDetails only schedules its
        // commit (HistoryBackend::Commit is private), so they reach the disk within its commit interval.
        if (added > 0) {
          service->AddPagesWithDetails({}, history::SOURCE_FIREFOX_IMPORTED);
        }
        answer(added);
      }),
      &Tracker());
}

}  // namespace cra
