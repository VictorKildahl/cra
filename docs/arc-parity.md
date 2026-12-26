# Arc parity sweep (Arc 1.172.1, 7 Nov 2026)

A full pass over Arc's menu bar, Settings window, Shortcuts list, right-click menus and Library,
compared item by item with Cra on main (8dbd6d1). Arc was an offline copy on a fake home
(docs/arc-reverse-engineering.md, "One space"), read through Accessibility and window captures.
Arc's source file list (paths left in its binary) was used to find feature modules Cra has no
counterpart for.

Status: **missing** = Cra has nothing; **partial** = Cra has some of it; **done** = built in this
sweep (commit noted). Items marked *skip* are left out on purpose (cloud, account, AI partner,
or Arc-only service), per CONTRIBUTING.md.

## 1. Whole features

| Arc feature | Where in Arc | Cra | Notes |
|---|---|---|---|
| Boosts (per-site CSS/JS, colours, fonts, Zap) | URL bar ✎, Library ▸ Boosts, Settings ▸ Advanced "Enable Boosts" | done | New Boost (command bar), the editor (wheel, invert, contrast/brightness/saturation, 20 fonts, size, case, Zap with its confirm popover and the shelf of zapped elements under the page (click one to unzap; "Zap, measured" below), CSS/JS code), Library ▸ Boosts, Settings ▸ Design ▸ Pages switch. The Code panel's eyedropper (selector picker: outlines the element and the ones like it, then Copy selector for this / for related, Zap all related elements), hammer (Show / Hide Developer Tools) and, for JS, Refresh this Page. Sharing and the gallery are Cra's own, look only (no JS): Library ▸ Boosts and the editor's menu have Share Boost… (a crabrowser.app/boost link carrying the boost), and crabrowser.app/boosts lists `boosts/` with Open in Cra (`cra-boost:`, asked about first; `SharedBoost`, boosts/README.md). The colour wheel's tint leaves images alone as in Arc (#602): on the Chromium engine it is Arc's own colorize (measured 21 Nov 2026: lightness kept in a band, light colours at the big handle's hue and dark ones at the small handle's) that the engine paints into text, backgrounds and borders but not into images (`Boost.tint`, cra-boost-tint.patch); WebKit tabs still use a CSS filter, close but not Arc's. |
| Easels | File ▸ New Easel ⌃⇧E, Library ▸ Easels | done | File ▸ New Easel (⌃⇧E): canvas, title, Pointer/Image/Text/Ellipse/Rectangle/Arrow/Freehand, pictures by file, paste or drop, saved per easel. Library ▸ Easels and Window ▸ View Easels… done. The canvas shows the window's backdrop under a 50 % veil as in Arc. The toolbar strip above it takes the same veil. The capture menu's New Easel and Send To… done. The pill's + and − and Aa (Arc's four looks: bold, serif, wide, mono, in macOS's designs) work, on the title too; Duplicate (the toolbar's eighth button) done. Gaps closed 11 Nov (Arc 1.172.2, item by item below, "Easels, item by item"): Arc's filled shapes in its Vibrant/Chill palettes, the colour picker over a picked shape, a click placing a 200 pt shape, the object menu (Bring to Front, Send to Back, Delete, Cut, Copy, Paste, Duplicate), the canvas menu (Paste, Color Palette, Use Alignment Guides) and the guides, Undo/Redo, link cards from a pasted or dropped address or a dropped sidebar tab, captures that keep their page and can show it live, alt text and the easel's thumbnail. Sharing is done without a server (Share Easel…, a `crabrowser.app/easel#…` link that carries the easel; see "Sharing" in Easels, item by item). Arc's embedded browsers and rich text, which nothing in 1.172.2 creates, and Export as web pages are *skip* (Arc winding down; Cra's easels are already files on the Mac). Arc's space handle (#1059, Arc 1.175 measured 1 Dec 2026): the pointer at the canvas's left edge shows a faint line across with a 13 pt handle and outlines what it would move; dragging moves what the line crosses and everything below it, nothing picked (`Easel.SpaceHandle`, EaselCanvasTests `makeSpace`). |
| Notes | File ▸ New Note ⌃⇧N, ⌃⌥N in split, Help ▸ Export Arc Notes | *skip* | Arc 1.172.1 no longer creates Notes: New Note is gone from the File menu and ⌃⇧N does nothing; only Help ▸ Export Arc Notes is left. |
| Library ▸ Media | Window ▸ View Media…, Library rail | done | Off until Show Media; right-click the rail's Media button for the folders (Cra Captures is what the capture menu's Save to Library keeps, #2154). A pick opens Arc's preview over the dimmed window (see "Library, measured"); the Library stays open. While the page shows, a picture saved or exported into its folders appears by itself (`FolderWatch`, as Arc's `FileMonitor`), and coming back to Cra reads them again. Copy Image, there and in the downloads lists, puts the file and its picture on the clipboard as one thing (`FileCopy`); ⌘C copies what the preview shows. |
| Screenshots in the downloads list | Library button: the hover list and its badge (`HomeBadging`, Arc 1.174.2) | done | A screenshot or screen recording the system takes (⇧⌘3, ⇧⌘4, ⇧⌘5) shows up by itself in the list hovering the Library button opens, among the downloads by date, for a day: drag it onto a page or into another app, click to open it, right-click for Open, Copy, Show in Finder, Hide from Cra, Move to Trash. Like Arc, only files carrying macOS's screen-capture mark (`kMDItemIsScreenCapture`), not the folder's other pictures; Cra finds them through Spotlight, live, so nothing reads the Desktop to list them and a launch asks macOS for nothing (#757). Arc (1.177.0) watches the screenshot folder, the Desktop, Documents and Downloads for files with the screen-capture mark; Cra searches the same folders, not the whole home folder. A screen capture outside those folders (moved away, or saved by a third-party tool into its own folder) no longer shows. Like Arc (`isOnboardedToMediaPage`, #1468), the list holds downloads alone until Library ▸ Media's Show Media is pressed; unticking Screenshots in the Media button's "Show media" menu takes them out again (Arc's source preference). Spotlight leaves out, without asking, files macOS doesn't let Cra read: with the screenshot folder on the Desktop (the system's default), Cra reads that folder the first time the Library is opened in a launch, so macOS asks for Desktop access then, once, as Arc's Library did; granted, the Desktop's screenshots join the list from then on. A screenshot folder elsewhere (Pictures, a folder of its own) needs nothing. Arc's badge on the button itself is not built (`ScreenshotFeed`, `ScreenshotWatcher`; scenarios `downloads-tray-screenshots`, `downloads-tray-screenshots-off`, `downloads-tray-screenshots-need-media`, `downloads-tray-screenshots-folder-only`). |
| Files in the Downloads folder in the downloads list | Library button: the hover list | done | Arc 1.177.0 lists whatever is at the top level of the Downloads folder, not only its own downloads (#1747, measured 18 Dec 2026, docs/arc-reverse-engineering.md "Arc's downloads list on hovering the Library button"): files and folders, newest by the date they last changed, among the downloads by date; not names starting with a dot or Chrome's unfinished `.crdownload`. Only the hover list, not Library ▸ Downloads, as in Arc. A file Cra downloaded is one row, the download's. Hide from Cra keeps a file off it (and off Library ▸ Media). Cra reads the folder the first time the list may show (a hover on the Library button, or the Library opened), never at launch (#757), and then follows it as files come and go (`DownloadsFolderFeed`, `DownloadsFolderWatcher`; scenario `downloads-tray-folder-files`). Not measured: how old a file may be and still show; Cra has no limit, as for its own downloads. |
| Essential Keyboard Shortcuts window | Help ▸ Essential Keyboard Shortcuts, Settings ▸ Shortcuts | done | 475×462 floating dark panel, five rows of key caps, "View All ↗". |
| Appearance | View ▸ Appearance ▸ Automatic / Light / Dark ("Websites, Easels, and Notes will use:"); command bar "Switch to Light Mode" / "Switch to Dark Mode" / "Switch to Automatic Appearance" | done | Forces prefers-color-scheme for pages and, as in Arc, the browser's own appearance: windows, menus, command bar, Auto space themes (#362). Light or Dark there is Arc's one appearance setting (the theme editor's sun and moon): every space's sidebar takes its material, a space's own Light or Dark included, and keeps its colours; Automatic gives each space its own back (#700, scenario `appearance-every-space`). |
| Stay On Top | Window ▸ Stay On Top | done | Floats the window above other apps. |
| Save Page As | File ▸ Save Page As ⇧⌘S | done | |
| File menu: Share…, New Profile, Arc's sections | File ▸ Share…, File ▸ New Profile | done | GitHub #279: the File menu has Arc 1.172.1's five sections and rows (FileMenu); Share… opens the system share list under the toolbar, New Profile the New Profile dialog; Close Tab shows only with a tab selected; New Space… moved to Spaces, New Folder… to Tabs. |
| Sidebar rows and toggle, to the pixel | Sidebar | done | GitHub #2206: a tab's name starts 10 pt after its favicon and "New Tab" 10 pt after its +, as in Arc 1.178.2; a page with no icon shows Arc's 14 pt grey square (the title ink at 18 % light / 28 % dark), not a globe; the toggle's box is 77 pt in, its glyph at 84–102 and centred on the lights (`SidebarRowLook`, `SidebarHeaderLayout.toggleAfterLights`, scenario sidebar-arc-row-pixels). Names' height matched at 2x; on a 1x screen a tab's name and "New Tab" sit a pixel higher than centred, as Arc's do (`SidebarRowLook.titleTop`, scenario sidebar-row-names-1x). The last space's swipe is not done yet. |
| Services menu | Arc ▸ Services | done | GitHub #2205: Cra ▸ Services under Check for Updates…, where Arc 1.178.2 has it, is AppKit's Services menu, so Services and Shortcuts-app keyboard shortcuts work in Cra and its Settings window (`AppMenu`, scenario services-menu). |
| Tabs menu: Arc's rows and groups, extras kept as shortcuts | Tabs | done | GitHub #622: the visible menu has Arc 1.173.1's three groups. Cra's additional actions stay available through hidden shortcut rows, Settings ▸ Shortcuts, the command bar and tab menus. Rows are dimmed when choosing them would do nothing; unlike Arc, Next and Previous are dimmed in a fully empty space or with one tab (a deviation Victor approved, 20 Nov 2026). |
| Capture Full Page / Portrait Mode | File, URL-bar menu | done | Capture in Portrait Mode is Arc 1.176.1's (GitHub #1295): a popover off the page's left edge with a preview, a watermark switch, Use Website Color, a colour slider and Use Desktop Wallpaper (remembered); its button copies the visible page framed in glass on that background, 5088 px wide, "Captured with Cra" under it (`PortraitCapture`, `PortraitCapturePopover`, scenario portrait-capture). It was a 390 × 844 pt phone-width shot before. |
| Capture | File ▸ Capture… ⇧⌘2, Site Control Center camera | done | The camera is Arc's "Capture a portion of this page", its tip with the shortcut (#2154). Arc's mode: grey page, lens, click or drag, Copy / Save… / Send via iMessage… / Edit / Retake / New Easel (CaptureOverlay). Edit's card comes out of the capture and goes back into it, and its text sits on Arc's black band (#2154; Arc's darkens the whole window, Cra's the page). Cra's own there: a circle or rectangle can be Outline instead of Filled, from the picker over it (#2154, Victor 24 Dec 2026). A click takes Arc's choice (its score, from the binary). Cra's own, not in Arc: holding ⌥ takes the element right under the pointer instead, a title line, a button, inside open shadow roots too (GitHub #451, Victor 16 Nov 2026, `ContentCapture.choose`). |
| Copy URL without trackers | Copy URL ⇧⌘C ("Copy the current tab's URL without trackers") | done | utm_* and click ids dropped (CleanURL). |
| Moving a tab to a space on another profile | Move to ▸, a drag, the command bar | done | GitHub #2320, item 02: Arc's question ("Move tab to Work?", Don't ask again, Cancel, Move it) before every move a person makes; none within a profile, for a container's tab (it has its own question), an agent or Air Traffic Control (`ProfileMove`, scenario `tab-move-other-profile-asks`). |
| Menu on several picked tabs | ⌘/⇧-click tabs, right-click one | done | Arc 1.17x's rows, read over AX (PickedTabsMenu, #356): Copy Links, Share N Items… \| Change Icon… (dimmed), Mute \| Open in Split View (dimmed past four), Duplicate, Move to ▸ (spaces, New Space…), New Folder with N Items \| Archive Tabs (pinned picks too), Archive Tabs Below (dimmed, Today rows only); with an Easel among the picks the short menu ending in Archive Items. Share asks first with Arc's "Send this Folder to anyone, on any browser." sheet (AppDialog.shareLink), as Share Folder… now does. |
| Picking folders with tabs | ⌘/⇧-click a pinned folder | done | GitHub #1972, measured in Arc 1.178.1 on 18 Dec 2026 (AX and captures, a real sidebar): ⌘ picks a folder with the open tab, ⇧ runs from the anchor (or the open tab) over tabs and folders, an open folder's tabs too, letting the anchor's run of picks go first as AppKit's lists do, and never crosses between Pinned and Today (there it picks nothing; the issue thought it ran from the top of Pinned). A plain click still opens or closes the folder and keeps the picks (`SidebarRowPicks`). With a folder picked, the menu on any pick is Copy Links, Share N Items… \| Open in Split View (dimmed), Move to ▸, New Folder with N Items \| Delete (folders deleted, tabs archived); a drag takes them all, a folder's tabs with it. Scenario `sidebar-pick-folders`. Picks other than the open tab draw Arc's pick fill, the open tab stays white (`SidebarRowPicks.fill`: 10 % black on a light sidebar, 10 % white on a dark one, unchanged under the pointer, measured from raw capture bytes; Victor decided 18 Dec to match Arc). Not as Arc, by Victor's decision: Esc lets the picks go, and ⌘ on the open tab lets it go (Arc keeps both). |
| Pinned extension's menu | Right-click a pinned extension (toolbar or sidebar) | done | GitHub #695, from the reporter's Arc 1.17x capture (Chromium's extension action menu): the name (opens the Web Store page for a Web Store extension), the extension's own action items (1Password's Settings, Lock, Save ▸, Help ▸), the site access line ("This Can Read and Change Site Data" ▸ When You Click the Extension, On <site>, On All Sites, Learn More; or "Can't Read or Change Site's Data", greyed out: `ExtensionSiteAccess`, engine 159.0.8154.45-7), Options with an options page, Remove from Cra, Unpin, Manage Extension, View Web Permissions (`ExtensionActionMenu`); Cra's icon choices (Original Icon, Monochrome, Symbol, Choose Image…) under Icon. Scenarios `toolbar-extension-menu`, `extension-menu-own-items`, `extension-site-access`. |
| Copy URL as Quote | Edit ▸ ⌃⇧⌘C, "Enable Shared Quotes when highlighting text" | done | Arc links to arc.net (cloud); Cra copies a text-fragment link. |
| Paste and Go | Edit ▸ ⌥⌘V | done | Arc 2023's "paste clipboard as new tab", which Arc dropped in March 2024; kept on Victor's call (#610). A copied link opens as a new tab, other text is searched; in a text field it pastes. Cra takes the key before the page, except while a page's own field has the keys: the page gets it first, as in Chrome (Google Sheets' Paste format only, #1217), and Cra pastes if the page leaves it (`PasteAndGo`, scenario `paste-and-go`). |
| AppleScript dictionary | Arc.sdef, View ▸ Developer ▸ Allow JavaScript from Apple Events | done | Arc's terms and codes (resources/Cra.sdef); `execute javascript` only after View ▸ Developer ▸ Allow JavaScript from Apple Events (off by default, as in Arc). `make new window`, incognito with `{incognito:true}` (#427). `tabs of window` lists every space's tabs like Arc, the open space first so `tab 3` is still ⌘3 (#428). Cra's own, not in Arc (#438): `pause media [only …] [except …] [profile "…"] [closing picture in picture …]`, the command bar's Pause All Media for scripts, answering `{paused:n, kept playing:{titles}}`; and a space's `profile` (its profile's name). |
| Cast | View ▸ Cast | done | Chrome's Cast bubble (IDC_ROUTE_MEDIA). A sidebar tab's menu has Cast… after Mute on web pages, which Arc's doesn't: it shows the tab and opens the dialog for it (X DM 22 Nov 2026, Victor's call; scenario tab-menu-cast). |
| Shared tab marks | A call sharing a tab (Meet's Present a tab) | done | X DM 19 Nov 2026, from a recording of Arc 1.173: 2 pt systemYellow ring on the shared tab's row and its page card; hovering another tab shows "Share this tab instead" (rectangle.inset.filled.and.person.filled, 24 pt, against ✕), which switches the call and shows that tab (TabSharing, engine -33, page-shared-tab-marks). Arc's tab menu has no Cast row (Cast is View ▸ Cast); Cra's has one (see Cast). |
| Recording dot | A tab using the camera or microphone | done | ARCUI.RecordingDotIndicator, leading the row (TabCellView.hasLeadingRecordingIndicator): a 7 pt systemRed dot where the favicon would start, the favicon 14 pt in, pulsing toward white and back (0.75 s each way, still under Reduce Motion). Measured from the same Arc 1.173 recording (RecordingDot, recording-dot). Cra had a still dot at the row's end. |
| Page translation | Toolbar `character.bubble`, URL field "Translation Available", popover | done | GitHub #310: Arc's button (left of the sliders), the URL field's line with the toolbar hidden, the popover (Options: Choose Another Language ▸, Never Translate This Site, Language Settings; Translate / Show Original) and its toasts, on Chromium's translate state instead of Chrome's bubble (engine/chromium/patches/translate-ui.patch). Never Translate This Site uses Chromium's per-profile list, not Arc's `translateNeverHosts`; Settings ▸ System ▸ About ▸ "Reset Translated-site Prompts" (GitHub #373) forgets the sites and the languages always or never to translate (Arc's `translateNeverHosts` and `translateSourceLanguagesAlwaysOrNever`) in every profile, each put back to Chromium's default as `TranslatePrefs::ResetToDefaults` does (`TranslateReset`); a profile not loaded that session has its Preferences file reset. On macOS 15 and later Cra translates on the Mac with Apple's Translation framework instead of Google (GitHub #1201, a deliberate deviation: the page never leaves the Mac), with Arc's UI and Chromium's language detection kept; Chromium (Google) still translates on macOS 14 and for a pair Apple can't (`OnDeviceTranslation`). The page menu's "Translate to English" row goes the same way (engine -12 hands it to Cra). |
| Find and Replace, Use Selection to Find, Jump to Selection | Edit ▸ Find | done | Use Selection to Find and Jump to Selection (⌘J) done. *skip*: Find and Replace (⌥⌘F). Checked live in Arc 1.172.2 on 11 Nov: it does nothing anywhere Cra has a counterpart. In an Easel text box with the caret in it, the whole Find submenu is off and ⌥⌘F does nothing; on a web page Find… is on but Find and Replace stays off. It was for Notes, which Arc 1.172 no longer has. |
| Link preview | Hovering a link, bottom left over the page | done | GitHub #689, from the reporter's Arc screenshots and recording (2x): a capsule 24 pt tall and fully round, opaque, in the space colour's hue and saturation at HSL lightness 0.065 (#121212 for a colourless space; measured on live Arc 1.177 16 Dec 2026, #1771, black before), a 1 pt border at white 20 %, 12 pt medium text in grey 175 with 10 pt each side, the address without its scheme or the slash ending its path. A long address is cut in the middle, and once the pointer has stayed on the link the capsule grows at once to show it whole, up to the page's width (Arc 1.177, 17 Dec 2026, a 120 fps recording: ~400 pt with a long download address cut in the middle to ~597 pt with the whole address 0.94 s after it showed; Cra waits 1 s, `LinkPreview.expandDelay`, `LinkPreviewExpansion`; scenario `link-preview-expands`). Holding ⇧, ⌥ or ⌘ says what a click will do: "Open <the whole address, white> in Peek / in Split View / in a new tab", following what Cra does with that click (`LinkPreview`; no Peek line with Shift-click Peek off or in incognito). Scenarios `link-preview-arc` with snapshots and `link-preview-space-colour`. It shows in a Peek and a Little Window too, over the pane of the link in a split, and for a link in a frame on Safari's engine, and its words follow what the click does there, which is Arc 1.178's click (measured 16 Dec 2026, `WindowLinkClick`): from a Peek a new window for ⇧ and ⌥⇧, Split View with the Peek's tab for ⌥ and ⌥⇧⌘, a Little Window for ⌥⌘ and a tab behind or in front for ⌘ and ⇧⌘; from a Little Window a new window for ⇧ and ⌥⇧ and a second Little Window for ⌥⌘, while ⌘ and ⌥ load in it; Split View for ⌥⇧⌘ on any tab, and a tab in front for ⇧⌘ on a pinned tab or a favorite too; in a frame on Safari's engine a tab's words, "in Peek" for ⇧ and ⌥⇧ too, as that click peeks there as in the top frame and in Arc 1.178, where WebKit loaded it in the frame (GitHub #1771, `LinkPreview.Surface`, `PeekTrigger.webKitAsks`; scenarios `link-preview-peek`, `link-preview-little-window`, `link-preview-split`, `link-preview-pinned-tab`, `link-preview-frame`, `peek-shift-click-frame-webkit`). Arc 1.178's own words, measured 16 Dec 2026 on links to named hosts (for a link to an IP address Arc shows the address alone): in a Peek "in a new tab" for ⌘, "in a new window" for ⇧ and ⌥⇧, "in Split View" for ⌥, "in a new tab and focus it" for ⇧⌘ and for ⌥⇧⌘, whose click splits, and "in Little Arc" for ⌥⌘; on a pinned tab "in a new tab" for ⌘, "in Peek" for ⇧ and ⌥⇧, "in Split View" for ⌥, "in a new tab and focus it" for ⇧⌘ and "in Little Arc" for ⌥⌘, and the address alone with no key, where the click peeks. In a Little Arc only a link to an IP address was measured: the address alone, and no preview for ⌥, ⌥⇧ and ⌥⇧⌘ (one sample each). Arc's find bar (⌘F) is left as Cra's: the reporter preferred it, and it is Ask on Page's card (#393). |
| Sound effects | Settings ▸ Advanced "Play Arc sound effects" | done | Settings ▸ System ▸ Environment ▸ Play Cra sound effects gates the capture shutter. |
| Theme data for websites | Settings ▸ Advanced "Allow websites to get your theme data" | done | `--arc-palette-*` and `--arc-background-*` as #RRGGBBAA, from the space's theme (ArcThemeData; fitted to Arc's stored palette, checked live). |
| Window dragging from the top of webpages | Settings ▸ Advanced | done | An ordinary-arrow drag that starts within 60 pt of the card's top, its bar included, moves the window: the top 60 pt of the page with the toolbar hidden, 28 pt under the toolbar (Arc measured side by side, #363). Text, link and resize cursors keep their gesture; the rightmost 14 pt stay with the page and its scrollbar. The press reaches the page immediately, the first drag event moves the window, and the page gets the release, so a slipped click still clicks (WindowContentGrabber, PageTopDrag). Settings ▸ System ▸ About, on by default as in Arc. |
| Restore windows from previous session | Settings ▸ Advanced | done | Settings ▸ General; off keeps the window in use last. |
| Block Cookie Banners | Settings ▸ General | done | Settings ▸ Privacy; hides the common consent managers' banners (CookieBanners), off by default as in Arc. |
| Archive Little Arcs after | Settings ▸ Links (6 hours default) | done | Settings ▸ Tabs & Links ▸ Views; a Little Window left alone that long closes into the archive. |
| Previews (Gmail, Calendar on Favorites; live PR cards) | Settings ▸ General ▸ Previews Settings…, a Calendar favorite's menu ▸ Live Calendar | done | Gmail: the unread mail from Gmail's Atom feed (the space's own sign-in) in Arc's card, rows, ＋ and motion, measured on Victor's signed-in Arc 8 Nov. Calendar: Arc's timeline card, gear menu, Live Calendar ▸ submenu, tile countdown and meeting link; events read through Google's Calendar embed (Arc's own fetch says "Failed to update" in 1.172.1). See "Previews, measured". GitHub live PR rows show a snapshot hover card, with checks fetched on hover; GitHub Pull Requests is appended to the Previews checkboxes. |
| GitHub live folders: pull request card | Hover a live PR row; Previews ▸ GitHub Pull Requests | done | Snapshot title, draft, labels, tasks, comments and updated time; checks fetched once per revision on hover through the space session. Arc binary has Checks/FailingCheck and pullRequestShowAllFailures (24 Nov 2026). No row glyph or review state. |
| Join Meeting ⌃⌘J | Shortcuts | done | The call on now, else the next one today, from a Live Calendar favorite. |
| Music notes on a playing favorite | A favorite on a music site, while it plays | done | Core Animation notes rise from the playing icon's top edge and stop when the sound pauses. As in Arc 1.172.2 (live, 11–12 Nov 2026) they keep floating on a muted tab and with Reduce Motion on. Compared side by side with Arc in full windows at 1x and 2x, light and dark spaces, top row and lower rows; light notes use 30% black, dark notes 80% white. |
| Troubleshooting menu | Help ▸ Troubleshooting: Record Trace, Open Task Manager, Reveal Arc Data, Copy Arc Info | done | Export Diagnostics…, Open Task Manager (Chrome's), Reveal Cra Data, Copy Cra Info; Record Trace is Arc-internal. Open Task Manager has no shortcut in Arc 1.174.3 (its MainMenu.nib; Chrome binds ⇧⎋ only off the Mac); in Cra it opens with no tab in front too, from any open page (#855), and Settings ▸ Shortcuts can give it one. |
| Page zoom | View ▸ Zoom In / Zoom Out / Zoom to Actual Size (⌘+ ⌘− ⌘0): Chrome's steps (100 → 110 → 125 %), each one shown as a toast at the page's top right ("125%", "100%"), gone after about 4.9 s or a click | done | Measured in Arc 1.174.3 (26 Nov 2026): the same ShinyToast as every other toast; no lasting badge in the address bar or sidebar field. `PageZoomSteps` (CraCore), `page-zoom-toast` scenario (#856). |
| Help menu | Getting Started, Release Notes, Contact the Team, Visit Help Center, Restore Data | done | Cra Help (Arc's Help Center and Getting Started guide), Release Notes, Report an Issue… (Contact the Team), Essential Keyboard Shortcuts, Troubleshooting ▸ Task Manager / Reveal Data / Copy Info. *skip*: Restore Data and Export Arc Notes (Arc's account and Notes), Record Trace (chrome://tracing is a developer tool). |
| Ad blocker upsell card, Account, Sign Out, Send to Dia, Share Space | | *skip* | Account/cloud. |
| Membership card, Gift Arc to a Friend | Settings ▸ Account | done (Cra's own) | Settings' first tab, named after the user like Arc's (GitHub #372): a member card made on the Mac (macOS name, a nickname, EARLY '26, a months stamp in the first year, then anniversaries, the day Cra first ran), which turns toward the pointer as Arc's does (measured on a recording of Arc, 4 Dec 2026: it grows 5 %, the corner under the pointer comes forward, up to 2° at an edge, and a soft light washes its art, most on the pointer's side; off it, it eases back flat in about 0.3 s and the light fades in 0.8 s; with Reduce Motion it stays flat and the light shows still in its middle; Cra keeps the card up while the pointer is on the grown, turned card, where Arc drops it near the edge because it reads the pointer only on the flat card; `MemberCardTilt`, scenario member-card-tilt), its share, save and copy buttons, whose picture stays flat, the default-browser banner, and "Share Cra with a Friend", whose sheet copies or shares crabrowser.app/move-from-arc tagged `utm_campaign=share`. The Library's gift button, right of its back arrow as in Arc, opens the same sheet on the browser window (scenario library-gift), and so does Cra ▸ Share Cra, under Settings… where Arc's app menu has Share Arc, which the command bar finds too (`AppMenu`, scenario share-cra-menu). No account, server or gift unlocks. |
| Space icon: Emoji and Icon tabs | Space header icon, Change Space Icon… | done, plus an Image tab and a search on the Icon tab (Cra's own) | Arc's picker has Emoji and Icon. Cra adds Image (GitHub PR #395, Victor agreed 12 Nov 2026): a PNG, SVG or other picture, chosen or dropped, stored as a 96 px PNG in `Space.iconImage`. The dock fades it like an emoji while its space is closed. An older Cra shows the space with no icon (a dot) and drops the picture when it saves. The Icon tab shows Arc's 56 glyphs, then 64 more (PR #638). Its search field is Cra's own, Arc's Icon tab has none: it finds any SF Symbol the Mac can draw by name or by the SF Symbols app's keywords, Return picks the first match, and the menu next to it browses by category (`SFSymbolCatalog`, scenario space-symbol-search). The field costs one of Arc's seven rows, so the tab scrolls from the start. Esc closes the picker, as in Arc, and with text in the search field the first Esc clears it first, as in Arc; a split's, a tab's and a folder's picker too (IconPickerEscape). |
| Folder icon: Change Icon… | Folder row menu, Change Icon… | done, plus a search and More folder icons (Cra's own) | Arc's folder picker: an "Icon" title, Remove while the folder has one, and its 24 glyphs eight to a row (`FolderSymbol`, Ionicons). Cra adds the space Icon tab's search (asked for on PR #1185, Victor agreed 4 Dec 2026): the grid opens on Arc's 24, then the space picker's symbols less the three a space draws as Arc's artwork, so a folder can wear its space's icon; typing searches every SF Symbol the Mac can draw, Return picks the first match, and the menu beside the field browses by category. The popover is 272 × 272 pt, as the space picker, instead of Arc's 272 × 144. An SF Symbol is saved under `SidebarItem.folderSystemSymbol`, beside `folderSymbol`: a Cra from before it shows that folder with no icon and drops it when it saves. Scenario folder-symbol-search. Settings ▸ Design ▸ Sidebar ▸ "More folder icons" (Cra's own, Discussion #915, off by default) goes past Arc: Change Icon… opens a tab's Emoji \| Icon picker, as a group's on Open folders on cards does, its Icon tab the folder grid above; Inside Folder \| Replace Folder under it puts the icon on the folder's front, as Arc does, or alone in the glyph's place, as Dia draws a group's icon; and with Apple Intelligence on, a row of up to 5 symbols titled Apple Intelligence, not Suggested as the category menu's default is, sits over the Icon tab's grid, also in a group's picker on cards. The Mac's model turns the folder's name and tab titles into keywords, the SF Symbol search turns those into at most 12 candidates, and the model picks only among them, so it never names a symbol the Mac can't draw; nothing leaves the Mac (`FolderIconSuggestion`, `FolderIconSuggestionService`). The emoji is saved as `folderEmoji` and the place as `folderIconReplaces`, each only when set. Off, a folder looks as in Arc: an emoji isn't drawn and an icon sits inside the folder, both kept for when it is on (`FolderIconLook`, scenario more-folder-icons). |
| Max: 5-Second Previews | Settings ▸ Max | done | Arc's hover cards on the Mac's Apple Intelligence: Arc's links on Google, X and Hacker News, or Shift on any link (the small card within the site); Arc's prompt, card, timing and share menu (arc-reverse-engineering.md). |
| Max: Ask on Page | ⌘F, Settings ▸ Max | done | Arc's find-or-ask card on the Mac's Apple Intelligence (#393): typing finds, Ask asks about the page with Arc's prompt, quotes with Find on Page, "This page was long, so I read the first N%." (arc-reverse-engineering.md). A link that loads another page in the card's tab leaves the card open with its words, and once the new page has loaded the card searches it for them, as Dia 1.60.1 does; Arc 1.177 closes the card on the new page (`FindAfterLoad`, scenario find-bar-new-page). |
| Max: Instant Links | ⌘T, Settings ▸ Max | done | Shift-Return on a search in ⌘T, on the Mac's Apple Intelligence (#407): the "Searching the web for you…" row with Arc's spinning flower, then the top Google results as tabs, a split or a folder, placed as Arc places them. Only the queries leave the Mac, to the search engine. Differences: counts the phrase states are honoured (Arc ignores them), only the top result opens otherwise (Arc often opens every result on the page), a split holds at most 4 panes, a model that fails falls back to searching the phrase as typed, and there is no Brave fallback: when Google's page can't be read Cra opens Google's results page for that search (one tab, whatever the count), and an incognito space or another engine opens that engine's results page, one per search (arc-reverse-engineering.md). |
| Max: ChatGPT in the Command Bar, New ChatGPT Message ⌥⌘G | ⌘T, ⌥⌘G, Settings ▸ Max | done | Victor asked for it as in Arc (#828, 27 Nov 2026). Off by default; "chatg" + Tab scopes ⌘T to ChatGPT ("Ask ChatGPT  Tab", pill in Arc's #75A99C, "Send a Message…"), a question gets the "Ask ChatGPT" row third, ⌥⌘G opens the bar scoped (the plain bar when off). The message opens chatgpt.com/?q= as a new tab, as a site search does; Cra itself sends nothing to OpenAI. Measured live on Arc 1.174 (arc-reverse-engineering.md). Arc 1.174's own Return in that scope opened nothing in two tries (presumably a remote gate), so where it opens follows Arc's other site searches. |
| Focus on a space from the command bar | ⌘T, typing a space's name | done, plus word starts (Cra's own) | Arc lists "Focus on <space>" when the typed text starts the space's whole name. Seen in Arc on 5 Dec 2026: "RT" lists the web search first and Focus on RT second, and "RT " (a space after the name) lists Focus on RT first; with spaces RNDM and RNDM EU, "RNDM" lists both after the search, and "RNDM " lists the exact name first. Cra lists the row first and selects it once two letters name a space, with or without the space after it (#911), also before a tab whose address the text completes; before a command the text names ("library", Open Library…) only with a space after whole words of the name ("library ", but not "print " for Printing). Cra goes past Arc: each typed word starts a word of the name, in order, from its first word, so "lo s" and "lo spac ne" find LONG SPACE NEME. A word from inside the name ("space") never puts that space first, so a search that shares a word with a space keeps Return. With several matches the exact name wins, then the shortest (`CommandBarRanking.leadingSpace` and `firstRow`, scenario command-bar-space-first). |
| Empty card / New Tab: the home page (*Cra's own, after Dia*) | a window with no tab, ⌘T | done | Victor asked for it (4 Dec 2026): Arc leaves the card of a window with no tab blank, and so does Cra with New tab opens ▸ Command Bar, the default, its ⌘T Arc's bar there too (Victor, 12 Dec 2026, scenario `command-bar-empty-window`). With Home Page Cra draws its home page there (`HomePage`): a search and, once turned on, a row of the sites added to it (right-click ▸ Add Website…; only those, nothing from history, centred however few: `HomeSites.row`, Victor 11 Dec 2026; right-click ▸ Sites for This Space Only gives the space a row of its own, starting as a copy, #1920, `HomeSpaceSites`, scenario `home-page-space-sites`), drawn as Rise, Victor's pick of five (5 Dec 2026): the Cra mark rising from behind a tall bar, a light round the bar, the sites as a row of small cards under it (`RiseLayout`, `HomeMark`; springs in `HomeMotion`). A click, a letter typed or ⌘T opens the window's own command bar in the page: its field takes the keys there and its rows grow in the page, no panel. Settings ▸ General ▸ "New tab opens": Command Bar (Arc's, the default) or Home Page, where ⌘T makes a New Tab that shows the page, as Dia's ⌘T does; Escape with nothing typed closes it, and a New Tab left empty closes when another tab is selected. A split's empty pane keeps Arc's bar. Scenario `home-page`. |
| Card for old tabs (*Cra's own, after Dia*) | the bottom of the sidebar; Settings ▸ Profiles ▸ Ask to clean up tabs | done | Arc never had it; Dia 1.62's card is the model: "24 tabs haven't been touched in a while", Not Now, Clean Up Once, Clean Up Daily, and Don't Ask Again after one earlier Not Now. It shows when 10 or more Today tabs of the Space the window shows were not looked at for 24 hours, only in a profile whose Archive tabs after is 7 days or longer, or Never: at 12 or 24 hours the archive takes those tabs first. Clean Up Once archives them, and the old empty tabs that the card does not count, as one Clear, which ⌘Z brings back; Clean Up Daily does the same and sets the profile's Archive tabs after to 24 hours. Not Now and the ✕ hide it in that Space, in every window, for the time of the row under Archive tabs after: Once a day, Once a week or Never, which a new profile starts at, so the card shows only once somebody turns the row on; the row shows only where the card can show. Here Cra differs from Dia: the card sits at the bottom of the sidebar, where the update card shows, not at the bottom right of the page, and it takes no keys (`OldTabsCard`, `OldTabsCardView`; scenario `old-tabs-card`). |

## 2. Menu bar and shortcuts

Arc's actions (Settings ▸ Shortcuts, 106 rows) that Cra has no action for:

| Arc action | Arc shortcut | Cra |
|---|---|---|
| Collapse Pinned Tabs (View) | — | done |
| Reveal Tab in Sidebar (Tabs) / Reveal Current Tab: with the address in the sidebar, a ring ↑/↓ walk, Return opens (#1387) | ⌃Space | done |
| Reset all tabs in this Space (Tabs) | — | done |
| View Archive… / Clear Archive (Archive menu) | — | done | Clear Archive asks first in Arc's words, from the menu, the command bar and the Library's Archived Tabs button; Cancel keeps the archive and its Filter (GitHub #2320, item 01, scenario `clear-archive-asks`). Return confirms and Escape cancels, over Arc's archive box. |
| View History (Archive menu) | ⌘Y | done | Chromium's History page in a new tab of the space in use, so its profile's history (GitHub #590, `HistoryPage`). Arc 1.172's MainMenu.nib: action `viewHistory`, selector `showAllHistory:`. Until #590 Cra's ⌘Y opened the archive, which is View Archive…. In an empty Little Window it opens there, the card growing with its top-right corner in place (#2320, giladgd's recording; scenario little-window-history) |
| Collapse All Folders / Expand All Folders | — | done |
| Next Tab / Previous Tab, second binding | ⌘} / ⌘{ | done |
| Go Back / Go Forward, second binding | ⌘← / ⌘→ | done | Bound since the first build; as in Chrome they act only when the page leaves the key alone (a text field keeps ⌘← for the line start). |
| Developer Tools, second binding | F12 | done |
| Go to last Sidebar Item | ⌘9 | done |
| Switch to Split View 1–4 | ⌃⇧1…4 | done |
| Add Right Split / Add Bottom Split | ⇧⌘↑ / ⇧⌘↓ (Cra's own keys, none in Arc) | done | View menu and the command bar: the new pane opens right beside the focused one, where a page dropped on that edge goes (`SplitDropProposal.beside`). Below a pane of a side-by-side split, or beside one of a stacked split, needs Links ▸ "Stack panes in a split". Cra takes the keys before the page (YouTube Shorts keeps every arrow press, #2807), except while a page's text field has them. |
| Focus Pane Left / Right / Up / Down | ⌃⌘← → ↑ ↓ (*Cra's own*) | done | The pane on that side of the focused one; beside a stack, the stacked pane used last (`SplitPaneFocus`). It doesn't wrap. Outside a split a page keeps the keys. |
| Expand Current Split | — | done | View ▸ Expand Current Split and the command bar ("expand", "maximize"), no default shortcut, as in Arc 1.172.2 (measured live 11 Nov 2026, docs/arc-reverse-engineering.md "Expand Current Split"). The focused pane takes the window and the others keep the 220 pt minimum, stored as width factors 1 and 0; laid out in one frame. Cra's pane minimum went from 200 to Arc's 220 pt with it. |
| Drag a tab onto the page to split | drag a sidebar tab over the page | done | Arc 1.173.1, measured with real drags (13 Nov 2026, docs/arc-reverse-engineering.md "Drag and drop"): on a lone page the nearest edge opens an empty pane there, left or right side by side, top or bottom stacked; in a split a pane's sides (a fifth each) and the gaps open one between panes, and a pane's middle rings it to be replaced (it goes back to the sidebar). Nothing next to the sidebar (40 pt), no fifth pane. The page shows the tab from before the press while the drag offers a split, and the drag image is Arc's dark card. *Cra's own (Victor, 13 Nov 2026, #419):* a page's link does the same near a pane's edge (60 pt), never replaces a pane, and leaves the rest of the page to the page; Arc takes no link there. Not measured: how far in a pane's edge reaches in a split (Arc: past 20 pt, short of a quarter), the region's colour on light themes. |
| Drag a pane by its toolbar to rearrange a split | drag a pane's toolbar over the panes | done (*Cra's own*) | The pane lifts out as the card a dragged tab has, an empty place shows where it would land and says so ("Add Bottom Split", with "Stack panes in a split" on, as for a dragged tab), and the others slide to make room (`SplitPaneMove`, `SplitPaneSlide`). A pane's middle takes its place; the top or bottom of two panes turns the split the other way; with three or more, a pane's top or bottom stacks (Links ▸ "Stack panes in a split") and the side of a stack opens a column. Nothing is stored until it is let go; Escape, or letting go outside the panes, puts it back. Swap Panes slides the same way. Scenarios split-pane-move, split-swap-slides. |
| Hold a dragged tab at the sidebar's edge to change space | drag a sidebar tab to the sidebar's left or right edge and hold it there | done | Arc's `TablistEdgeDragController` (fields `timer`, `proposedDirection: Direction` = `next`/`previous`, `lastDragPosition`, `switchThreshold`, read from its Swift metadata 17 Nov 2026) pages the sidebar while a tab is held at its edge (#499, a user's muscle memory from Arc). Cra (`SidebarEdgeDrag`): the right edge, from 6 pt inside the sidebar to 30 pt over the page or past the window, pages to the next space and the left edge to the previous one, every 0.5 s the tab stays, stopping at the first and last space; the drag goes on in the new space's list. A two-finger swipe under a drag stops at the same ends: the Library and New Space take no dragged tab, so neither opens (`SidebarSwipeEnds`, scenario sidebar-drag-swipe-ends; not measured in Arc). Not measured: Arc's `switchThreshold` (0.5 s is Cra's space-icon wait), the band's width, whether Arc wraps past the last space, any highlight at the edge. |
| Open Extensions | ⌘E (hold ⌘, tap E to step through, let go to open: #709) | done |
| Show Little Arc "Open In" Menu | ⇧⌘O | done |
| Open Little Arc or Peek in… | ⌘O | done | 11 Nov, Arc 1.172.2: Tabs ▸ "Open in <space>" after Pin Tab, with the space's icon, shown only while a Little Window or Peek is in front, out of the Window menu; ⌘O moves the page there at once (the picker is ⇧⌘O). On 9 Dec, Arc 1.176.1 showed “Open in Personal” as plain text in the Little Arc toolbar and added the Space’s 🏠 emoji in Tabs. Cra also uses a text label in the toolbar and shows the destination Space’s configured icon in Tabs. Settings ▸ Shortcuts lists it under Tabs as "Open Little Window or Peek in…". |
| Network Inspector | — | *skip* (DevTools has it) |
| Exit | ⎋ | n/a |

Naming differences (Cra → Arc): "Close Tab" → "Archive Tab" for ⌘W in Shortcuts; "Go to Space N" →
the space's name ("Victor ⌃1"); "Hide Sidebar" → "Show/Hide Sidebar" in Shortcuts; Tabs menu
"New Folder" → "New Folder…"; File gains "New Profile". Spaces has Arc's "Edit Theme…" and "Rename Space" where
Cra had "Edit Space…" (30 Nov 2026), and the command bar finds them by its words ("theme", "emoji", "edit space").
Spaces ▸ Lock Space… ⌃⌘L and Remove Space Lock are Cra's own (Discussion #929). Lock Space… reads Lock Space Now or
Unlock Space… once the space has a lock, and Remove Space Lock shows only then.

Behaviour difference: ⌘W (Archive Tab) shows the newest tab the window showed before that is still loaded in the space,
walking back past tabs already closed, for Today and pinned tabs as for Favorites (#870). Arc goes back one step only, so
a second ⌘W in a row lands on the Today neighbour or, for a pinned tab, on nothing (#1443, Victor 9 Dec 2026).
Before that walk, ⌘W on a Today tab follows Arc 1.177 and Dia 1.60 (10 Dec 2026): it shows the first tab a link in it opened
(a ⌘-click) that is still open, and on such a tab it goes back to the tab the link was clicked in (CloseSuccessor.next).

## 3. Right-click menus

| Where | Arc items Cra lacks |
|---|---|
| Today tab | all done, in Arc 1.173.1's order (GitHub #600): Customize Page… opens the site's Boost editor; Archive Other Tabs and Archive Tabs Above are the ⌥ rows. Cra keeps Use Page Title and Use Site Icon (no other way in) |
| Pinned tab | all done, in Arc 1.173.1's order (GitHub #600): except Edit Pinned Page ▸: Cra lists its Edit Pinned URL… and Replace Pinned URL with Current flat, right after Rename… (#76, asked again on #600). Remove Pin archives the tab as Arc's does |
| Favorite | all done, in Arc 1.173.1's order (GitHub #600) except Share ▸ (http pages only) and Move to ▸ Profile (shared favorites only). Remove Favorite archives a space's own favorite (Arc deletes it; Library brings Cra's back); ⌘Z right after puts either kind back in its place, as Arc's undo does (#806). Cra keeps Tile Color ▸ and Use Site Icon |
| Split | all done, in Arc 1.173.1's order (GitHub #600): Share Split View… (Arc's warning sheet, a crabrowser.app link like Share Folder…), Change Icon… (Arc's Emoji / Icon picker; the row then shows the icon and "N Tabs"), the pane submenus' Share ▸, and Archive Other Tabs / Archive Tabs Below / Above in Today. Archive Tabs Above and Other Tabs are the ⌥ rows. The toast after Share Split View… is Share Folder's ("Copied Folder URL"); Arc's couldn't be seen offline |
| Space header / empty sidebar | done except Share Space… (*skip*), in Arc's order. Lock Space… and Remove Space Lock are Cra's own (Discussion #929). Arc 1.176.0 (a 2x capture, 30 Nov 2026): a right-click under the sidebar's rows opens the header's menu, row for row, and Cra's does since (it had New Tab, Clear Today and Edit Space… there). Rename Space… from it, the top bar, the dock and the Library opens Arc's `Rename “<name>”` dialog (SpaceRenameDialog); the header's own ••• and right-click rename in place, as Arc 1.171's did, and so does one click on the name of a space with nothing pinned, as Arc 1.176.0's does; on a space with something pinned a click on the name folds and unfolds the pinned tabs, as in Arc 1.176.0, and a double-click there renames (Cra's own, kept over Arc 1.176.0's two folds, 4 Dec 2026). Cra keeps Search Engine ▸ (#306), and with one space Hide Space Header after Manage Spaces…; Show Space Header is there while the header is hidden (one space, or Settings ▸ Tabs ▸ Space header off), and turns back on whichever hid it. Change Space Icon… then goes from the list's and the top bar's menus (no icon on screen to point at), and stays on the dock's and the Library's. A card's ••• on the Library's Spaces page leaves out Manage Spaces… and its separator, as Arc 1.176.0's does (30 Nov 2026): Export is followed by Delete Space. An existing space has no Edit Space sheet any more; a New Space sheet stays for an incognito or Blank Window |
| Folder | Paste as New Tab, Turn "…" into Space, Copy All Links, and Arc's order (New Nested Folder… is Cra's New Folder Inside). Move to ▸ done (GitHub #662): every space, ✓ on its own, New Space…; the folder and everything in it goes to the end of that space’s Pinned. Arc 1.174's folder menu, read over AX on an offline copy (21 Nov 2026): Share Folder… ─ New Nested Folder…, Turn “…” into Space, Copy All Links, Copy All Links as Markdown ─ Change Icon…, Rename… ─ Duplicate, Move to ─ Delete; Cra's Move to ▸ sits where Arc's does, last before Delete. Share Folder… done (GitHub #357): Arc stored the folder on arc.net; Cra's crabrowser.app/folder link carries it after the # (FolderShareLink), so nothing is stored and the server never sees it. Same toast, "Copied Folder URL", after Arc's "Send this Folder to anyone" warning (AppDialog.shareLink, #356) |
| Toolbar address | Share ▸ (in the Site Control Center), Disable Shared Quotes (arc.net); the rest done. Blocked pop-ups (GitHub #357): Arc keeps Chromium's list (hasBlockedPopUp, showBlockedPopups) but its button wasn't seen yet; Cra shows Chrome's crossed-out window before the sliders, or "Pop-ups Blocked" under the sidebar's address, with Chrome's list and Always Allow as a menu |
| Library button | Show media ▸ Documents, Desktop, Screenshots, Arc Captures, Downloads (Cra has them on the Library rail's Media button; Screenshots there also decides whether new screenshots join the downloads list) |
| Page on Safari's engine | all done (GitHub #2209): WebKit's own menu on a page is Back and Reload; a page on Safari's engine (a DRM service, or a site moved there) shows the rows a Chromium page's menu has, Back, Forward, Reload \| Save As…, Print… \| View Page Source, Inspect, Back and Forward greyed with nowhere to go. Cast… is Chromium's and stays out. Menus on a link, image, selection or field stay WebKit's (`WebKitPageMenu`, scenario `webkit-page-menu`). |
| Back / Forward | done (GitHub #416): Arc's BackForwardList menu, its ArcMenu hung under the button, tail up on the button's centre, 10 pt below it; one 40 pt row per page that way (favicon 16 pt in, a 14 pt grey square for a page without one, title 40 pt in, 13 pt medium cut to 160 pt), the nearest first, at most 12 (Chromium's cap, not seen in Arc). Checked against Victor's Arc 1.172.2 live (13 Nov 2026): a right-click on the toolbar's ← and on the sidebar header's → opens it, so does a press held about 0.8 s (Arc 794–848 ms to the window, Cra 782–790 ms) and the release then doesn't navigate; a ⌃-click is a plain Back/Forward. Arc's window is 6 pt larger all round for a soft drawn shadow with no rim (232 × 74 pt for one row). History from DevTools Page.getNavigationHistory; WebKit pages answer it from their backForwardList |

## 4. Settings

The window is Arc's since GitHub #372 (684 × 650 pt, eight tabs in a toolbar, measured on Arc 1.172.2: see "Arc Settings window" in
arc-reverse-engineering.md). Arc's seven tabs after Account are Cra's in Arc's order; Cra's first tab has the member card, sync and Share Cra in Account's place (no account) and carries the user's first name, and
Privacy and Extensions follow Advanced. Tabs, Plugins and Performance have no tab: their rows sit in General, Extensions and Advanced.
Cra's own, not in Arc (Discussion #1089): a magnifier at the title bar's right end, ⌘F, and "/" outside a text field put a search field in the
tabs' place; every word typed has to start a word of a row's name, details, section or tab (`SettingsSearch`), and a
picked result opens its tab scrolled to the row, lit for a moment. The index is generated from the panes
(`scripts/settings-index.py`; scripts/test.sh fails when it is stale).
Also Cra's own, where Arc's window is fixed (Discussion #2138): its edge can be dragged to make it taller, never shorter
than it opens (650 pt), and its width stays. It keeps that height until Cra quits (`SettingsWindowFrame`, scenario `settings-window`).

| Arc tab | Rows Cra lacks |
|---|---|
| General | Previews Settings… lists all seven of Arc's previews in its order (#376). Outlook Mail and Calendar read with the page's own sign-in (a hidden Outlook page's own service requests), not Arc's Microsoft Graph sign-in; Notion Calendar shows the profile's Google calendar, as Arc's does. Live Calendar in the Calendar favorite's menu, as in Arc; Block Cookie Banners done, under Privacy |
| Profiles | "New documents" app (GitHub #375); Search engine, Archive tabs after and Download location are on each profile's card (the engine and the archive time are each the profile's own, as in Arc: GitHub #1057 and #693; a space's own engine, #306, still comes first, and a line under Search engine names each space that searches another engine, with Reset: Cra's addition, #2481; the engine menus also offer Startpage, which Chromium's built-in list lacks: Cra's addition); Privacy, Passwords, Credit Cards, Notifications and Clear Browsing Data done. Every profile can be renamed, Default too (GitHub #666), and Chromium calls it the same: Arc keeps its names in Local State's profile list (`profile.info_cache`), Cra writes each loaded profile's `profile.name` pref, which Chromium copies there (ChromiumProfileNames) |
| Max | "Automatically enable future Arc Max features" has nothing to enable yet |
| Shortcuts | (Recording on a row's key chip, the red mark and tooltip on keys two actions share, the centred 684 pt pane and the big key's face done, GitHub #2156.) (The choice per shortcut of Cra or the website done, GitHub #374: Arc's pop-up and lines with Cra for Arc, saved as `priority` on the action's chords in keybindings.json. Each action Arc has starts at Arc's own priority, read row by row in Arc 1.178's Settings ▸ Shortcuts (GitHub #2135): Use Both for Hide Sidebar, Hide Toolbar, Add Split View, Close this Split Pane, Developer Tools, Inspect Elements, Pin/Unpin Tab, Print, View Source, Join Meeting, Toggle Developer Mode and Reveal Tab; Prefer Websites for Go to Tab and Space 1 to 9, Next and Previous Space, Settings, Blank Window, JavaScript Console, Library, Clear Today and History. Go Back and Forward stay Prefer Websites: Cra keeps one priority per action and Arc's ⌘← and ⌘→ alternates prefer websites. Cra's own actions keep their former defaults (the formerly reserved ones Prefer Cra, the rest Prefer Websites). The menu's order, Prefer Cra / Use Both / Prefer Websites, is Arc's `priority` declaration order from the binary, not seen in Arc's open menu. Use Both: a press the page doesn't hand back within 0.2 s counts as kept, Cra shows Arc's "[⌘S] again to Hide Sidebar" with "Edit the shortcut ↗" under it (seen in Arc, #2135) and takes the next press while the toast shows; a later answer runs the shortcut and takes the toast away. A page never keeps Quit, Hide, Hide Others or Minimize (Arc measured for ⌘Q and ⌘M), and keeps ⌃⌘F only to enter full screen, as in Arc (GitHub #480, PR #485)) |
| Links | ("Open Little Arc when clicking on links with ⌥⌘ held" done, GitHub #373, as "⌥⌘-click opens a Little Window". On by default, as Arc's (Victor, 16 Dec 2026, GitHub #1771): it was off from #373 because since 0.1.38 a ⌘⌥-click opened Split View (#298, Chromium 156's split view click), so a settings file saved while it was off by default turns it on once; off, ⌘⌥ is Split View again. The link preview says "in a Little Window" while ⌘⌥ is held, where Arc says "in Little Arc"; see `LittleWindowTrigger`); Archive Little Windows after done. Cra's own, not in Arc: "⌘-click Expand opens in the tab" (GitHub #380, off by default as Victor asked, 12 Nov 2026), a ⌘-click on a Peek's Expand loads the page in the tab the Peek came from (`PeekExpand`); a plain Expand's tab goes right below the tab the Peek came from, after the tabs that one opened, as Arc puts it and as a page's tab in front goes, whatever "Open background tabs below the current tab" says (GitHub #2201, from the reporter's Arc recording; it went to the top of Today; `LinkTabPlacement.peekExpandSlots`, scenario `peek-expand-below-source`); Split View's "Middle-click a link in a split to add a pane" and "More than four panes in a split" (GitHub #498, both off by default as Victor asked, 18 Nov 2026; `LinkSplitClick.middleClickAddsPane`, `SplitPaneLimit`); "Open background tabs below the current tab" (GitHub #532): with it on, a link opened behind the page (⌘-click, middle click) goes right below it, after the page's list, the tabs it opened and the tabs those opened (`LinkTabPlacement`), as Arc 1.177.0 and Dia 1.60.1 read A, 1, 1a, 1b, 2, 3; once a tab in the list closes, the tabs it opened end the list, so the page's next link goes right below it, above them, as Arc 1.177.0 puts it (Dia 1.60.1 puts it after them; both measured 10 Dec 2026). From a pinned tab or a favorite the first link goes where new tabs go, and each later one after that list while the list is still where new tabs go (`LinkTabPlacement.listWhereNewTabsGo`): Arc 1.177.0 read 1, 2, B in Today for two links from a favorite (11 Dec 2026), and 2, Z, Y, X, 1 when the new tabs X, Y and Z had opened above link 1 of a pinned tab or a favorite (14 Dec 2026; Cra read Z, Y, X, 1, 2 before). With "New tabs at the top" off the rule holds at the bottom. Arc has no such setting: Arc 1.176.0 measured 29 Nov 2026 (PR #953), three ⌘-clicks on a Today tab opened below it in click order. So it is on by default, as Arc places every link's tab, and a settings file saved while it was off by default (Victor's call, 18 and 30 Nov 2026) turns it on once; off, these tabs go where new tabs go. Both paths read the setting each click (BrowserManager harness `backgroundTabsBelowCurrentCase`). "Websites that open links" (GitHub #1103, Victor, 3 Dec 2026): a site that asks to open a kind of link (Gmail for email links) asks on Cra's card with or without a click, gets those links from pages, new tabs and other apps once allowed, and Websites… lists and removes them (`LinkHandlerSites`, scenario link-handler-sites); Arc 1.175 showed no card and sent mail links to macOS |
| Advanced | Shared Quotes (arc.net); "Show full URL when Toolbar is enabled", "More Settings…" and "Reset Translated-site Prompts" done (GitHub #373); Export Data done (GitHub #1200): the button at the row's trailing edge, Arc 1.176.1's Markdown of every space and tab (`ArcDataExport`, matched byte for byte against a real Arc export), saved as "Cra Data Export.md" |
| Icon | Cra has its own icon picker, a departure from Arc's: Arc's Icon tab is one radio list of whole icons, and Cra's composes one from two parts (GitHub #1399). Under a large preview of the icon in use, a row of marks (the C in Segments, Original, Mono or Violet) and a row of backgrounds (Auto, Sand, Silver, Midnight, Blue, Violet, Forest, Amber, Coral) each pick their part, every mark going with every background; Auto, whose tile shows half of each, is Sand while macOS is in Light and Midnight in Dark, and the others keep their background in the Dark icon style too: 32 icons and the four on Auto, each an Icon Composer icon the Dock draws in the system's icon style on macOS 26 and later (`AppIconComposition`, scenario app-icon-composer). The five that shipped before keep their ids, so a saved Midnight, Mono or Violet stays picked. Arc's own set, redrawn around Cra's C, follows as Ready-made with Cra's own scenes Arcade and Landscape (#2511), then the user's own image. The pick shows in the Dock (and the Dock tile plug-in after Cra quits). Unlike Arc's AppIconApplier it never goes on the app itself, so Finder, /Applications and Launchpad keep Cra's own: Finder's custom icon on the bundle breaks the app's signature (GitHub #724; 0.1.54 and 0.1.55 did it as Arc does; AppIconBundle, scenario app-icon-signature) |

Cra's own, not in Arc (GitHub #999, after Dia 1.58.1's "⌘-clicking links creates tab groups", Victor 30 Nov 2026):
Settings ▸ Links ▸ "Group links you ⌘-click", off by default. A link ⌘-clicked (or middle-clicked) in a loose Today tab
makes an open folder "Group N" in that tab's place with the tab and then the link's in it; further links from a tab in
it go after that tab's list, the tabs it opened and the tabs those opened, as Dia 1.60.1's group reads A, 1, 1a, 1b, 2, 3
(`LinkTabPlacement.afterList`). Once a tab in it closes, the tabs it opened end the list, so A's next link goes right
below A, above them, as Arc 1.177.0 puts it in Today; *Deviation from Dia:* Dia 1.60.1's group puts it after them
(measured 10 Dec 2026). Down to one
tab it goes away and that tab is back in its place; renamed, or given a folder inside it
by New Folder Inside or a drag (`LinkGroupFolder.taking`), it stays. Unlike other folders it lives in Today, as Dia's do
(`LinkGroupFolder`, `SidebarItem.linkGroup`, scenario link-group-command-click).
From a pane of a split in Today the whole split takes the tab's place, as one row, and the link's tab goes below it in
the group (#1339, `LinkGroupFolder.row(of:)`, scenario link-group-split-command-click).
Links ⌘-clicked in a pinned tab or a favorite (brady-sewall on #999, Dia 1.58.2 measured 30 Nov 2026, the same for both):
the pinned tab or favorite stays where it is. Its first link opens loose where new tabs go; the second makes "Group N" in
that tab's place with both; later ones go after the list of the newest tab it opened in the group, as Dia 1.60.1's group
reads 1, 1a, 1b, 2, 3 (`LinkTabPlacement.listEnd`). The group goes at one tab like the others, and the tab
left over doesn't wait for a second link again (`LinkGroupFolder.gather`, `SidebarItem.linkGroupSource`, StoreTests
`pinnedLinkGroupsGather`, scenario link-group-pinned-command-click). Which tab waits isn't saved, as nothing shows it.
Max ▸ Tidy Group Names (Cra's own, Victor 3 Dec 2026), off by default: a link group still called "Group N" gets a name
from its tabs by the Mac's Apple Intelligence model once two of them have titles, the way Tidy Tabs names a group. The
name is Cra's, so the folder stays a link group (it still gathers links and goes at one tab); a group someone renamed is a
plain folder and never asked about (`LinkGroupNames`, `TidyGroupNamesService`, scripts/test-tidy-group-names.sh,
scenario tidy-group-names).
Max ▸ Add emoji to new tab groups (Cra's own, after Dia, whose cloud AI picks a group's emoji), off by default, beside
Tidy Group Names and dimmed while Apple Intelligence can't run: on Open folders on cards a group in Today that first
holds tabs from two or more sites gets one emoji, once, that the Mac's Apple Intelligence model picks from its tab
titles, two seconds after, so the pages have their titles. The model gets the titles and nothing else, and nothing
leaves the Mac. Tabs that join or leave later do not change it, an icon the person picks in Change Icon… replaces it,
and a group that held two sites when Cra started, or when the switch came on, is not new. A ⌘-click group, a Tidy Tabs
group and a live folder get none: they show their first tab or keep their glyph. A folder in Pinned gets none
there, where it shows its first tab's logo; let go in Today it is a new group there, and so is a ⌘-click group that
becomes the person's, by a name typed or a group put inside it. Without Apple Intelligence a group shows its first
tab's logo (`GroupEmoji`, `GroupEmojiService`, scenarios tab-group-emoji and tab-group-emoji-off).
Max ▸ Add color to new tab groups (Cra's own, after Dia's colors), off by default: on Open folders on cards, a group at
the top of its list (a person's, a ⌘-click group, a Tidy Tabs group) that first holds tabs from two or more sites gets one
of Dia's colors once. Each tab's toolbar color, once a reading of the page the tab shows has stored it (not the last
site's, which a tab keeps while its next page loads, until a page that loaded behind is on screen, and until the reading
comes back, which can fail), or else its icon's main color, maps to the nearest of Dia's 7 in OKLCH's hue and chroma;
greys, near-whites and near-blacks give none. With one candidate that is the color; with more, the Mac's Apple
Intelligence model picks one from the tab titles, and an answer outside them, a failure or a timeout gives the one most
tabs gave. It writes only over no color, and tabs that join later change nothing; a group inside a group inherits
(`GroupAutoColor`, `GroupAutoColorService`, scenario tab-group-auto-color).
Here Cra differs from Arc, whose folders have no color and whose Max has no such row, and follows Dia: the colors are
Dia's, and a pick from the group's menu replaces the color given, as it replaces any group color.
A ⌘-click group's header offers Tidy's ✕ under the pointer, on cards and off, as Dia's group header does (Discussion
#1104): it archives the group's tabs and the group goes with them, while a pinned tab or favorite its links came from
stays (scenario link-group-close). One ⇧⌘T or ⌘Z right after it builds the group again as it was, in its place, with its
tabs in their order, open or closed as it was, the tab that was open in front, as Dia does; the same after the ✕ on a
Tidy Tabs group. After Delete Folder, ⇧⌘T does what Arc 1.176.1 does (measured by Victor, review of #1207): the first
press brings the folder back alone in its place, with the folders inside it and no tab, and takes no tab out of the
Archive; each later press puts one tab back into its folder. A split inside comes back on the press that reaches one of
its panes, with its panes, since a split stands only with two. ⌘Z brings the folder back with its tabs at once, as in
Arc. A ⌘-click group of two that goes at one tab when the other closes (its row's ✕, ⌘W, its menu) comes back the same
way: one ⇧⌘T or ⌘Z builds it again in its place with both tabs, the one it left loose back in it. Cra keeps what it
needs until it quits; the Library brings a tab back alone, as before, and a page's "Leave site?" Cancel during the ✕
drops the group's record (`ReopenClosedGroup`, StoreTests `reopenAndUndoBringBackAClosedGroup` and
`reopenAndUndoBringBackACommandClickGroupThatWentWithItsTab`, scenario link-group-reopen).

Cra's own, not in Arc (after Dia, pending Victor): Settings ▸ Links ▸ "⌥⇧-click opens tab in group", off by default. A
link ⌥⇧-clicked in a tab of a group opens as a tab in that group, behind the page, as a ⌘-clicked one opens, and no
Peek opens. It goes where new tabs go: the group's top with Settings ▸ Tabs ▸ "New tabs at the top" on, its end with it
off. Every kind of group counts, pinned ones too and at any depth; a split's pane opens it in the split's group. From a tab in no group, a favorite or a live folder's tab, a ⌥⇧-click stays a Shift-click (a Peek, as
in Arc), and ⇧ alone is always one. Chromium reports a ⌥⇧-click as a Shift-click with no keys, so the keys are the
click's own (`GroupLinkClick`, scenario tab-group-option-shift-click). The rule works with "Open folders on cards" on or
off.

Cra's own, not in Arc (pending Victor): Settings ▸ Links ▸ "Keep links in pinned folders", off by default. A link that a
tab in a folder in Pinned opens in a new tab (a ⌘-click, a middle click, a target=_blank link, the page menu's Open Link
in New Tab) opens in that folder, right below the tab it came from after the ones it opened before (as a Today tab's
links line up, and as Chrome and Firefox place a link's tab), not in Today as Arc puts a pinned tab's links (#999). It
wins over "Group links you ⌘-click". A loose pinned tab, a favorite and a live folder's tab keep Arc's rule
(`LinkTabPlacement.inPinnedFolder`). New Tab in Group (⌥⌘T) is offered with "Open folders on cards" off as well, so a
new tab opens in the open tab's folder, a pinned one included, from the keyboard.

Cra's own, not in Arc (Victor's yes, 22 Dec 2026, #2420): Settings ▸ Tabs & Links ▸ Behavior ▸ "Open pinned tabs in Today",
off by default. A plain click on a pinned tab opens its saved page in a new, selected Today tab, every time, also with "Reuse
existing tabs" on, and the pinned tab stays as it was. A click with ⌘, ⇧, ⌃ or ⌥, a favorite and a pinned split keep Arc's
click. A pinned folder's menu starts with Open All in New Tabs, with the switch on or off: its saved pages, nested folders'
too, open in Today in the folder's order with the first one in front (`PinnedTabOpening`, scenario pinned-in-today).

Cra's own, not in Arc (Victor's yes, 23 Dec 2026, Discussion #2485): the Picture in Picture window shows the subtitles the
site's player shows, above the scrubber while the controls are up. The site's own subtitle switch turns them on and off. They
come from a standard text track, or from the player's own text on YouTube and Prime Video (`PictureInPictureCaptions`,
scenario pip-subtitles). Safari's Engine uses the system's window, unchanged.

Cra's own, not in Arc (Victor's yes, 25 Dec 2026, #2680): Settings ▸ Tabs & Links ▸ Behavior ▸ "Tuck Picture in Picture
away at the screen's edge", off by default. A drag well past the left or right edge, with the mouse or two fingers, leaves a
strip of the window in sight and the video playing; a click on the strip, or a mouse drag of it into the screen, brings the
window back where it was. With the switch off, at the other edges and on a flick that ends short of the edge the window goes
into a corner, as Arc's does (`PictureInPictureTuck`, scenario pip-tuck-edge).

Max ▸ Responsive tab titles (Cra's own, after Dia's demo of Responsive Tab Titles, Josh Miller, 10 Nov 2025), off by
default, beside Tidy Tab Titles and dimmed while Apple Intelligence can't run: a tab title too long for its sidebar row
shows a shorter title of two words or more that the Mac's Apple Intelligence model writes for about that width. A drag
of the sidebar's edge, a live resize of the window or a double click on the edge holds the titles of that window and
asks nothing for them, while another window's rows go on; when it ends, each of its rows changes once, for its final
width. Rows that start to wait together (a launch, a Space shown, the end of a resize) change together when the last
answer of their batch comes, since Josh called the demo "too jumpy". A title that changed is asked for only once it has
been three seconds still, and its row keeps the short title it shows until then; a page that keeps changing its title (a
timer, an unread count, a score) stays on the title it writes, after three changes each within ten seconds of the one
before, until a longer rest starts that count again. A row that goes to another page shows that page's own title at
once, never the short title of the page the reader left. One question per page title and 16 pt width class, kept in
memory until Cra quits, 400 of them at most and the oldest out first, thrown away when Settings ▸ Tabs ▸ Text size
changes the row's font, and never saved. A one-word answer, or one too wide for the row, leaves the row on its page
title, cut as before; a tab with a name of its own or in rename keeps its title, and a hover never changes one: the
width is the row's resting width, from its own bounds and the controls it keeps at rest (the unread dot, a peek badge,
the agent face). The model gets the page title and nothing else, and nothing leaves the Mac (`ResponsiveTitle`,
`ResponsiveTitleBoard`, `ResponsiveTitles`, scenarios responsive-titles-drag and responsive-titles-off). Here Cra
differs from Arc, whose Tidy Tab Titles renames a tab once, when it is pinned, and follows Dia's demo.

Max ▸ Notify Me (Cra's own, not in Arc; Safari has one), off by default: "Notify Me When This Page Changes..." in the
command bar and a tab's context menu asks what to look for and how often (every hour,
day or week). Cra loads the page unseen in the tab's profile (so a page behind a sign-in works), compares its text with the
last snapshot in plain code, and only a changed page goes to the Mac's Apple Intelligence model. A sentence about a price or
another number crossing an amount or moving one way is decided by comparing the number the model copies from the change (a
discount by its size, since a shop writes "-40 %" as often as "Save 40%"; any other number with the page's sign); for
any other sentence the model picks the changed line that shows it and is asked about that line alone; with nothing in particular
to look for it tells new content from noise. A limit the page already meets when the watch begins ("below $300" at $280) is said
at once, and so is one the sentence is edited to. The price and availability a shop states for machines (schema.org offers in JSON-LD or microdata, OpenGraph product
tags) are watched as lines above the text, and an amount that appears beside the price's own unchanged line (an instalment) is not
taken for the price. Of a change too long to show the model whole, it sees the lines that have most to do with the sentence. A
change judged not to be it is remembered, so a page flipping between two states is asked about once per state. A match is a system notification (the page's own line or the amounts compared, or
for any change the model's sentence; a click opens the page), the unread dot on the page's sidebar row
and, with Cra in front, a toast; a change that isn't a match is kept in the watch's history, shown with the others in
Settings ▸ Max ▸ Watched Pages. A watch that fails six checks in a row (over two hours on its backoff) says so once, the same way,
with why: the page asks to sign in, answers with an error, no longer loads; its row says the same. It runs only while Cra does, and never for pages in Incognito or on this Mac or the local
network (`PageWatch`, `PageWatchPolicy`, `PageWatchJudging`, `PageWatchStructured`, `PageWatchService`, scripts/test-page-watch.sh, scenario page-watch).

Cra's own, beyond Arc's "Clear unselected Today tabs" (PR #1612, Victor 13 Dec 2026): once Clear has taken every other Today
tab, the next Clear (↓ Clear or ⇧⌘K) takes the selected tab too, after its page's "Leave site?" if it asks; never one playing sound,
shown in another window or sharing a split or group (`TodayClear.remainingSelected`). Each Clear is one ⌘Z: the background tabs
come back together in their order without switching away from the page Clear kept, the last tab as a closed tab does
(`ArchivedItem.clearBatchID`, `IncognitoClosedTabs.remainingClearBatch`, StoreTests, scenarios clear-today-two-passes-undo,
clear-today-floating-undo and clear-today-undo-with-open-page). ⇧⌘T still brings Clear's tabs back one at a time.

Cra's own, not in Arc (GitHub #1015, Victor 30 Nov 2026): Settings ▸ Tabs ▸ "Switch tabs from behind other apps", off by
default, lets the click on a sidebar row that brings Cra forward from behind another app open that row too, every time
(the row takes the first mouse, `PageFirstClick.sidebarRowTakesClick`). Off, Cra does what Arc 1.174.3 does: that click
only brings Cra forward and the next one switches (scenarios sidebar-row-click-behind and -setting).

Cra's own, not in Arc: Settings ▸ General ▸ "Reopen tabs without switching to them", off by default. A tab closed with the
✕ on its row while another tab was open comes back on ⇧⌘T or ⌘Z in its place without opening, and the open tab stays
open; a tab closed while open comes back open. Off, Cra does what Arc does: whatever ⇧⌘T or ⌘Z brings back opens
(`ReopenClosedTab.Decision.selects`, StoreTests `reopenClosedTabKeepingTheSelection`, scenario
reopen-closed-tab-unselected). Which tab closed unopened isn't saved, so after a relaunch every tab comes back open.

Cra follows Dia 1.60.1 here, not Arc 1.177: after one ⌘W on tabs picked with ⌘/⇧-click, one ⇧⌘T or ⌘Z brings back all of
them, each in its place. Arc brings them back one per press. They come back as the ⌘W found them: the tab that was in front
is in front again, and all of them are picked, so a second ⌘W closes them together again (Cra's own: which tab Dia puts in
front, and whether it picks them, isn't measured). The picks aren't saved, so after a relaunch they come back one per press
(`ReopenClosedPicks`, scenario reopen-closed-tab-picks).

Cra's own, not in Arc (Discussions #988, tronic1983's patches, Victor 1 Dec 2026): Settings ▸ Tabs ▸ "Fit more in a narrow
sidebar", off by default. Favorites keep four columns of tiles at least 32 pt wide, 6 pt apart and square up to the Tab
height's tile; pinned extensions take cells at least 18 pt wide, 3 pt apart, with 16 pt icons, so seven fit one row from
165 pt; the space dock keeps every icon, smaller in a narrower cell, until a space's share drops under 10 pt
(`FavoritesLayout`, `PinnedExtensionGrid`, `SpaceDock`, `TabSize.narrow`). In a wider sidebar the gap
between rows of favorites and the pinned extensions' gaps open to Arc's 8 pt a point at a time, where Arc's tiles and cells
fit in the same rows, so the list sits as high as with the setting off. Off, all three are Arc's as measured.

Cra's own, not in Arc, pending Victor: Settings ▸ Tabs ▸ "Click beside the Library closes it", off by default. With the
Library open, a left click on the page beside it leaves the Library the way its back arrow does, and goes no further:
the page gets the keys, and a link under the pointer doesn't open. A right click or ⌃-click, a click in the Library, a
click that closes a sheet, a popover or the command bar, and the click that brings Cra forward from behind another app
stay as they were
(`LibraryClickBeside`, scenario library-click-beside). Off, Cra does what Arc 1.176.0 does: that click leaves the Library
open, and only its back arrow or Esc closes it.

A pick in the command bar with the Library open: when the window shows another tab or another space right after it, by a row
or by a command such as Restore Last Closed Tab, the Library closes, since it covers the tab list. The row of the tab in
front, a folder's row, a page that fills an empty tab, and Instant Links, whose own row is in that list, close it too.
Anything else leaves it open: a command that shows no other tab, one that opens the bar again (Add Split View; the pick
made there decides), a page opened in the background, in a Little Window or in another app, and an address typed in ⌘L that
loads in the tab in front (`LibraryCommandBarPick`, scenario command-bar-pick-closes-library). What Arc does there has not
been looked at.

Cra's own, not in Arc (GitHub #971, after Dia, Victor 30 Nov 2026): Settings ▸ Tabs ▸ "Open folders on cards", off by
default, puts an open folder and its rows on a rounded card in Dia 1.58.1's own colours (white 12 % on dark spaces,
black 7 % on light ones, a 10 % hairline edge, no shadow, 10 pt corners, measured on a running Dia 30 Nov 2026); a folder
open inside it gets a card of its own that starts where its parent's rows start their fill, a level (20 pt) further in,
and ends a pad inside it on the right, as Dia's group inside a group does (`SidebarFolderCards`). A Tidy Tabs group sits
on a card too, its tabs one level in, behind the folder glyph; a click on its header opens or closes it as one on a
folder does, and it is open until a person closes it (windows.json's `collapsedTabGroups`), so a group made before the
switch was turned on starts open (#1093, Victor 2 Dec 2026, `TabGroupCards`, scenario tab-group-cards). On cards every
folder's and group's header is Dia's: its glyph, the name in semibold at the tabs' text size, and a chevron 4 pt after
the name, ⌄ open and › closed, with no tab count under the pointer (`TabGroupCards.header`, scenario tab-group-header).
The chevron's size, weight, tone and gap are from screenshots of Dia, not measured on a running Dia. A closed folder or
group is one plain row: its glyph has no peek dots, and the pointer gives it a box, the open folder's card one row tall
(scenario tab-group-closed-row). Its preview, Arc's folder preview, a closed Tidy Tabs group's too, ends in Dia's + row:
it opens ⌘T's bar, and the address typed there opens at the group's end; a live folder's preview has none. On cards a
folder's or group's menu opens with Dia's 8 color swatches (neutral, green, blue, purple, amber, rose, red, orange), the
color it draws ringed, and the color picked tints its card, its name, its chevron and the box of a closed one, which
it draws at rest, as Dia does, where a closed neutral one gets its box only under the pointer; tab titles and favicons
keep their own (`GroupColor`, `TabGroupCards.Header.showsBox`, scenario tab-group-colors). A folder inside a folder
with no color of its own draws the nearest color around it and follows it, and a color picked there is its own, as in
Dia; a second click on a group's own color removes it, which Dia has no way to do. Every swatch, box and name is
measured on a running Dia 1.59 in a dark and a light appearance and drawn in Display P3, as Dia draws it: a box is the
color's own tone laid over the space at its own share, about 15 % on a dark space and 12 to 19 % on a light one
(`GroupColor.look`). A name under 3 : 1 on its card keeps its hue and gets lighter on a dark space or darker on a light
one, only until it reads (`GroupColor.title`, #1268). Dia's look of a swatch under the pointer is not built. After the 8, Cra's own ring (Victor,
Discussion #915) closes the menu and opens a picker beside the group: a Back button to the menu, a saturation and
brightness square over a hue strip, the color's Display P3 hex, which takes one typed, More Colors… for the macOS color
panel, and under Recent the last 3 custom colors picked, newest first, the group's own first and ringed
(`GroupColorPicker`, `GroupColor.recents`, scenario tab-group-custom-color). A custom color does what the 8 do, a ⌘-click
group's and a Tidy Tabs group's too, and its tones are derived from it by the rules Dia's 8 follow: its box is the color
at full brightness at the median share of Dia's boxes, less where the card would be more colorful than Dia's most
colorful one, and its name takes the OKLCH lightness and chroma of Dia's name nearest it in hue, at its own hue, so a
pure pick draws a name as calm as Dia's; a grey keeps the row's own name (`GroupColor.derived`). When the group's own
color is a custom one, the ring is that color's swatch: it shows the × under the pointer and a click removes the color,
as on the 8 (`GroupColor.ringRemoves`); a second click on it under Recent removes it too. A link that a tab in a group in Today opens behind the page (⌘-click, middle click) goes into that
group, as Dia opens it (2 Dec 2026), from a group a person made, a group in it, a ⌘-click group and a Tidy Tabs group
alike: to its top with "New tabs at the top" on, to its end with it off. A link opened in front still goes right below its source (#1106), and with
"Open background tabs below the current tab" on, its default, so does one behind the page, so the group's top or end
is where it goes with that setting off; a pinned group's links keep #999's rule
(`LinkTabPlacement.inGroup`, scenario tab-group-link-end). A page on Safari's engine places every link it opens in a
new tab as a Chromium page does, these too (`LinkTabPlacement.linkTabSlots`, scenario tab-group-link-end-webkit). Off,
folders stay Arc's flat rows and a Tidy Tabs group
Arc's name over its tabs, always open, with no preview and in no color; a color saved stays for when cards are back,
and only a Tidy Tabs group keeps a link from its tab, where new tabs go in it.
On cards a drag in the sidebar is Dia 1.60.1's (measured 5 Dec 2026): the dragged row leaves the list, the rows behind
it close up, and a gap one row pitch tall opens where it will land, with no insertion line; the rows slide in 0.125 s,
easing out. Over an open folder or group the gap opens on its card, one level in, and the card grows by it; past its
last row the card is back to its size and the gap below it. Over a closed one its row's box slides down over the gap
with the rows, in the group's color, and the drop goes in at the top. An open folder or group leaves with its rows, and
its gap is as tall as its card. The drop is found on the rows where they were, with the same places as before, and a
dropped row shows at once where its gap was (`SidebarDragGap`, scenario sidebar-drag-gap). Over an open folder's or
group's card as drawn, a drop that the rows would put outside it goes into it, at the end nearer the pointer, the
innermost card first, as Dia's box takes it. So the gap opens in the folder or group as soon as the pointer is on its
card, from below and from above, and stays while the pointer moves on the card (Dia 1.60.1, measured 10 Dec 2026;
`SidebarDragGap.keep`, scenario sidebar-drag-gap-group-edges). Between two consecutive open cards as drawn, a drop
opens a gap between them at their parent's level rather than falling into either folder or the end of the list
(#2051; `SidebarDragGap.between`, scenario sidebar-drag-gap-between-cards). With that gap open, the 6 pt under the
upper card go into the upper folder's end, and a band above the lower card into the lower folder at its top, 6 pt for
a dragged folder and 4 pt for a tab (Dia 1.62.2, measured 19 Dec 2026; scenario sidebar-drag-gap-between-cards-bands).
The floating row is Dia's:
the row in the open tab's look, or a folder's box in its color, 83 % opaque, its middle 9 pt above the pointer, 38 pt
high, 2 pt more than the row's own fill, and in the width and indent of the level where it will land, so it narrows
over an open folder's card and widens again past it. It does so in the list under the pointer, also when the drag goes
on into another Space's list at the sidebar's edge or into another window's sidebar (scenario
sidebar-drag-gap-other-list). An open folder floats as its whole card with its rows, at its own size. The gap moves past a tab at the tab's middle, where Arc's line moves; Dia's moves 0 to 12 pt below the tab's top.
Picked tabs float as one stack with their count: the pressed row in front, a card behind it, and a red badge with the
count on its top right corner, and the row names the picked tabs in list order in its title's place, "B, C, D". Up to 4
leave the list and open a gap as tall as all of them, as in Dia; 5 or more fold into the stack, as in Arc: two cards
sit behind the row, it names the first and counts the rest, "B and 11 more", and their gap is one row tall, so the list
moves by one row, not by a row per tab. Folded, the drop is found on the list as it is drawn with the picks folded
(`SidebarDragGap.folds`, `SidebarDragGap.stack`, `SidebarDragGap.stackTitle`, scenario sidebar-drag-picked-stack). Here
Cra differs from both: Arc 1.177 keeps the picked rows in place under a stack
with the count, and Dia 1.60.1 floats the pressed row alone with the count (measured 10 Dec 2026, with 3 picked tabs).
Off cards the drag is Arc's: the same stack with its count and its words floats on the row's own drag card, the picked
rows stay in place, dimmed, no gap opens, and Arc's line shows where they land (`SidebarDragGap.look`, scenario
sidebar-drag-picked-stack).
A link dragged in from a page keeps Arc's line.

On cards a group holds a group, a box in a box, in Today as in Pinned, as Dia's do. A folder let go in Today stays a
group there, also one let go on a group in Today, where Arc unpacks it (`TabGroupEdits.unpacksIntoToday`). A group's
menu has Dia's New Group after New Tab in Group, in place of New Folder Inside: an empty group named Group N, the lowest N
the space has free,
at the group's top, open, its name ready to type, with each closed group around it opened, at any depth
(`GroupNesting`, scenario tab-group-nesting). A Tidy Tabs group holds only tabs and splits and goes into no group, so a
drag offers no such place. A ⌘-click group that gets a group inside it, by New Group or a drag, is the person's from
then on and stays, as a renamed one does (`LinkGroupFolder.taking`). On cards a group in Today or in Pinned shows a
site's logo, not a folder, open or closed: the icon picked in its Change Icon…, which opens a tab's Emoji | Icon picker in place of the
folder symbols, else its first tab's icon as that tab's row draws it, an easel's glyph too; a group with nothing in it
shows a dashed square (`GroupIcon`, scenario tab-group-icon), and the command bar's Show in Sidebar row shows the same
icon. A ⌘-click group shows its first tab too: the tab clicked from when a Today tab started it, and its first link when
a pinned tab or a favorite did, not that tab's logo, as the tab is not in the group. Dia 1.61.0 shows its plain group
glyph, no site's logo, on a ⌘-click group from a pinned tile or a Today tab (measured 11 Dec 2026); Arc 1.177.0 makes no
⌘-click group, and opens the links loose at the top of Today. The icon picked is
saved as sidebar.json's `groupIconKey` only when set, so a Cra without it reads a plain folder, and Remove in the picker
goes back to the logo. Such a group's menu has no Icon Color ▸, which tints the folder glyph; the color saved stays for
when cards are off. A live folder keeps its glyph with its service's mark, and a Tidy Tabs header the glyph #1093 gives
it, with no logo and no emoji. On cards a folder's Share Folder… is Share Group…, and its question and its toast say
Group (`TabGroupEdits.shareRow`), and the Create Folder button on a Tidy Tabs header says Create Group
(`TabGroupEdits.createFolderHelp`). A group with no name is Group, the command bar says Group under a group's row
(`containerName`), and one made with no name given is New Group (`TabGroupEdits.newName`). The badge of a drag over a
group still says Move to Folder. Off, every folder is Arc's again, and the icon picked stays for when cards are back.

Cra's own, not in Arc (after Dia 1.58): on Open folders on cards a person makes groups as in Dia. A tab's menu has New
Group with Tab after Duplicate, which puts a group named Group N, the lowest N the space has free, in the tab's place,
open and holding the tab, its name ready to type; it has no key, as Dia's ⌃⌘N is Blank Window in Cra, and Settings ▸
Shortcuts can give it one. On a pane of a split, from the command bar or a key, the group takes the split's place and holds
the whole split, as one row, and ⌘Z puts the split back whole (#1338, scenario tab-group-new-group-split). Move to
Group ▸ follows, in place of Move to Folder ▸: the space's groups, Pinned's then
Today's, a nested one after its parent, and the tab goes to the end of the one picked (`TabGroupEdits.newGroup(with:)`,
`TabGroupEdits.moveTargets`, scenario tab-group-new-group). A group a person makes is a plain folder, so it stays with
one tab and in Today; a ⌘-click group still goes at one tab unless it was renamed, and a name from Tidy Group Names is
no rename. A group below the line shows ✕ under the pointer and its menu ends in Close; a pinned one shows none and its
menu ends in Delete; each archives every tab of the group and removes it. The ✕ and Close first ask each page that wants
to keep the user, as ⌘W does (#944), and the group goes once every page lets go. When Today's archive, the automatic one,
Clear, or Archive Tabs Below, Above or Others, takes every tab of a group, the group goes too, so a tab brought back
comes back loose at the top of Today (`TabGroupEdits.goneWithArchive`). ⌘W on a group's last tab in Today takes the
group too, and each group around it left with nothing, as in Dia; Archive Tab in a tab's menu, which shows ⌘W's key,
and Archive Tabs in the menu of picked tabs do the same, and a tab's ✕ leaves its group (`TabGroupEdits.goneWithCommandW`,
scenario tab-group-command-w). After a group's ✕, Close or ⌘W on its last tab, one ⇧⌘T or ⌘Z brings the whole group back
in its place with its tabs and the groups inside it, as after a ⌘-click group's ✕; after Delete on a pinned group, ⇧⌘T
brings back the folder first and then one tab per press, as after Delete Folder (`TabGroupEdits.closesWhole`, StoreTests
`closeAndCommandWOnCardsReopenTheGroupWhole`, scenarios tab-group-new-group and tab-group-command-w). File ▸ Close
Group, which neither Arc nor Dia has, does what Close in the menu of the open tab's group does: the innermost group
around the tab, or around its split, goes with every tab in it. The command bar has it too. It has no key until one is
set. It is dimmed for a tab in no group, in a pinned group, whose menu says Delete, or in a live folder, and with cards
off it isn't there (`TabGroupEdits.groupToClose`, scenario tab-group-close-command). Tabs picked with
⌘/⇧-click get New Group with N Tabs in place of Arc's New Folder with N Items: a group in the first pick's place in
Today, or in Pinned when every pick is pinned (`TabGroupEdits.newGroup(with:)`, scenario tab-group-picked-group). The
New Group with Tab shortcut and command bar action group every picked row in sidebar order too, clearing the picks so
Escape closes the new group's name field (`TabGroupEdits.targetsForNewGroup`, scenario tab-group-new-group-picks, #2368). New
Folder's shortcut, the Tabs menu and the command bar take the picks the same way: with cards off in a folder at the end of
Pinned, as in Arc 1.152.0, and on cards in a group, as New Group with N Tabs (scenario new-folder-picked-tabs, #2516). New
Folder in the + menu, the Tabs menu, a space's menu and the command bar reads New Group and makes an empty group at the
top of Today (scenario tab-group-new-group-empty). ⌘Z right after New Group with Tab or New Group with N Tabs removes
the group and puts each tab back where it was, also from the group's name field until a name is typed
(`TabGroupEdits.unmade`, scenario tab-group-undo-new-group). A group's menu, a ⌘-click group's too, is Dia's, in Dia's
order (`TabGroupEdits.menu`, scenario tab-group-menu): the swatches, Rename… and Change Icon…; Pin; New Tab in Group and
New Group; Separate Tabs and Duplicate; Copy All Links, Share Group… and Move to ▸; Close, and Unpin and Delete on a
pinned group. A Tidy Tabs group's has no Rename…, Change Icon…, New Group or Move to ▸, as it has no name field or icon
of its own, holds no group and moves to no other Space; its Pin makes a plain group of it at the top of Pinned, as the
Create Group button on its header does. Dia's Chat With is cloud AI, and its Move to Window ▸, Move to Profile ▸
and Move to Bookmark Bar have nothing to go to in Cra, so they stay out. New Tab in Group has Dia's ⌥⌘T, which opens
⌘T's bar for the open tab's group (`TabGroupEdits.group`); with cards off ⌥⌘T goes to the page, as before. Off, every
row is Arc's.

Cra's own, not in Arc (#2096): on Open folders on cards a tab group an extension makes with chrome.tabs.group, as Claude
in Chrome does with the tabs it works in, shows in Today, as Chrome shows it in its tab strip: a group in the place of
its first tab in Today, with the extension's name, or Group N while it has none, and its color on Dia's 8 (grey is
neutral, yellow amber, pink rose, and cyan, which has no swatch, blue). It holds the group's tabs in that space's Today,
in the engine's order; a pinned tab, a favorite, a pane of a split and a tab in a live folder stay where they are.
chrome.tabGroups.update renames and recolors it, a tab the extension ungroups goes right after it, and the last one
ungrouped removes the group, its tabs loose in its place, as Separate Tabs leaves them. Cra
keeps the engine's group ids in memory only, so after a relaunch the group is the person's. In place of its first tab's
logo, or of Arc's folder with Site icons on folders off, the group shows the icon of the extension that made it, with the
monochrome icon, the symbol or the image picked for its toolbar button; an icon the extension sets while it runs
(chrome.action.setIcon) shows on the button only. The command bar's Show in Sidebar row shows the extension's own icon, as
its "Extension: <name>" row does. That extension is saved as sidebar.json's `groupMaker`, so its icon stays after a
relaunch; an icon or a folder picked in Change Icon… wins, Max ▸ Add emoji to new tab groups leaves the group alone while
it shows the extension's icon, and once the extension is removed the logo or the folder is back. Off, none shows. It
needs an engine with the bridge's tab group handler, and does nothing on one without it (`EngineTabGroup`,
`EngineTabGroups`, `GroupIcon`, scenarios tab-group-from-extension, tab-group-extension-icon and
tab-group-extension-icon-tinted).

What the person changes in such a group's sidebar group goes to the extension, as a change in Chrome's tab strip does
(#2622): its name, its color, a tab dragged in, which the extension can then use as any tab of its group, and a tab
dragged out. The last tab out closes the group, and the empty sidebar group goes. A custom color, which Chrome has none
of, goes as the nearest of Chrome's 9 in hue, and stays in Cra. The last change wins, the person's or the extension's. A
sleeping tab stays in both; one whose page Cra closed leaves the extension's and joins it again with its next page. An
Easel and a page on Safari's engine, which no extension sees, are in the sidebar group only, and their tab joins with its
next page in Chromium, if the extension's group is still open. What sync brings from another Mac does not go, nor does a color from "Add color to new tab
groups", which leaves these groups alone. With cards off nothing goes. On an
engine without `editTabGroup` nothing goes either: a rename, a color or a tab moved in Cra stays in Cra, and a later
change from the extension leaves it (`EngineTabGroup.look`, scenarios tab-group-edits, tab-group-edits-reach-extension and
tab-group-edits-seen).

Cra's own, not in Arc (Discussion #1031): Settings ▸ General ▸ "Show loaded tabs in closed folders", off by default. Arc
and Dia keep only the open tab of a closed folder in sight. With it on, a closed folder or Tidy Tabs group keeps every tab
inside it whose page is loaded in sight as well, one level in and in sidebar order; a tab that never loaded, or was put
to sleep, stays inside (`FolderPeek.shown`, scenario closed-folder-loaded-tabs). Off, Cra does what Arc does.

Cra's own, not in Arc (Discussions #637, Victor 29 Nov 2026; sliders 30 Nov): Settings ▸ Tabs ▸ "Tab height", 28 to
Arc's 40 pt in whole points, sets tab, folder and pinned rows on a 1 pt step with a corner a quarter of the row (Arc's
40, 41 and 10; 0.1.60's Compact tabs switch loads as 32, 33 and 8) and favorite tiles on the line through Arc's 47 and
compact's 36, in the same columns. "Text size", 11 to Arc's 14 pt, sets those rows' titles. Every window lays out
again when either moves, the sidebar player's corners too (`TabSize`, scenarios compact-tabs and tab-size).
"Space header" (on by default, SherpaScott on Discord) hides every space's header at the top of its tabs with any
number of spaces and keeps the space icons, unlike Arc's single-space mode (`SpaceHeaderVisibility`, scenario
space-header-off).

Cra's own, not in Arc, which has no extension side panel (after Dia 1.59, measured on a 2x capture 1 Dec 2026):
Settings ▸ Extensions ▸ Side panels ▸ "Show the side panel's name above its page", off by default. The panel's header
leaves its card for the window's colour: 40 pt tall from the top of the pages, the extension's 16 pt icon 12 pt in, its
name 16 pt after it in 13 pt regular, a 15 pt ✕ centred 19 pt from the edge at 55 % of the ink; the card under it holds
only the page, with a page card's round, shadow and 10 pt gap (`ExtensionSidePanelLook`, scenario
extension-side-panel-look). Off, the header stays inside the card as in Chrome.

*Deviation, opt-in, Victor's yes (8 Dec 2026, GitHub #1379):* Settings ▸ Extensions ▸ Popups ▸ "Attach popups to their
icon", off by default. Arc shows an extension's popup in a detached titled window that can be dragged away; with the
switch on it is a popover as in Safari and Chrome: the system's popover material, 12 pt corners, a 20 × 10 pt arrow whose
tip is under the middle of the extension's button, the body centred under it and kept 4 pt inside the screen, no title
bar, and it stays where it opened. It covers Chrome's popups and the window a popup's page opens in on a WebKit page or
with no page (`ExtensionPopover`, scenario extension-popup-popover). Off, popups are Arc's window.

Cra's own, not in Arc (after Dia, from Toni's screenshot of 30 Nov 2026): Settings ▸ Tabs ▸ "Tab card on hover"
(`tabHoverCard`), off by default. A pointer resting on a tab row, the open one too, opens a card right of the sidebar,
centred on the row, with the tab's full name over Dia's four buttons in Cra's words: Pin Tab (Unpin Tab on a pinned
tab, which moves it to Today as ⌘D does), Add to Favorites for Dia's bookmark, Open in Split View (Add Split View on
the open tab) and, for Dia's cloud chat, Ask on Page, shown only while it is on and the Mac's model is there. Under the
name the card shows the page's host in the glyphs' grey, as Dia 1.60 does (a 2x capture of 5 Dec 2026:
"en.wikipedia.org" under "Arc (web browser)"), under a name of two lines too, and a page with no host gets no line.
The card is 91 pt tall, as in the 30 Nov screenshot, and one line taller where the site sits under a name of two
lines. As in Dia 1.61 (measured 11 Dec 2026), the page's 16 pt icon sits left of the name, 14 pt in and centred on
the name and the site, the row's globe for a page with none, and the name is 13 pt medium. The card is as wide as the
name and the site with 14 pt on each side and 24 pt for the icon, 168 pt at least and 198 pt at most, where a longer
name takes two lines and a longer site is cut. The card comes 0.25 s after the pointer rests and goes 0.15 s
after it leaves the row and the card, the timing of Arc's Previews card, since Dia's isn't measured. A pinned tab with
a Previews card keeps that card, and the row keeps Arc's close button and shows no name tip while the card is up
(`TabHoverCard`, scenario tab-hover-card).

## 5. Animations and styling

- Sidebar hover fades (Arc 1.177.0, 15 Dec 2026): the address field, Favorites, header and dock
  controls fade in and out on hover. The address buttons fade as a group and the Space icons
  brighten with their hovered cell. See [Sidebar hover fades](arc-reverse-engineering.md#sidebar-hover-fades-arc-11770-15-dec-2026).

- Sidebar corners (Arc 1.177.0, 15 Dec 2026): 12 pt continuous corners on the address field, favorites and the
  standard tab fill. Header buttons, Library, Space icons and the plus button use 6 pt continuous hover corners.
  See [Sidebar corner curves](arc-reverse-engineering.md#sidebar-corner-curves-arc-11770-15-dec-2026).

- Command bar (⌘T / File ▸ New Tab…), 7 Nov 2026, 57 fps region recordings of both apps: Arc's bar is
  there complete from one frame to the next, no fade or scale; Cra's too. Matches.

- The address bar in a split (#2320, item 13): over the focused pane's middle, 80 pt inside the window's edge when the
  pane is nearer (giladgd's pictures of Arc, Dec 2026; `CommandBarPlacement.topLeft`, scenario
  split-address-bar-over-pane). A new tab's bar stays in the window's middle.
- ⌘L, then an archived tab's row: the page loads in the tab or split pane whose address is edited, as a visited page's
  does, and stays in the archive (`LittleBarRows`, scenario command-bar-edit-archived). ⌘T's row restores the tab to the
  Space it was closed in. Arc's own archive rows are not measured.

- Command bar tone in dark mode (#502, Jelena Jansson's research, 18 Nov 2026): Arc's bar is see-through,
  (26,26,26) over a black page, ≈ 30 over a mid-dark photo, 45–48 over a white page. Cra's stayed at 45–50
  over anything ((46,45,45) at 0.97 over `.hudWindow`). Since 20 Nov the tint is a neutral 26 grey at 0.85
  (CraCore `CommandBarTones.panel`): 26 over black, 36 over 128 grey, 47 over white, measured on macOS 26.
  Arc's mid-tones come out a few levels darker than Cra's; the ends match.

- Boost editor, 7 Nov 2026, 60 fps recordings of both apps (BoostEditorMotion): Arc draws the panel at
  85 % on its first frame and grows it to full size in 0.28 s about the middle of its right edge, no fade;
  it closes from one frame to the next. Code widens it 183 → 480 pt in 0.35 s with the 480 pt layout
  centred and clipped on both sides meanwhile; Back narrows it in 0.13 s. Ease-out throughout. Cra
  matches after this sweep (it had no opening animation and resized with AppKit's default). Arc's code
  header is only Back and a centred CSS / JS switch; Cra had the boost's name and Undo there too.

- Sidebar ⌘S, 8 Nov 2026, `screencapture -V` at 60 fps, four Arc runs and two of Cra each way (SidebarMotion): Arc's
  page edge covers about 43 / 72 / 89 / 97 % of its travel after frames 1–4 hiding and 30 / 69 / 89 / 97 % showing,
  done in 5 frames. Cra ran ahead (67 / 87 / 96 / 99 %, fitted to an ffmpeg recording that had dropped Arc's first
  frames); now 0.085 s on (0.3, 0.7, 0.5, 1), measured 23–48 / 60 / 83–85 / 96–98 % hiding and 30–47 / 65–76 /
  86–92 / 96–98 % showing. ffmpeg's avfoundation capture misses window moves; `screencapture -V` doesn't.
  Not Arc's since 21 Dec 2026 (#2191, Victor's choice after trying it): 0.26 s on (0.32, 0.72, 0, 1), so no frame moves
  more than about a quarter of the way at 60 Hz. The page still resizes with the slide, as Arc's does (#613); holding it
  at its size until the end was tried in the same PR and left out, because the page jumped when the slide ended.

- Previews cards, 8 Nov 2026: see "Previews, measured".

- Music notes over a playing favorite, 10 Nov 2026 (MusicNotes, MusicNotesView): particle values, the
  music-site list and placement reference Arc 1.172.1; methods and uncertainties are in
  [the research notes](arc-reverse-engineering.md#music-notes-on-a-playing-favorite-arc-11721-build-90370-10-nov-2026).
  Paired dark-theme footage and light-theme screenshots of YouTube Music were compared with Arc;
  live pause/resume was checked in CraDev. The independently drawn light notes use 0.3 black opacity,
  visually fitted to those captures; dark notes use 0.8 white. Tests cover host eligibility, immediate
  sound state, mute/pause/resume, placement and sprite tint at 1x/2x.
  11–12 Nov 2026: Arc 1.172.2 (the user's own, on www.nts.live) and a Cra test copy in 1280 × 800 windows
  on a virtual display at 1x and 2x, light and dark spaces, the playing favorite in row 2. Origin, rise,
  growth, fading and the drift over the tile above match; pause stops both within 0.2 s. Two differences
  were fixed: Arc keeps the notes on a muted tab and with Reduce Motion on, where Cra hid them (the muted
  case changes #303's locked promise, Victor's decision). Density and fan width differ within sampling
  noise. A real music site on a release build, splits, drags and swipes stay on
  [release-checklist.md](release-checklist.md#sidebar-tabs-and-the-command-bar).

Not re-measured in this sweep: earlier sessions measured the command bar, split view,
Peek, Little Arc, PiP, folders, space dock, Library swipe, dialogs, toasts and toolbar against Arc
(docs/arc-reverse-engineering.md). New surfaces built from this list are matched to captures taken
in this sweep (Essential Shortcuts window, Library pages).

## Built in this sweep

- Window ▸ Stay On Top; File ▸ Capture Full Page and Save Page As (⇧⌘S, single file or HTML only);
  Edit ▸ Copy URL as Quote (⌃⇧⌘C, a text-fragment link instead of Arc's arc.net card).
- Copy URL, Copy URL as Markdown and the sidebar's Copy Link leave out utm_* and click ids
  (CleanURL).
- View ▸ Collapse/Expand Pinned Tabs; View ▸ Appearance (Automatic / Light / Dark for websites and the browser).
- Tabs ▸ Reveal Tab in Sidebar (⌃Space) and Reset all tabs in this Space; Archive ▸ View Archive… and
  Clear Archive; Collapse All Folders / Expand All Folders; Open Extensions (⌘E); Switch to Split
  View 1–4 (⌃⇧1…4); Next/Previous Tab on ⌘} / ⌘{ too; Developer Tools on F12 too; ⌘9 = last tab.
- Today tab menu: Archive Tabs Below.
- Help ▸ Essential Keyboard Shortcuts (Arc's card, checked side by side at 2x); Help ▸
  Troubleshooting with Export Diagnostics…, Reveal Cra Data, Copy Cra Info.
- Settings ▸ Advanced ▸ Play Cra sound effects.
- Library ▸ Media and Window ▸ View Media…; File ▸ Capture in Portrait Mode; the toolbar address
  menu's Capture…, Capture Full Page, Manage Extensions… and Hide Toolbar.
- Settings ▸ Tabs ▸ Archive Little Windows after (1 hour, 6 hours, 12 hours); Settings ▸ Profiles ▸
  Your Data and Settings (Chromium's privacy, passwords, cards and notifications pages per profile).
- Sidebar tab menu: Add Split View on the open tab, Open in Split View on any other.
- View ▸ Cast… and Help ▸ Troubleshooting ▸ Open Task Manager, Chrome's own (ExecuteChromeCommand).
- Sidebar tab menu: Change Icon… and Share ▸.
- Settings ▸ Advanced ▸ "When opening Cra, restore windows from previous session".
- Show Little Window "Open In" Menu (⇧⌘O): the Little Window's list of spaces.
- Settings ▸ Advanced ▸ "Allow websites to get your theme data": Arc's `--arc-palette-*` variables,
  measured live in Arc (names, #RRGGBBAA format, no trace in the page's markup) and fitted to the
  semantic palette Arc stores per space.
- Edit ▸ Find ▸ Use Selection to Find and Jump to Selection (⌘J).
- View ▸ Expand Current Split (11 Nov 2026): the focused split pane takes the window, the others keep
  Arc's 220 pt minimum (SplitPaneLayout.expanding).
- Previews for a Gmail favorite: unread mail in Arc's card on hover (Settings ▸ Tabs); 8 Nov: Arc's full card
  (sender, age, subject, two lines, scrolling past 270 pt, ＋ for a new mail, rows open the mail) and its motion.
- Live Calendar on a Google Calendar favorite (8 Nov, Victor's choice: a working version, as Arc's no longer reads):
  today's timeline on hover, the gear's Last fetch / Refresh / Disable Live Calendar, the favorite's Live Calendar ▸
  submenu (Show Hover Preview, Show Time to Next Meeting, Show Next Meeting Link ▸ Never … Ten Minutes Before), the
  tile's countdown, a Join card from two minutes before a call, and Join Meeting ⌃⌘J.
- Boosts: New Boost, the editor, Zap, CSS/JS code, Library ▸ Boosts, Window ▸ View Boosts…, the Advanced switch.
- Window dragging from the top of webpages (Victor's choice, 7 Nov: on, as in Arc).
- AppleScript, Arc's dictionary (Victor's choice, 7 Nov: like Arc, JavaScript off by default).
- Settings ▸ Privacy ▸ Block cookie banners (Arc's "Block Cookie Banners", off by default).
- Easels, first version: File ▸ New Easel (⌃⇧E) opens a canvas in the tab (EaselBrowser, a page
  engine of its own like WebKitBrowser, so sidebar.json is unchanged: the tab's address is
  easel://<id>, the drawing Easels/<id>.json); Library ▸ Easels and Window ▸ View Easels….

## Easels, measured (Arc 1.172.1, offline copy, 7 Nov 2026)

- File ▸ New Easel (⌃⇧E) adds an "Untitled Easel" row to Today (AX `EaselCellView`, an easel glyph) and
  opens it in the page area; the toolbar's address shows its name.
- The page area is a native canvas (`easelCanvasView`), as wide as the page and 2436 pt tall, scrolling.
  A title text box 894 pt wide sits centred 52 pt below the top, selected on creation (blue outline with
  round corner handles), "Untitled Easel" in bold white about 22 pt; beside it a black pill with +, Aa
  and − (text size).
- Bottom left, 16 pt in: a toolbar of 36 pt buttons 38 pt apart on #100D00 (the palette's dark
  backgroundExtra): Pointer, Image, Text, Ellipse, Rectangle, Arrow, Freehand, then captures. The picked
  tool sits on #716328 with 8 pt corners; glyphs in #FAEEC2 (foregroundPrimary). Bottom right: a 36 pt
  share button (person.badge.plus), cloud sharing in Arc.
- Edit ▸ Find in an Easel (Arc 1.172.2, Victor's Arc, 11 Nov 2026, over AX): with the caret in a text box (an
  `AXTextArea`, Arc's rich-text editor), every Find item is off, Find and Replace included. Pressing it from the menu,
  ⌥⌘F or ⌘F opens no find bar and leaves the text as it was. On a web page, Find… is on and Find and Replace is off.

## Easels, item by item (Arc 1.172.2, Victor's Arc, 11 Nov 2026)

How it was read: Arc's own model from its binary (Swift field metadata of `EaselObject`, `EaselShape`, `WebCard`,
`LinkData`, `EaselDocument`; the strings of `EaselObjectMenuProvider` and `EaselCanvasMenuProvider`), the
`ARC_EaselUI.bundle` export viewer (EaselExportViewer.js/.css draw every kind of object), the colour sets in
`ARCClients_BaseAssets.bundle`, and a throwaway easel in Victor's Arc read over AX with 2x window captures
(menus by right-click, the colour picker and link card measured from pixels). Cra's side: CraCore
`EaselObjects`, `EaselHistory`, `EaselSnap`, `EaselLinkMetadata`; the app's `EaselCanvasView`, `EaselCards`,
`EaselLivePage`, `EaselServices`.

| Arc | Cra |
|---|---|
| Shapes are filled at 75 % and stroked 2.5 pt in one colour; new ones are light green (rectangle), red (ellipse), light blue (arrow), black/white (stroke); arrows have two flares at 45°, min(32, 0.3 × length) | done (`Easel.defaultShade`, the canvas's `draw`) |
| Eleven colours in two palettes, Vibrant (Arc's default) and Chill; black and white swap in the dark | done (`Easel.hex`; files keep the colour's name, so a palette change recolours) |
| Canvas menu: Paste, —, Color Palette ▸ Vibrant / Chill, —, Use Alignment Guides | done |
| Alignment guides: a moving item's edges and centre snap to the others' and a line shows | done (`Easel.snapped`, 6 pt; ⌘ while dragging turns them off for that drag) |
| A picked shape shows a colour picker above it: a black 180 × 69 pt panel, 20 pt dots 26 pt apart in two rows (black, yellow, pink, red, light green, dark green / white, gray, purple, light blue, dark blue), a check on the current one | done (`EaselColorPicker`) |
| A click with the rectangle or ellipse tool places a 200 × 200 pt shape centred on it; a drag draws one | done (`Easel.shape`) |
| Object menu: Bring to Front, Send to Back, Delete, —, Cut, Copy, Paste, —, Duplicate (same for shapes and link cards) | done; the strings' other rows follow for their kinds: Add/Edit Alt Text… (pictures), Set as Easel Thumbnail / Reset to Default Thumbnail (pictures, captures; the Easels page then shows that picture), and for a capture Show Live Website / Show Screenshot and Copy Capture URL |
| One item picked at a time (the canvas holds a single `selectedObjectFrame`) | Cra's own, not in Arc (GitHub #580, Victor 20 Nov 2026): picking works as on the rest of the Mac. ⌘- or ⇧-click adds or removes an item, a drag from empty canvas draws a selection box that picks what it touches (⌘/⇧ flips them in the picks), ⌘A picks all. The group moves and snaps as one box, and the object menu, Cut/Copy/Paste, Duplicate, Delete and the colour picker (when every pick is a shape) act on all of it. Corner handles, the text pill and live-card clicks stay with a single pick (`EaselSelection`) |
| A fixed-width canvas that grows down with its items, and zooms (`CenteringScrollView`, `ZoomInteraction`; its web export sizes the page from the lowest item) | Cra's own, not in Arc (GitHub #580, Victor 20 Nov 2026): the canvas is endless down and to the right. It starts at the title and the page's left edge, as Arc's does (GitHub #2308, Victor 22 Dec 2026): nothing scrolls or drags past them, and only an item an older easel put further up or left stretches it. It always reaches a whole view past the home sheet (the window's width × 2436 pt), the items and what is in view downwards, and to the right too unless zoomed out, where half a page follows; it fits back round what is there when a scroll or edit ends. A pinch or View ▸ Zoom In/Out/Actual Size (⌘+ ⌘− ⌘0) zooms it from 0.1× to 4×. A pinch keeps the page in the middle once it is narrower than the view, as Arc's `CenteringClipView` does, unless the view was scrolled off it (#2307). A drag past the view's edge scrolls on (`EaselCanvas`) |
| A new easel's title box holds the words "Untitled Easel" in bold white, picked | Cra's own, not in Arc (an X DM, 22 Dec 2026): an easel without a name shows them as a placeholder, see-through white (black in Light), with the caret in front of the U, and typing replaces them. The sidebar row and Library still say "Untitled Easel" (`Easel.titleField`) |
| Undo and Redo (EaselEditManager's undo labels) | done (`EaselHistory`: a move, a resize, a typing session, a colour… is one step each; Edit ▸ Undo ⌘Z, Redo ⇧⌘Z) |
| Cut, Copy and Paste of objects (Arc's `company.thebrowser.Browser.easelObject` pasteboard type) | done (`dk.kildahl.cra.easel-items`, with a picture, address or text for other apps; pictures come along to another easel) |
| A pasted web address becomes a link card: the page's og:image across the top, then a 59 pt black bar with the site's icon (26 pt), the title (#D8D8D8) and a 36 pt ↗; 459 × 324 pt; no resize handles; the selection follows its rounded edge; a tooltip with the whole title and address | done (`EaselLinkMetadata` reads og:title/og:description/og:image and the icon as Arc's MetaTagParser does, once, without cookies); ↗ or a double click opens the page in a tab |
| A dropped address or sidebar tab | done (a link card; Arc's pasteboard reader takes addresses; a sidebar tab dropped on Arc's canvas wasn't tried live) |
| A YouTube link becomes an embedded player (in 1.172.2 it shows YouTube's "Video player configuration error, Error 153") | Cra on purpose: the link card with the video's picture and a ▶; ↗ or a double click plays it in a tab |
| A capture sent to an easel is a web card that keeps its page, title, icon and where on the page it was (CaptureLayoutInfo), and can be flipped to the live site ("Replace this screenshot with the live website?", asked once) and back | done: the capture menu's New Easel and Send To… keep the page's address, viewport, scroll and the captured area; Show Live Website runs the page windowless at its captured size and draws the captured part on the card every second (only when it changed); a click on a picked live card reaches the page there, a link in it opens in a tab |
| The web card's look | from Arc's export viewer (10 pt corners, a hover bar with the icon, the title and ↗), not measured live: a scripted capture in Arc never reaches its menu (also seen 4 Nov) |
| Sharing (Arc's share warning, "Copied Easel URL"; viewable in any browser, editable only in the app) | done without a server: Share Easel… on an easel's sidebar row and its Library card copies a `crabrowser.app/easel#…` link that carries the easel itself, pictures shrunk to fit (`EaselShareLink`; past 400,000 characters they are left out and the toast says so). The site draws it read-only in Cra's dark look; its Open in Cra (`cra-easel:`) adds a copy after asking (`EaselShare`). A capture travels as its picture and page, not where on the page it was, so it can't go live. Collaborators' avatars and presence: *skip* (cloud) |
| Embedded browsers (`WebBrowser`) and rich text objects | *skip*: in Arc's model, but no tool, menu or paste in 1.172.2 makes one |
| Save as web page / Export All Easels | *skip*: Arc's wind-down; Cra's easels are already files in its data folder |
| Arc's text fill style (`EaselFillStyle.contentHugging`, its PaintBucketIcon) | not in 1.172.2's text pill (+, Aa, − only), so not built |

The easel file: items Cra 0.1.40 can read stay in `items`; link cards and captures go in `cards`, which it skips (it
fails on a kind it doesn't know, and would show the easel empty); each item carries `z`, its place in the stack
(fixtures `easel-0140.json` and `easel.json` in CraCore's Fixtures/Model).

## Capture menu, measured (Arc 1.173.1, 17 Nov 2026)

Read from a 2x still of the menu beside a capture, with two easels ("Test", "Movies") in the library
(CraCore `CaptureMenuLayout`; the app's `CaptureMenu`).

- 273 pt wide and, with nine rows, 433 pt tall: a field 12 pt down, 30 pt tall and 10 pt in from both
  sides, with the prompt "Send To…" and the caret in it as the menu shows; the first row 7.5 pt under it;
  40 pt rows; sections 9 pt apart; 5.5 pt under the last row.
- Rows: Save to Library, Copy, Save..., Send via iMessage... | Edit, Retake | New Easel (a plus), then
  each easel by name with the easel squiggle. An easel is picked in the menu itself: there is no
  "Send To…" row opening a second list, which is what Cra had.
- Cra: the same field and rows. Save to Library (#2154) keeps the capture in a folder of Cra's own that Library ▸
  Media shows as Cra Captures; clicked again, the row takes it out. Typing narrows
  every row by its title, Return runs the picked row or the first one left, ↑ ↓ move, Escape ends the
  mode. At most eight easels are listed, the latest edited first; typing reaches the others. What the
  field does in Arc wasn't tried (Arc can only be looked at here), so the narrowing is Cra's reading
  of it.
- A capture sent to an easel that is open in a tab goes onto its canvas, which shows and saves it.
  Before, it was written to the easel's file and the tab then saved its older copy over it, so the
  capture never showed. Library ▸ Easels now follows an easel made, renamed or deleted while it shows.

## Easel toolbar, measured (Arc 1.173.1, 17 Nov 2026)

Read from 2x captures of a purple space's easel with the pointer over each button in turn, and from
key presses on the canvas (CraCore `EaselToolbarLayout`, `Easel.Tool.key`; the app's `EaselToolbar`).

- The bar is 44 pt tall, its 36 pt buttons 38 pt apart and 4 pt in. After Freehand comes a 5 pt gap
  with a 1 pt line in its middle (#20212A on the bar's #080913), then Duplicate, 4 pt from the end:
  313 pt in all.
- The picked tool sits on #4E4F7F. A button under the pointer gets a darker fill, #393A58, Duplicate
  too; the picked tool's fill doesn't change under the pointer. Cra's bar keeps its own fixed colours,
  so the two fills are the same steps over it (white at 22 % and 14.5 %).
- A tool under the pointer, and the picked tool, show their key in the button's bottom right corner:
  a bold lowercase letter of about 10 pt, its right edge 5.5 pt in and its baseline 4.2 pt up. Image
  i, Text t, Ellipse o, Rectangle r, Arrow a, Freehand p. The Pointer's button and Duplicate show none.
- With the canvas holding the keyboard, R picked the rectangle, O the ellipse and V the pointer, and
  Escape went from Freehand back to the pointer. I, T, A and P are taken from the letters drawn; they
  weren't each pressed. Nothing happens until the canvas has been clicked.
- Not measured: whether ⇧ with a letter picks the tool (Cra takes either case), and Arc's own cursors
  per tool (its bundle has Pencil, Shape, Text and Arrow cursor pictures; Cra uses the system's).

## New Space past the last space (Arc 1.173.1, 18 Nov 2026)

From Arc's code (arm64, read with objdump: `ARCUI.EdgeFeedbackView` at 0x1009dc240, its driver at
0x100215f1c and the lift at 0x10021d960) and a 120 Hz, 2x screen recording of four pulls on a dark
space, read frame by frame (CraCore `NewSpaceSwipe`; the app's `NewSpacePlusView`).

- A swipe left on the last space overscrolls the tab list on its rubber band, and that overscroll
  drives the feedback at the sidebar's right edge. From the code: shown = overscroll / 15 pt and
  ring = overscroll / 22.5 pt, each held to 0…1. In the recording the ring read 0.64 to 0.70 with
  the list 14.5 pt out (0.64 by the code).
- In Arc 1.177, the feedback follows the visible column through the pull and through its settle.
  In a 2x recording of a step to 15 pt, the disc was already about 27 pt inside the edge on the
  same frame, measured at its centre. On the way back, 13.5 and 9.5 pt of column displacement
  put that centre 22 and 10 pt inside. The ring emptied in step with the same displacement after
  the lift. Cra uses the visible overscroll for the ring. On an uncommitted lift the disc and
  bulge return on the edge spring (0.4 s response, 0.8 damping). The disc's left edge is at
  width + 5 − 47 × shown (30 pt disc, half way down, resting 12 pt inside the strip's edge; 10.75 pt
  inside the sidebar's visible edge in the recording), its alpha is shown / 0.2, and the bulge's
  opacity is 2 × shown.
- The bulge is a radial gradient layer twice the strip's width and as tall, from the sidebar's ink
  at 22 % at its centre to nothing at its rim. It slides from 10 pt inside the strip's right edge
  until its centre is on that edge, and the strip clips it, so what shows is the left half of an
  ellipse: widest at the disc, gone at the sidebar's top and bottom. In the recording it is 81 to
  84 pt deep half way down and 33 levels strong at the edge, fading evenly to nothing 620 pt above
  and below; the strip's own width isn't in the code read, so Cra takes 82 pt.
- With the ring full the disc turns over within 0.2 s, growing to 1.14 and back (recording), and
  Arc plays a generic haptic tick (`performFeedbackPattern: 0`), as it does when the ring stops
  being full. Lifting the fingers starts a new space only if the ring has been full for more than
  0.1 s. On a shorter hold the feedback follows the column back to rest. On a committed lift in
  Arc 1.177, the filled disc slides out as the new theme appears, clearing the edge in about 0.1 s.
- The ring is 2.5 pt (code) and runs from the top, counter-clockwise; the plus is 12 pt across
  (recording). The earlier dark-space recording showed a dark disc with a bright plus before
  activation, and the contrast reversed when the ring filled. There are 3 pt of shade under the
  disc. Arc's asset catalog names them `AddSpacePlusProgressColor`, `…IconTintColor`,
  `…BackgroundColor` and `…IconActivatedTintColor`: white or black in dark, and #2702C2 (Display P3)
  with white in light. The same disc is the Add Space card in
  Library ▸ Spaces (`SpaceManagementAddSpaceView`, 30 × 30 at 0x10039fcb0).
- It works with the sidebar docked and with it hidden and out over the page.
- Arc then opens its Create a Space page in the sidebar, and so does Cra ("Create a Space, measured").
- Past the last space the list gives on Arc's own rubber band, which upstream measured past the
  Library (docs/arc-reverse-engineering.md, "Swipe into the Library": 300 px of fingers for 20.5 pt,
  D(1 − 1/(0.15 x / D + 1)) with x half the fingers' travel). It is about a quarter as giving as the
  band Cra's space swipe has past its other end, so the ring fills slowly: about 330 pt of fingers
  in a 254 pt sidebar. In a 298 pt sidebar, the same 240 pt swipe moved the column 16.5 pt in
  Arc 1.177 and 16.6 pt in Cra before the feedback was corrected (`NewSpaceSwipe.overscroll`).
- A lossless 2× capture of a partial pull on a dark purple Space in Arc 1.177 showed a blue disc
  with a near-white plus. The rule selecting the disc colours remains unverified. Cra keeps its
  existing 22 % black fill in dark mode. See
  [the raw pixel values](arc-reverse-engineering.md#pulling-past-the-last-space-arc-1177-19-dec-2026).
- Not known: the strip's width in Arc's layout, and whether that band's D is the page's width (the
  fit gave 215 pt; over this range it hardly matters).

## Create a Space, measured (Arc 1.173.1, 18 Nov 2026)

From a 2x still of the page, a 148 s screen recording read frame by frame (120 Hz), and Arc's code
(the page is SwiftUI, `SpaceCreation/SpaceCreationView.swift`; its constants include the 36 pt rows
and the 8 pt spacing). CraCore `SpaceCreationDraft`, `SpaceCreationLayout`, `SpaceCreationAnimation`;
the app's `SpaceCreationView`. Positions are from the sidebar card's top-left, in a 250 pt sidebar.

- New Space is a page in the sidebar, after the last space, not a dialog. From the "+" past the
  last space it pushes in over about 0.18 s; from the dock's "+" menu about 0.25 s, the window
  taking the new space's colours on the way. Cancel brings the old space back from the left in
  about 0.1 s. The sidebar's top row stays; the favorites and the tab list give way to the page.
  It never draws over the web page on the way. While it is up the page area is the new space's
  empty page in the draft's theme (Cra: the window shows no tab and no split until it closes).
- In a 2x capture of Arc 1.177 (19 Dec 2026), the sidebar address field gives way to the form too.
  Profile uses a face without its disc and Choose a Theme uses a pointed paintbrush.
- At 298 pt wide in the Arc 1.177 reference, the name field is about 36 pt tall and the two rows
  below it are about 37 pt each. Cra uses 17 pt and 14 pt for the heading and description. On swipe
  release, the form is laid out at its final height and the entrance animates its horizontal offset.
  A 2x recording of Arc 1.177 on the same day put the last part of the slide, from about 80 % to
  99 %, at roughly 140 ms. Cra uses the sidebar paging spring on both the outgoing column and the
  incoming form to keep their motion together through the settle.
- A swipe back takes the page out under the fingers, the space's column coming back beside it. On
  the lift it leaves past half way or on a flick (the rule for a page between spaces), else goes
  back in over 0.2 s. CraCore `SpaceCreationSwipe`.
- A picture of three tilted cards (64 × 41 pt, top 79 pt), "Create a Space" (about 16 pt bold, top
  140 pt) and a two-line subtitle (about 13 pt, 16.5 pt apart, top 170 pt).
- The name: a 223 × 35 pt field at 13.6, 231 (radius about 6 pt), white at 6 % on a dark sidebar and
  about 60 % on a light one. It has the keyboard as the page opens (a blue caret, no focus ring),
  the placeholder "Space name…", and a dashed 18 pt "+" at 21, 239.5 that opens the icon picker in
  a popover under it (264 × 265 pt, Emoji and Icon). A picked icon takes the "+"'s place.
- Profile: a 36 pt row 6 pt under the field, white at 8 % on dark (12 % under the pointer), with a
  pill for the profile's name (about 21.5 pt tall) and an (i) 12.5 pt across. Its tip is Arc's own
  bubble (navy 12/15/70 with text 157/159/212 on the dark navy theme, radius 10 pt), up as the
  pointer arrives and fading over 0.25 s; Arc's reads "You can use a Profile to give this Space
  its own logins, history, and browsing data." Cra shows it in its Arc tooltip (ArcTooltip) after
  0.05 s, with the words its sheet had under Profile, and the Search Engine row has an (i) with the
  sheet's words for that choice. The pill's menu is
  a native one and isn't in a window recording; an item of it opens Create a new Profile. Cra's
  menu has the rows of Arc's Change Profile menu: Default, the profiles, a line, New Profile….
- Choose a Theme: a 36 pt row 7 pt under Profile. It opens the theme editor beside the sidebar
  (347.5 × 496 pt, an arrow at the row), and every change shows at once on the sidebar, the page,
  the button and the dock. A click in the sidebar closes it and the theme stays.
- Create Space: 223 × 35.5 pt, ending 94 pt above the sidebar's bottom, a deep shade of the theme
  (#A3164B on a pink #B8718A sidebar, #1C25FF on Arc's dark navy). Dim until the name has a
  character, then on at once, and off again with an empty name. Cancel is a text button centred
  73 pt above the bottom.
- The dock under the page loses its Library and "+" buttons, its items stand 28 pt apart (33
  before) and one more follows the last space: a lit dot, and the picked icon once a theme has
  been chosen. The space that was open is dimmed.
- In Arc 1.177 (19 Dec 2026, 298 × 820 pt sidebar, 2×), the Profile chevron spans 19 × 11
  pixels. Cra uses the same symbol at its natural width for Search Engine. While held, the
  enabled Create Space button shrinks about its centre from 270 to 265 pt, label included.
  Releasing outside leaves the form open.
- Create Space, timed from mouse-up in the same recording with a named Space and an emoji.
  The earlier recording and Arc 1.173.1's code (0x102602250 to 0x102603974, press at
  0x102604428) give the sequence.
  - The button and Cancel fade in place over about 0.2 s. Each other part moves down as it
    fades, 0.03 s after the one under it. Choose a Theme starts at 0.03 s, Profile at 0.06,
    the name at 0.09, the subtitle at 0.12 and the title at 0.15. The title is gone by 0.36 s.
  - The picture and the card are two faces of one thing: `rotation3DEffect` of π about the level
    axis (x 1, y 0, z 0; anchor centre, anchorZ 0, perspective 1), a `scaleEffect` with its own x
    and y, and an offset of half the page's height, all on `spring(response: 0.8,
    dampingFraction: 1).delay(0.3)`. So its place and its angle keep step: edge-on 0.52 s in, half
    way down. Measured at 120 Hz the drop is 1 − (1 + ωt)e^(−ωt) with ω 7.85 to within 3 % all the
    way (534 pt in a 1250 pt window).
  - In 1.177 the picture's top edge goes away first. The three cards fan out from 66 pt
    across to about 105 pt as they turn edge-on at 0.53 s. The new icon shows through the
    laptop before the turn. The side cards fold behind it and are still faintly visible at
    0.85 s. The new card settles at 64 × 80 pt, its centre 420.5 pt from the window top.
  - A pale glow spreads out from the card at about 1.22 s. It is brightest near the edges
    around 1.3 s. The card and glow fade together from 1.7 to 2.1 s. The new Space appears
    in place at 2.37 s. Only Cancel slides the previous column back in.
  CraCore `SpaceCreationAnimation` supplies the two faces' transforms and opacities at 120 Hz.
- The page lays itself out by the sidebar's width; its SwiftUI view compares the width with 227 and
  190 (0x102602d4c, 0x102602ce8). Over 227 pt the rows carry a glyph. At 227 pt and under they
  lose it and their label starts 16 pt in. At 190 pt and under the subtitle is one string that wraps
  as it falls (three lines in a 165 pt sidebar) instead of breaking after "life,", and the Profile
  row stacks: 60 pt tall, "Profile" and the (i) on a line centred 16 pt down, the pill under them,
  23 pt tall, 8 pt inside the row's sides, its chevron at the end. Measured in a 165 pt sidebar.
  Cra's Search Engine row stacks the same way, and also whenever its pill has no room beside it.
- Cra's own: a new space starts on one random brand colour (#155, #170) where Arc starts on a
  dark navy; the page has a Search Engine row under Choose a Theme, which Arc's has not (#306, so nothing the sheet offered is lost); the picture is Cra's drawing;
  and the (i) tips carry Cra's own words.
- Not seen: Escape, Return and Tab on the page (Cra: Escape cancels, Return creates); a click on
  another space in the dock (Cra leaves the page for it); and whether a cancelled page keeps its
  text (Cra's opens empty).

## Boosts, measured (Arc 1.172.1, Victor's Arc, 7 Nov 2026)

- The command bar's "New Boost" opens the editor for the open site: a 183 × 588 pt floating panel 10 pt in
  from the window's right edge and 215 pt down (AX `boostsEditor`). Header 40 pt: Done (grey ✕), "My Boost ⌄"
  (Rename this Boost…, Shuffle (every visual setting, Zaps and code stay; the zoom toast names a new size, #2320), Reset all Edits, Delete this Boost, All Boosts…), Undo. A 147 pt colour wheel in a
  brushed grey frame with two handles; Invert lightness, Advanced color controls (a popover: Contrast, Brightness,
  Original Saturation sliders) and Reset to original colors, 42 × 38 each; a white card of 20 "Aa" fonts (5 × 4,
  26 pt cells); Size and Case (69 × 38; Size is the site's own zoom, 100 → 110 → 125 → 150 → 90 %, with the zoom toast,
  and ⌘+ goes on from it: #2320, giladgd's pictures of Arc); Zap ⚡ and Code {} (147 × 38). Code widens the panel to 480 pt: Back, a
  CSS / JS switch, a dark editor (479 pt; in 1.172.1 an arc:// page that only says "Internal debugging pages are
  currently disabled"), and a 69 pt strip with 38 pt tools 15 pt in. From Arc's binary: the eyedropper is "Show /
  Hide Selector Picker" (ARC_BoostsEditor.bundle's SelectorPicker.js ranks selectors for the element under the pointer;
  after a click, "Copy selector for this", "Copy selector for related", "Zap all related elements"), the hammer "Show /
  Hide Developer Tools", and an arrow.clockwise "Refresh this Page" (Cra shows it for JS, which runs on load). Delete asks "Delete this Boost?" in Arc's
  dialog. Reference captures: docs/screenshots/arc-boost-*.png.

## Boosts, measured again (Arc 1.172.2, Victor's Arc on iana.org, 17 Nov 2026, #478)

- Contrast, Brightness and Original Saturation (measured 22 Dec 2026, Arc 1.178.2, #1857) are part of the tint: the far
  left is a dimmer, flatter page that can still be read. `Boost.tint` has the formula, the engine draws it around pictures.

- The colour wheel (BoostsEditor.ColorPicker: HueRingBackdrop, DraggablePuck, ComplementaryColorControl;
  CraCore BoostWheel): the big handle goes where it is dragged, up to 56 pt from the middle of the 133 pt
  dotted square. Its direction is the hue, clockwise from 3 o'clock (red; yellow at 6, cyan at 9, purple
  at 12), its distance the strength (236/248/236 a few points out, 193/163/81 at 56 pt toward half past 4).
  The small handle sits an eighth of a turn clockwise at the same distance in a dark shade of that hue
  (71/88/46 against the colour above) until dragged: either handle can be moved on its own and both
  change the page, the small one setting the dark pixels' hue (Arc's `secondaryHueOffset`). A 2 pt line
  joins them, and a faint circle through both shows the orbit.
  Untinted, both are grey (130 and 68) and rest 40 pt out at 3 o'clock, in the brushed grey
  frame; once tinted, the frame is a ring of every hue in the same order, not one saturation all round.
  Matched again on 27 Nov 2026 (PR #889, Elia Orsini, side-by-side screenshots of Arc's editor sampled
  pixel by pixel): the ring as 25 stops, one every 15° (`BoostWheel.ringGradient`: 235/76/57 at red,
  209/252/93 at 6, 132/249/240 at 9, 129/55/245 at 12, pre-compensated so SwiftUI's gradient lands on
  Arc's colours), a 7 pt frame with 16 pt corners over a 28 pt-cornered face, a 4 pt grid of 1 pt dots at 9.5 %
  black, the ring's colours washed over the face at 6 %, and a hairline round each handle in its own hue,
  nearly white, instead of a shadow.
- Advanced color controls: a light popover under its button, arrow up, about 224 pt wide.
- The Site Control Center's actions are Share, New Boost (a flat brush with a sparkle; tooltip "New
  Boost"), Capture and Capture Full Page. A site with boosts gets a "Boosts" section between Extensions and
  Settings ("Manage" on hover, like Extensions): one row per boost in the settings rows' style (glyph in a
  circle, name, "Enabled" or "Disabled"; grey when off). A click on the row turns it on or off and keeps
  the popover open; on hover a chevron shows at the right end, which opens that boost in the editor. The
  More menu: Clear Cache, Clear Cookies, ─, Manage Boosts…, New Boost…, ─, Manage Extensions…, Add
  Extension…. Cra keeps Copy URL in the second slot where a page can't be boosted (Arc not measured there).
- Not matched: the code editor's first click in Arc wasn't measured (Cra's now focuses it at once).

## Boost editor: hover and drag (Arc 1.176, Victor's Arc, Light Mode, 1 Dec 2026, #1045, #1041)

- Every grey button (Invert, Advanced, Reset, Size, Case, Zap, Code) goes from #EBEBED to #DFDFE0 under the
  pointer; Done's ✕ from #ABABAC to #939394. A font cell shows a #ECECEC disc under the pointer, and the picked
  font a #D9D9D9 disc behind a grey "Aa" (not the accent colour). Each control shows its name as a tooltip, the
  fonts theirs (System, Rounded, Serif, Monospace, then the family). The panel is #FDFDFF, its header #F5F5F7.
  CraCore `BoostEditorLook`. Values are the capture's raw Display P3 numbers; Cra's editor sampled the same way
  as Arc's reads the same (header 247, panel 253, buttons 239 through an sRGB conversion, both).
- The panel moves when dragged by any part that isn't a control (the header around the title, the background
  below Zap and Code); a drag on a control works the control. Closed and opened again, it is back 10 pt in and
  215 pt down: Arc doesn't keep where it was put. Scenario `boost-editor` (`cra://debug?boostDrag=x,y`).
- The editor open on a Boost that is off shows its look at once (giladgd's recording of Arc on #2320: a saved 110 %
  came up as the editor opened). In Cra the Boost stays off, its JavaScript doesn't run, and the page goes back when the
  editor closes (not measured in Arc). Scenario `boost-preview-off`.
- New Boost on a site that has a Boost opens that Boost again; it never makes a second (#1041). Cra differs on purpose
  (Victor, 17 Dec 2026, #1857): New Boost adds another, a site may keep several, and one is on at a time.

## Theme editor: the slider and the dial (Arc 1.173.1, 18 Nov 2026)

From Arc's SpaceStyleEditor code (arm64, read with objdump) and a 120 Hz, 2x screen recording of the
intensity slider dragged end to end (CraCore `SpaceStyleControls`; the app's `WaveSlider`, `GrainDial`).

- Both controls tick: Arc plays a generic haptic (`performFeedbackPattern: 0`, now, 0x1017bd8e4)
  when a value crosses a step, a multiple of the step lying between the old value and the new one,
  ends included (0x1017bcf84). The editor calls that with 0.1 for one value and 0.2 for the other
  (0x1017bcb0c, 0x1017bcd28). Which is which isn't certain from the code: the 0.2 one is held to
  0…1 first, as a turned dial needs, so Cra ticks the slider at each tenth and the dial at each fifth.
- The slider's wave is `SineWave {strength, frequency, phase}`, y = mid + strength × sin(phase +
  x × frequency / width), with strength = maxAmplitude × value (0x1017c2198): a flat line at
  nothing. In the recording it is 33.5 pt from trough to crest at full with its 5 pt line (20 pt at
  0.54, 10.5 pt at 0.2), seven waves whatever the value.
- The thumb grows with the value: held, 12.5 × 44.5 pt at nothing and 28 × 58.5 pt at full, its
  width even between (21 pt at 0.54). At rest it is a tenth smaller (22 × 50.5 pt at 0.8): under
  the pointer or held it scales to 1.1 on a spring (response 0.25, damping 0.9, 0x1017c18e4). Its
  centre travels 202.8 pt.
- Not seen: the dial turned slowly enough to count its ticks.

## Zap, measured (Arc 1.172.2, Victor's Arc on example.com, 12 Nov 2026)

- Zap on (the editor's Zap button, dark while on): the page card gets a 58 pt shelf under the page, which
  ends above it (AX: the web area shrinks; the shelf is not over the page). The shelf takes the pane's
  toolbar colour (34/34/34 on a dark page) with a 1 pt separator on top (56/56/56). It appears in one frame.
- With nothing zapped the shelf says "Click elements on the page to **Zap** them" (13 pt, Zap bold in the
  theme's tintedLight), centred between x 20 and Done. Done: 58.5 × 38 pt, 10 pt from the right, filled with
  the theme's tintedLight (250/239/198 on Victor's #F8D558), its title in the theme's ink. Done ends Zap.
- The element under the pointer: a 1 pt border in yellow 247/206/70 at 80 % and a fill that multiplies the
  page by that yellow (white text turns 247/206/70, the 36 grey background 35/29/10), 4 pt outside the
  element, 3 pt corners. Arc's overlay is native (BoostsEditorOverlayView); Cra draws it in the page.
- A click asks first, in a popover 8 pt under the highlight, 2 pt left of it and as wide (426 pt for a
  415 pt paragraph): a white-to-grey gradient (248/249/253 → 241/242/246), 14 pt corners, a row of 39 pt
  buttons 9 pt in and 9 pt apart: "Zap this" (red gradient 236/94/82 → 229/60/47), "Zap all related
  elements" (orange 240/129/87 → 233/97/46, takes the rest of the width), "Cancel" (grey 124 → 90), white
  15 pt titles. Under them a 32.5 pt footer (233/233/237): the match count and the selector in 134/134/136,
  e.g. `1  [lang="en"] [lang="zh"]` (Arc's candidates come sorted by matches, fewest first). It appears in one
  frame. All colours here were read off the display, so Cra gives them as `color(display-p3 …)`.
- "Zap this" hides the element and puts a 38 pt cell on the shelf (10 pt from the card's left edge and from
  the shelf's top; 9 pt continuous corners; tintedLight; `square.slash` 13.5 pt in the ink), followed by
  "← Click to unzap" 21.5 pt past the last cell. The editor's Zap button then shows the count instead of the bolt.
- The pointer on a cell: the cell darkens (224/213/171), the page dims (black at 36 %: 36 → 23) and the hint
  becomes a capsule 3 pt past the cells, 28.5 pt tall, in the theme's ink, reading "**Restore** <selector>".
- A click on a cell unzaps at once, no question (the count drops). Arc 1.172.2 left the element hidden until a
  reload; Cra shows it again at once.
- Not measured: the gap between two cells (Arc stopped answering the pointer in Zap after AX presses; Cra uses
  8 pt), what Arc does when the shelf runs out of room (its IndividualZapCell has overflow controls), and the
  shelf in a light page's colours (Cra follows the toolbar colour and flips its text and separator).

## Previews, measured (Arc 1.172.1, Victor's signed-in Arc, 8 Nov 2026)

- Hovering a favorite that isn't the open tab shows the card about 0.25 s after the tile lights up (once the content is
  in hand; the first Gmail fetch took ~0.85 s); it grows from about 80 % and fades in over some 4 frames at 60 fps
  (opacity .21/.47/.76/.95/1). The pointer can move onto the card; once it has left tile and card, the card waits
  ~0.17 s and fades out, shrinking a little, over ~4 frames. Cra measured the same way: 0.28 s, .14/.29/.82/.97/1,
  0.15 s (CraCore FavoritePreviewMotion).
- Gmail: 238 pt wide, at most 270 pt (the fourth row peeks), rows 84 pt with 1 pt lines, 11 pt insets; sender semibold
  13 and its age ("50s", "1m", "3h"), subject 13, two grey lines 12; the pointer's row a lighter card 3 pt in; a 32 pt ＋
  9.5 pt from the bottom right. The card refreshes in place when mail arrives.
- Calendar: 238 × 255 pt, an hour 42 pt with "8 AM" (English, whatever the Mac's clock) at the top left, the current
  hour's line 13 pt under the top, a cream now line with a dot from 42 pt in, a filled gear and a ＋ at the bottom right.
  Gear: "Last fetch: Just now" (dimmed), Refresh, Disable Live Calendar. The favorite's menu starts with Live Calendar ▸:
  status, Refresh, ✓Show Hover Preview, ✓Show Time to Next Meeting, Show Next Meeting Link ▸ Never / On Start /
  ✓Two Minutes Before / Five / Ten. Arc's LiveCalendarClient (a hidden browser) says "Failed to update" for a calendar
  with events, so its event blocks, countdown and meeting link couldn't be seen: Cra's are its own, in the card's style.
  Cra reads the primary calendar the way Google's Calendar embed does (a hidden `calendar/u/<n>/embed` page asks the
  Calendar API through the page's own signed-in client), every 5 minutes and on hover when older than a minute.

## Library, measured (Arc 1.172.1, Victor's Arc, 8 Nov 2026)

- Media preview (MediaPreviewWindow): a pick doesn't leave the Library; a panel 199 pt in from the
  window's sides and 133 pt from top and bottom (1728 × 1084 pt window) grows out of the thumbnail in
  ~0.21 s, ghosting as it goes, over the window dimmed by about half. A 46 pt header: ✕, ‹ ›, the name
  and its age, then ⋯ and "Open in Preview ↗"; the picture fits 15 pt inside, over a blurred copy of
  itself. Cra: CraCore MediaPreview, Esc/← →/Space, ⋯ = Open, Show in Finder, Copy, Move to Trash.
- Esc leaves the Library on every page as its back arrow does (Arc's `LibraryCloseSource.escape`; tried live in
  Arc on Spaces and the other pages). Cra: CraCore `LibraryEscape`; an Esc that reached the window leaves, the page keeps
  its own while it has the keys and the Library stays (as in Arc 1.175), and a rename, a field being edited, an Easel canvas, a menu, a popover, a sheet or a dialog keeps its own.
  Before, Esc did nothing on Spaces or on any page picked after it. Scenario library-escape-closes.
- No ⋯ beside the search on Media and Boosts; the first item starts 15 pt (a media tile) or 10.5 pt
  (a boost's card) under the search field.
- Easels page: the media grid's tiles, two to a row, newest first, no day headers and no ⋯; each a light
  card (white 3 pt rim) with the easel drawn small, Arc's pink squiggle and the title in bold at its
  bottom left; right-click Delete (Cra asks first). Arc's "Your Easels are yours to keep / Export All
  Easels" banner is about Arc winding down and is *skip*.
- Easel pictures resize from their corners and keep their proportions, the opposite corner fixed
  (watched in Arc 8 Nov: 163 × 133 → 216 × 175 pt). A picked picture or shape has a square 2 pt outline
  on its edge (#7FB8D6) and a 7.5 pt ring with a 3 pt dark dot at each corner. Cra: CraCore Easel.resized, the diagonal resize
  cursors on a picked item's corners; rectangles and ellipses resize freely (⇧ keeps proportions).
- An easel picked on the Easels page opens in Peek (no toolbar, the canvas on #0B0B0B, only ✕ and ⤢;
  ⤢ makes it a tab with the veiled backdrop).
- A Peek with the address in the sidebar (Arc 1.174, checked live by the reporter of GitHub #648, 20 Nov
  2026): the card has no bar; the sidebar's address field shows the Peek's page while it is in front, and
  its ← → ↻, the field (command bar or edit in place) and Copy Link act on the Peek. Closing the Peek or
  showing another tab gives the field back to the tab. With the toolbar shown the card keeps its 32 pt bar
  (Arc 1.171). Cra: CraCore `PeekAddress`; scenarios peek-sidebar-address and peek-card-bar-with-toolbar.
  Cra's own: #493's "Hide the Peek toolbar until you need it" keeps a bar that slides in either way, and
  while the field shows a Peek it offers only Copy Link (pins and the Site Control Center are the tab's).
- Swipe to dismiss a Peek (GitHub #944, measured from the reporter's recording of Arc, 30 Nov 2026): two
  fingers to the right over the page around the card shrink it (to 97.2 %) and slide it right over its
  buttons, which move left; back left past the start it grows (to 103.6 %). Let go far enough right and it
  closes into its link from there; otherwise it settles back in 0.19 s. A swipe that starts left does
  nothing. ⇧⌘T bringing back a Peek grows it from the pointer and closes it back there, shrinking. Cra:
  CraCore `PeekSwipe`, `PeekLayout.reopenOrigin`; scenarios peek-swipe-dismiss and peek-reopen-from-pointer. It comes
  back with its back and forward list too (#2320): `ReopenClosedTab.ClosedPeek.history`, scenario
  peek-reopen-keeps-history.
  The finger travel for the whole shrink (100 pt) and the close (60 pt) aren't in a recording.
- Media grid: in a 305 pt column the tiles are 132 pt, 12 pt from the left, 16 pt apart, rows 8 pt
  apart; a video has a white ▶ over its picture.
- Downloads and Archived Tabs: a "Filter" pill (73 × 36 pt) beside the search opens a panel in its
  place: "Filter Archived Tabs" / "Filter Downloads…" and Done, then chips (Archived Tabs: How was the
  tab closed? Auto-Closed / Manually Closed; Where was the tab? Little Arc and each space. Downloads:
  Profiles); a picked chip is dark with white text. An archived row on hover shows a bin (remove) and
  a curved arrow (restore). A click on the row itself previews its page in a Peek over the Library, with ✕ and ⤢, and
  the tab stays archived; Expand (⌘O) opens it in the space on screen (#2320, giladgd's recording of Arc; Cra: scenario
  library-archive-preview). Restore follows an Air Traffic Control route that names a space or a Little Window, else the
  tab goes back to the space it was closed in (#2320; scenario library-restore-follows-routes), and so
  does an archived tab picked in the command bar (scenario command-bar-archived-follows-routes; Arc's own way not seen). A click on a
  downloaded picture previews it over the dimmed Library like a Media pick; other files open in their app (#2320, giladgd's
  picture of Arc; Cra: scenario library-download-picture-previews). Downloads' empty page: "Come back after you've found some cool stuff to
  save." Cra's Open Downloads Folder and Clear Archive moved to the rail buttons' right-click.
- A media pick's menu (its tile's right-click and the preview's ⋯): Copy Image, —, Send via iMessage,
  AirDrop, —, Show in Finder, —, Hide from Arc (Cra: "Hide from Cra"; the file stays on disk).
- The selected rail page's glyph and the Spaces page's + take the space's colours (an olive space: a
  cream disc with a dark mark), not a fixed blue.
- An easel's tile under the pointer (Arc 1.173.1, a 120 Hz screen recording read frame by frame,
  17 Nov 2026): the tile grows about its centre from 128.6 to 136.3 pt (× 1.06; the edges read to
  about ± 0.5 px, so 1.0625 nearly fits too) in 0.1 s, fast first with no overshoot, and its backing
  stands twice as far from the sidebar's colour; the same way back when the pointer leaves. Cra:
  CraCore EaselTileHover; the list leaves the top row's tiles room to grow. Not found in Arc's binary:
  the constant itself (its code holds 1.06 once, in an unrelated angle).
- Boost rows: the site's icon on a 43 pt light tile with a white rim, name 14 pt over the site; under
  the pointer a rounded card and a 36 × 22 pt switch; off = the tile struck through; right-click
  Rename (in place), Delete.

## Library from a hidden sidebar, measured (Arc 1.173.1, 18 Nov 2026)

Read frame by frame from a 120 Hz, 2x screen recording: a 250 pt sidebar hidden and out over the
page, 6 pt inside the window, and a 405 pt Library (CraCore `LibrarySwipe`, "From a hidden
sidebar"; the app's `MainWindowController`, `FloatingSidebarController.retreat`).

- With the sidebar hidden and out over the page, a swipe right on the first space brings the
  Library in docked, as from a docked sidebar. It slides in from the window's edge, under the
  floating sidebar, and pushes the page before it at the page's full width (the Google logo moved
  802 px for an 810 px Library).
- The floating sidebar goes back out toward the window's edge as the Library comes, two points for
  every three the page moves: the page's shift over the sidebar's was 1.43 to 1.53 in twelve frames
  (322 px for 211, 144 for 97). Its rows don't fade. The Library shows in the gap between the two
  from about 0.4 of the way.
- Swiping back before lifting brings the floating sidebar and the page back the same way.
- Landed, the Library is docked with the window's buttons, and the floating sidebar is gone.
- Leaving the Library by a swipe slides it out to the left with the page following, and ends on the
  hidden sidebar; the floating sidebar doesn't show on the way. It comes out again under the pointer
  as it always does.
- A window with one space swipes into the Library the same way.
- Not measured: another sidebar width (the two-for-three could be a share of the Library's width,
  as taken here, or the sidebar's own width and margin, which is 256 against 270 pt here), a
  sidebar on the right, and a mouse's back button over the floating sidebar (Cra takes it the same
  way in).

Toggle Sidebar from that Library (Arc 1.176.1, recorded by golfettina on PR #1254, 6 Dec 2026): ⌘S closes the Library
and leaves the tab sidebar docked; ⌘S again hides it. The toolbar's Sidebar button, shown beside the navigation
controls in that state, does the same. Cra follows (`SidebarToggle` sees the sidebar as hidden while
`libraryOpenedFromHidden`, and `toggleSidebar` docks the tab list in place).

## Little Arc from a link in another app, measured (Arc 1.173.1, Victor's Arc, 20 Nov 2026)

Measured with a probe app that clicks a link the way Slack does (LaunchServices, `NSWorkspace.open` with Arc's
app), with its own window just over Arc's main window, sampling the window server's order every 2 ms. Arc's
main window was on the left display, and Little Arc opened on the main one.

| Arc | Cra |
|---|---|
| Arc's main window rose over the other app's window 0.5 s after the click and stayed in front; Little Arc came up on the other display 1.2 s later | *Deviation, Victor 20 Nov 2026 (GitHub #607):* the browser windows stay behind the app the link came from. macOS raises Cra's main window as Cra comes forward for the link; it goes back in the same turn, before it shows, as macOS marks an activation that brings a link (`LittleWindowRaise.comesForwardForLink`, `BrowserWindowsBehind`; scenarios little-window-leaves-browser, little-window-no-browser-flash). Until 22 Dec 2026 it went back only as the link arrived, and showed in front for 50 to 80 ms. Before the fix it stayed in front, as in Arc |

## Left for later, and why

