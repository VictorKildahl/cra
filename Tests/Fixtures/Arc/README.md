A made-up Arc profile in Arc's own file format (Arc 1.170 field names), for the importer
tests (scripts/test-store.sh) and the onboarding-import scenario (CRA_ARC_DIR). No real
browsing data: every web address is on example.com. Two spaces, Home on the default profile and
Work on "Profile 2" (named "Client" in User Data/Local State), two favorites, a pinned folder,
a split view in Today, two archived tabs (and an about:blank and a blob: one, which an import
leaves out) and a sidebar width. Each profile has its own
extensions and pinned extensions in its Preferences: "Fixture Everywhere" in both, "Fixture
Client" only in Profile 2, and "Fixture Personal Off" in Default, turned off.
StorableLinkRouting.json holds three Air Traffic Control routes: Google Meet to the most recent
space, work.example.com to a Little Arc in Work (written by hand in Arc, #258) and an
"Is equal to" route to Home, with Little Arc as the default.
company.thebrowser.Browser.plist stands in for Arc's preferences: domainToProfilePreferences,
the profile picked for a site in a Little Arc (example.com on Default, work.example.com on
Profile 2, other.example.com on a Profile 9 no space is on), and five of the switches the
import brings with Settings ticked (#1726): Peek on links to other sites off (modalEnabled),
Shift-click Peek off through Arc's other key for it, disableShiftClickToOpenLinksInModal, the
opposite way round (this file has no shiftClickModalEntryPointEnabled), Little Arc on ⌥⌘-click
and Tidy Tabs on, both as in Cra (⌥⌘-click since #1771), and renameDownloadsEnabled stored as
the number 1, which isn't a value of the switch and stays behind.
User Data/Default/History is a Chromium History with only the `urls` columns the import reads:
example.com/ typed 12 times, the Today tab example.com/today/1 once and today/2 visited but never
typed, so ⌘T completes "example" to example.com after an import (#809).
StorableCommandBarAdditionalRanking.json is Arc's ⌘T memory in both profiles (#1726): the pages
picked for "ma", "cal", "news" and "docs", the open tabs picked for "blog" and "tr", and a
search for "weather", which an import leaves out.
firestore/ is Arc's account cache, a LevelDB database with its Boosts (#1858); on a Mac it is beside
Arc's folder, not in it. Boost 1 was edited after its table was written, so the log has the newer one;
2 is an older Boost on the same site without a name; 3 has JavaScript and a font Cra's grid doesn't
have; 8 is switched off in Arc. The import leaves out 4 (deleted in the log), 5 (changes nothing), 6 (made, never edited), 7
(in a table and a log Arc no longer uses) and the documents that aren't Boosts.
SidebarItemsFaviconCache holds an icon each for the pinned folder's two tabs (orange for
home-p1, blue for home-p2), named md5(item id) as Arc names them: two tabs on one host with
different icons (#673). ArchiveItemsFaviconCache holds a green icon for the archived tab a1,
named md5(a1); a2 has none.
