// Cra's sidebar in each profile's Chrome bookmarks (SidebarBookmarks in CraCore): the spaces' folders and pinned tabs
// in the profile's bookmarks bar, so chrome://bookmarks lists them, its Export writes them to a bookmarks file and an
// extension's chrome.bookmarks reads them. Asked for on X by @rei_notion, 18 Dec 2026; not in Arc.
#ifndef CRA_SIDEBAR_BOOKMARKS_H_
#define CRA_SIDEBAR_BOOKMARKS_H_

#import <Foundation/Foundation.h>

namespace base {
class FilePath;
}

namespace cra {

// Once Chrome is up: profiles loaded now and later take the tree last set for their folder.
void StartSidebarBookmarks();

// The tree for the profile at `dir` (SidebarBookmarks.plist: per node key, title, created, and url or children). Its
// bookmarks bar gets each folder in order, ahead of bookmarks made in Chrome, and a bookmark Cra put anywhere in the
// profile that the tree no longer has goes. A bookmark is Cra's by its "cra.sidebar" meta info, the node's key, so a
// renamed or moved tab stays the same bookmark and bookmarks made in Chrome are never changed; one made inside a
// folder Cra removes moves to Other bookmarks. A profile that isn't loaded takes it when it loads; none is loaded
// for it. The changes are one extensive change, outside chrome://bookmarks' undo.
void SetSidebarBookmarks(const base::FilePath& dir, NSArray* folders);

// The profile's bookmarks bar as lines, for cra://debug: "<depth spaces><title> <url>" for a bookmark, "<title>/"
// for a folder, a "*" after one that is Cra's. nil while the profile or its bookmarks haven't loaded.
NSString* SidebarBookmarksOutline(const base::FilePath& dir);

}  // namespace cra

#endif  // CRA_SIDEBAR_BOOKMARKS_H_
