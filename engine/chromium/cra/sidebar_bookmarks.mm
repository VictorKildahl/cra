// sidebar_bookmarks.h says what this is.

#include "cra/sidebar_bookmarks.h"

#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

#include "base/auto_reset.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/memory/raw_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/bookmarks/bookmark_model_factory.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_manager_observer.h"
#include "components/bookmarks/browser/base_bookmark_model_observer.h"
#include "components/bookmarks/browser/bookmark_model.h"
#include "components/bookmarks/browser/bookmark_node.h"
#include "components/bookmarks/common/bookmark_metrics.h"
#include "ui/base/models/tree_node_iterator.h"
#include "url/gurl.h"

namespace cra {
namespace {

using bookmarks::BookmarkModel;
using bookmarks::BookmarkNode;
using bookmarks::metrics::BookmarkEditSource;

// The meta info that makes a bookmark Cra's: the sidebar node's key (SidebarBookmarks.Node.key).
const char kKey[] = "cra.sidebar";

using Tagged = std::map<std::string, const BookmarkNode*>;
using Kept = std::set<const BookmarkNode*>;

std::string Key(const BookmarkNode* node) {
  std::string key;
  return node->GetMetaInfo(kKey, &key) ? key : std::string();
}

// Puts `nodes` in `parent` from its first child on, each where it is already when Cra made it before. Every parent
// is placed before its children, and a placed node never moves again, so a node moved here is never an ancestor of
// `parent` (BookmarkModel::Move's rule).
void Place(BookmarkModel* model, const BookmarkNode* parent, NSArray* nodes, const Tagged& tagged, Kept& kept) {
  size_t index = 0;
  for (NSDictionary* d in nodes) {
    if (![d isKindOfClass:NSDictionary.class] || ![d[@"key"] isKindOfClass:NSString.class]) {
      continue;
    }
    std::string key = base::SysNSStringToUTF8(d[@"key"]);
    NSString* title = [d[@"title"] isKindOfClass:NSString.class] ? d[@"title"] : @"";
    bool folder = d[@"url"] == nil;
    GURL url;
    if (!folder) {
      url = GURL([d[@"url"] isKindOfClass:NSString.class] ? base::SysNSStringToUTF8(d[@"url"]) : std::string());
      if (!url.is_valid()) {
        continue;
      }
    }
    std::u16string title16 = base::SysNSStringToUTF16(title);
    const BookmarkNode* node = nullptr;
    auto found = tagged.find(key);
    if (found != tagged.end() && !kept.count(found->second) && found->second->is_folder() == folder &&
        !found->second->is_permanent_node()) {
      node = found->second;
      if (node->GetTitle() != title16) {
        model->SetTitle(node, title16, BookmarkEditSource::kOther);
      }
      if (!folder && node->url() != url) {
        model->SetURL(node, url, BookmarkEditSource::kOther);
      }
      if (node->parent() != parent || parent->GetIndexOf(node) != index) {
        model->Move(node, parent, index);
      }
    } else {
      BookmarkNode::MetaInfoMap meta{{kKey, key}};
      NSNumber* created = [d[@"created"] isKindOfClass:NSNumber.class] ? d[@"created"] : nil;
      base::Time when = created ? base::Time::FromSecondsSinceUnixEpoch(created.doubleValue) : base::Time::Now();
      node = folder ? model->AddFolder(parent, index, title16, &meta, when)
                    : model->AddURL(parent, index, title16, url, &meta, when);
    }
    if (!node) {
      continue;
    }
    kept.insert(node);
    if (folder) {
      Place(model, node, [d[@"children"] isKindOfClass:NSArray.class] ? d[@"children"] : @[], tagged, kept);
    }
    ++index;
  }
}

void Apply(BookmarkModel* model, NSArray* folders) {
  // Every bookmark Cra made, wherever it is now: one dragged to Other bookmarks in chrome://bookmarks comes back.
  // A second one with the same key (a copy made in chrome://bookmarks carries the meta info) goes.
  Tagged tagged;
  std::vector<const BookmarkNode*> copies;
  ui::TreeNodeIterator<const BookmarkNode> it(model->root_node());
  while (it.has_next()) {
    const BookmarkNode* node = it.Next();
    std::string key = Key(node);
    if (!key.empty() && !tagged.emplace(key, node).second) {
      copies.push_back(node);
    }
  }

  model->BeginExtensiveChanges();
  Kept kept;
  Place(model, model->bookmark_bar_node(), folders, tagged, kept);

  std::set<const BookmarkNode*> stale;
  for (const auto& [key, node] : tagged) {
    if (!kept.count(node)) {
      stale.insert(node);
    }
  }
  stale.insert(copies.begin(), copies.end());
  // Only the topmost: the rest go with it. None is a kept node's ancestor (Place moved every kept node into a kept
  // parent).
  std::vector<const BookmarkNode*> removed;
  for (const BookmarkNode* node : stale) {
    bool inside = false;
    for (const BookmarkNode* p = node->parent(); p && !inside; p = p->parent()) {
      inside = stale.count(p) > 0;
    }
    if (!inside) {
      removed.push_back(node);
    }
  }
  // Bookmarks made in Chrome inside a folder that goes keep living, in Other bookmarks.
  std::vector<const BookmarkNode*> rescued;
  for (const BookmarkNode* node : removed) {
    ui::TreeNodeIterator<const BookmarkNode> inner(node);
    while (inner.has_next()) {
      const BookmarkNode* child = inner.Next();
      if (Key(child).empty() && !Key(child->parent()).empty()) {
        rescued.push_back(child);
      }
    }
  }
  for (const BookmarkNode* node : rescued) {
    model->Move(node, model->other_node(), model->other_node()->children().size());
  }
  for (const BookmarkNode* node : removed) {
    model->Remove(node, BookmarkEditSource::kOther, FROM_HERE);
  }
  model->EndExtensiveChanges();
}

class Mirror;
Mirror& TheMirror();

// True while a model tells its observers it loaded (Waiter::BookmarkModelLoaded).
bool g_in_load_notice = false;

// Waits for a profile's bookmarks to load from its Bookmarks file.
class Waiter : public bookmarks::BaseBookmarkModelObserver {
 public:
  Waiter(BookmarkModel* model, base::FilePath dir) : model_(model), dir_(std::move(dir)) { observation_.Observe(model); }

  void BookmarkModelLoaded(bool ids_reassigned) override;
  void BookmarkModelBeingDeleted() override;
  void BookmarkModelChanged() override {}

 private:
  raw_ptr<BookmarkModel> model_;
  const base::FilePath dir_;
  base::ScopedObservation<BookmarkModel, bookmarks::BookmarkModelObserver> observation_{this};
};

class Mirror : public ProfileManagerObserver {
 public:
  void Start() {
    if (started_) {
      return;
    }
    started_ = true;
    manager_ = g_browser_process->profile_manager();
    manager_->AddObserver(this);
    for (Profile* profile : manager_->GetLoadedProfiles()) {
      ApplyTo(profile);
    }
  }

  void Set(const base::FilePath& dir, NSArray* folders) {
    trees_[dir] = [folders copy] ?: @[];
    if (!manager_) {
      return;
    }
    if (Profile* profile = manager_->GetProfileByPath(dir)) {
      ApplyTo(profile);
    }
  }

  // The model loaded (or went) while a Waiter watched it. The folders go in after the model has told every observer
  // it loaded, never from inside that notice: an observer told after the Waiter (Chrome's merged bookmarks service,
  // started late on a slow Mac) would see nodes added to a model it hadn't seen load, and CHECK
  // (crash-sidebar-bookmarks-before-load). The profile is looked up again then, as it may have gone.
  void Loaded(BookmarkModel* model, const base::FilePath& dir, bool deleted) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](BookmarkModel* m, const base::FilePath& dir, bool deleted) {
                         Mirror& mirror = TheMirror();
                         mirror.waiters_.erase(m);
                         Profile* profile = deleted || !mirror.manager_ ? nullptr
                                                                         : mirror.manager_->GetProfileByPath(dir);
                         if (profile && mirror.trees_.count(dir)) {
                           LOG(WARNING) << "sidebar bookmarks loaded for " << dir.BaseName().value()
                                        << (g_in_load_notice ? ", inside its load notice" : "");
                           mirror.ApplyTo(profile);
                         }
                       },
                       base::Unretained(model), dir, deleted));
  }

  // ProfileManagerObserver:
  void OnProfileAdded(Profile* profile) override { ApplyTo(profile); }
  void OnProfileManagerDestroying() override {
    // The manager being destroyed: g_browser_process no longer returns it (it crashed Cra's quit).
    manager_->RemoveObserver(this);
    manager_ = nullptr;
    waiters_.clear();
  }

 private:
  void ApplyTo(Profile* profile) {
    if (!profile || profile->IsOffTheRecord() || profile->IsSystemProfile()) {
      return;
    }
    auto tree = trees_.find(profile->GetPath());
    if (tree == trees_.end()) {
      return;
    }
    BookmarkModel* model = BookmarkModelFactory::GetForBrowserContext(profile);
    if (!model) {
      return;
    }
    if (model->loaded()) {
      Apply(model, tree->second);
    } else if (!waiters_.count(model)) {
      LOG(WARNING) << "sidebar bookmarks wait for " << profile->GetPath().BaseName().value() << " to load";
      waiters_[model] = std::make_unique<Waiter>(model, profile->GetPath());
    }
  }

  bool started_ = false;
  // Set from Start() until the manager goes; null before and after.
  raw_ptr<ProfileManager> manager_ = nullptr;
  std::map<base::FilePath, NSArray*> trees_;
  std::map<BookmarkModel*, std::unique_ptr<Waiter>> waiters_;
};

Mirror& TheMirror() {
  static auto* mirror = new Mirror();
  return *mirror;
}

void Waiter::BookmarkModelLoaded(bool ids_reassigned) {
  observation_.Reset();
  base::AutoReset<bool> notice(&g_in_load_notice, true);
  TheMirror().Loaded(model_, dir_, /*deleted=*/false);
}

void Waiter::BookmarkModelBeingDeleted() {
  observation_.Reset();
  TheMirror().Loaded(model_, dir_, /*deleted=*/true);
}

void Outline(const BookmarkNode* parent, int depth, NSMutableArray<NSString*>* lines) {
  for (const auto& child : parent->children()) {
    NSString* pad = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    NSString* title = base::SysUTF16ToNSString(child->GetTitle());
    NSString* mine = Key(child.get()).empty() ? @"" : @" *";
    if (child->is_folder()) {
      [lines addObject:[NSString stringWithFormat:@"%@%@/%@", pad, title, mine]];
      Outline(child.get(), depth + 1, lines);
    } else {
      [lines addObject:[NSString stringWithFormat:@"%@%@ %s%@", pad, title, child->url().spec().c_str(), mine]];
    }
  }
}

}  // namespace

void StartSidebarBookmarks() {
  TheMirror().Start();
}

void SetSidebarBookmarks(const base::FilePath& dir, NSArray* folders) {
  TheMirror().Set(dir, folders);
}

NSString* SidebarBookmarksOutline(const base::FilePath& dir) {
  ProfileManager* manager = g_browser_process->profile_manager();
  Profile* profile = manager ? manager->GetProfileByPath(dir) : nullptr;
  BookmarkModel* model = profile ? BookmarkModelFactory::GetForBrowserContextIfExists(profile) : nullptr;
  if (!model || !model->loaded()) {
    return nil;
  }
  NSMutableArray<NSString*>* lines = [NSMutableArray array];
  Outline(model->bookmark_bar_node(), 0, lines);
  return [lines componentsJoinedByString:@"\n"];
}

}  // namespace cra
