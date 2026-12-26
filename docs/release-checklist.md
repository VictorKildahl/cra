# Release checklist

Most closed issues are pinned by a locked test (rule 8 in [testing.md](testing.md),
`Tests/promises/`). This page covers the rest: what only a person can check in a real
window (a real site, the GPU, full-screen Spaces, how something feels), and the issues still
waiting for a hook or a move into CraCore before a test can pin them.

Before tagging a release, run through the checks for every area the release touched, on the
built release app with a test profile. Note anything that fails in the release's issue or PR.

## Manual checks

### Locked spaces

- **Discussion #929:** the `space-lock` scenario answers macOS's prompt itself, so the real one needs a person. Right-click a
  space, Lock Space…, then Unlock: macOS asks for Touch ID. Cancel leaves it locked. Three wrong fingers, a Mac without
  Touch ID and a closed lid each offer the Mac's password, and it opens the space. Quit Cra and open it again: the space
  is locked, and Remove Space Lock… asks and takes the lock off.

### Themes and window chrome

- **Clear glass favorites (Ideas #290):** on macOS 26, Settings ▸ Design ▸ Sidebar ▸ Liquid Glass sidebar controls with
  Glass style ▸ Clear, pin three tabs, drag a fourth over the tiles and away, drag one tile to another place, and narrow
  and widen the sidebar: each tile's glass covers the whole tile every time, never part of it, and the open tile's ring
  (a colourful icon's own colours, soft white otherwise) follows its edge. The `clear-glass-tile-sizes` scenario pins the
  sizes the views take; how the glass draws needs the eye.

- **#739:** with Settings ▸ Icon on Segments (check `defaults read dk.kildahl.cra appIcon`: a ready-made pick is
  drawn as it is, by design; a mark on another background follows the style as Segments does, #1399), System Settings ▸ Appearance ▸ Icon & widget style set to Dark, then Clear and Tinted,
  turns Cra's Dock icon dark, glassy and tinted like the other apps' (the Icon Composer icon, resources/AppIcon.icon,
  compiled into Assets.car; AppIconCatalogTests). Default is Gilad's white glass tile, with the white border round the
  C in every style (PR #935). On macOS 14 or 15 the .icns rendered from the same icon shows. Built on Xcode 27, check it on macOS 26 too, not only 27.
- **#1321 (was #1107):** the traffic lights are drawn as in Apple's apps (Victor, 7 Dec 2026): red, yellow and green
  while the browser window is in use, also with a page focused, and grey with another app in front, where the docked
  sidebar turns to its inactive look too (#156). The floating sidebar's (⌃Space) are in colour as it slides out, before
  any click, and an empty click in it changes nothing. Hovering grey ones shows the colours and ×, − and the arrows. On
  macOS 26 and later as on 14 and 15. The `window-buttons-colour` scenario and FloatingSidebarTests check what the
  buttons ask their window; this is how they look.
- **#372:** Settings opens at 684 × 650 pt on the first tab (your first name, "Cra" without one) every time, whatever tab it was closed on, and ⌘W closes it. Go through the
  ten tabs in dark and in light: the window is the system's window colour (not Arc's navy, Victor 12 Nov 2026), the chosen tab's pill
  (white 10 % with a hairline in dark, white with a shadow in light), 36 × 16 pt switches, the cards, Max's banner (Cra's mark and "Max"),
  Links' picture, Shortcuts' key caps and search ("command e"), Icon's preview beside its mark and background rows, over the ready-made row (each tile's blue ring on the one in use, none on a ready-made pick's mark and background), Profiles' list beside its cards. Switching tabs is
  instant: nothing fades or resizes. The first tab: the default-browser banner (only while Cra isn't the default), the member card (your macOS
  name, its colour and nickname, EARLY '26, a months stamp after a month), Share / Save / Copy under it (the saved PNG is the card at 2x),
  and Share Cra: the sheet's COPY LINK puts the tagged crabrowser.app/move-from-arc link on the clipboard and Share… offers Messages and Mail
  (Cra ▸ Share Cra and the command bar's Share Cra open the same sheet on the browser window). (The scenario checks the
  size, the tab order and the first tab; this is how it looks.)
- **Displays:** On a Mac with two displays of different scale (a 2x and a 1x), drag the window from one display to the other and
  back, several times, by the strip above the toolbar, by the toolbar's URL and by the sidebar's top next to the traffic lights:
  the window stays under the pointer the whole way, with no jump at the crossing and no flicker. AppKit's screen-layout adjustment
  ran mid-drag for a window a window controller owns (16 Nov 2026); `CraWindow` skips it for moves the window server reports. The
  `window-frame-adjust` scenario only checks that answer is in place; a test copy never crosses a display. After the drag, open a
  `<select>` on a page: its menu opens on the control, not a display's width away (21 Nov 2026). The
  `window-frame-after-move` scenario sends the window the server's report of such a move, not a real drag.
- **Reload arrow on a 1x display:** run `CRA_TEST_SCREEN=<the 1x display's name> scripts/scenario.sh
  sidebar-reload-drift` (it turns on Liquid Glass sidebar controls itself): the arrow stays centred in its button after a load and a reload (#1805). On a 2x
  display the scenario passes without the fix too, and the nightly runs are at 2x.

- **Library ▸ Spaces theme editor:** open and close the editor with a card’s brush on both sides
  of the screen. Check that the panel grows and shrinks from the edge facing the brush.
  Move the window down. The editor can extend above it and must stay clear of the menu bar and Dock.
- **#155:** a space on Auto, with one colour or two, changes look when macOS switches between
  light and dark. A space on Light or Dark doesn't.
- **#37:** over scrolling text, the sidebar stays blurred in every frame, with no hover.
- **#2459:** with a translucent theme and Reduce transparency off, hovering a tab's × lights up only its square, no
  taller patch. By eye: it never shows in a screenshot or recording.
- **#83, #132:** activating the window shows a flat fill for a moment, never a sharp unblurred
  frame. In full screen a solid space sits on the wallpaper tint, not near-black.
- **#156:** with Reduce transparency on, the sidebar is one flat colour across activations and
  swipes. With it off, a Dock restore and Stage Manager show no matte frame, and a ⌃←/⌃→
  full-screen round trip doesn't step.
- **#46:** waking a slept tab in dark mode shows a black page area, not white.
- **#6, #483:** a new window's empty card has rounded corners, is white over the space's colour
  (stronger in light themes and faint in dark), casts the page card's soft shadow, and remains
  below the find and status bars.
- **#24:** edge to edge, there is no margin and the card is square, with the sidebar shown and
  hidden.
- **#464:** with Settings ▸ Design ▸ Sidebar ▸ Sidebar on the right, the sidebar and its traffic lights sit on the
  right, ⌘S slides it out to the right and back, and dragging its left edge resizes it (snap and
  drag-to-hide too). Hidden, the right edge brings it out on Arc's spring with its shadow and the
  window's rounded corners clipping it; folder, pinned-tab and favorite previews open to its left.
  (The scenario checks where things are; this is how the motion looks.)
- **#10:** neighbouring tab highlights keep a 5 pt gap.
- **Library ▸ Spaces controls:** hover a card header and its buttons, then the +. Check that the
  header stays highlighted between controls and the disc fills inward and pulses just once.
- **#11:** the Library glyph is centred in its hover square.
- **#39:** the header chevron is about 12.5 pt and points right when the pinned tabs are
  collapsed.
- **#31, #48:** the tab-list scroller shows a 4 pt knob 3 pt from the edge with "When
  scrolling", and a 5 pt knob with "Always".
- **#544:** with "When scrolling", flick a long tab list up and down on the trackpad, touching down
  again while it still glides: the knob stays up the whole time, without blinking at each touch, and a
  two-finger swipe between spaces from a list at rest shows no knob. (`ListKnobGate` decides; no test
  can post a trackpad gesture's phases.)
- **#189:** colour swatches grow on hover and shrink when pressed; "Back to Pinned URL" slides
  in over 0.16 s.
- **#88:** importing from Arc copies its Show Full URL setting.
- **#1201:** on macOS 15 or later, Translate on a page in a language the Mac hasn't downloaded (System Settings ▸ General ▸ Language & Region ▸ Translation Languages) shows macOS's download prompt in the window; after Download the page is translated, and Cancel ends with Arc's "Translation error" toast and the page as it was.
- **PR #269:** in Settings, the selected source-list row is inset 10 pt from both sidebar edges
  (glyph 20 pt and label 49 pt from the edge, as in Dia 1.55.1), and scrolling Performance or Advanced
  never draws under the back/forward pill or the pane title.
- **#701:** open an extension's popup from the toolbar (Element Remover or 1Password) on macOS 26 and 27: the page
  sits inside the window's thin border on both sides and the bottom, and its bottom corners follow the window's
  rounded ones (no square corner past the border). The scenario checks the geometry and the mask; the pixels need an eye.
- **#701, Inspect:** right-click inside an extension's popup (Bitwarden, 1Password) and choose Inspect: Chromium's
  DevTools window opens on the popup and the popup stays open while you click around DevTools; a click in a Cra
  window then closes it. The harness covers the focus rule with a stand-in window; the real Inspect needs a hand.
- **#400 (macOS 27 only):** a white page with DevTools docked right and set to dark, toolbar shown,
  Edge to edge on and off: no white shows at any corner of the page or DevTools. This Mac runs
  macOS 26, where the test stands in for 27 with AppKit's own window radius; ask the reporter to confirm.
- **#1819 (macOS 27, PROLED MacBook Pro only):** push a Cra window into the screen's bottom-right corner, then the
  bottom-left, at Arc's margin, a 3 pt margin and Edge to edge (with and without Rounded corners): the page's corner
  there rounds with the window's, concentric with it, and the other three keep their round; nothing shows past the
  window's corner, also in a split and with the sidebar docked (its card corner beside the sidebar stays as it was).
  `cra://debug?windowState` adds `pageCorners=` and `windowCorners=` (top-left, top-right, bottom-left, bottom-right)
  there. `WindowCornersTests` pins the decision; no Mac here runs macOS 27 or has those screen corners, so ask the
  reporter (cryptoAlgorithm) to check it.
- **#2275 (macOS 27, PROLED MacBook Pro only):** the same window in the bottom-left corner with the sidebar hidden and
  a dark space: bring the floating sidebar out. Its bottom-left corner rounds with the window's, concentric with it,
  its outline runs round it unbroken, and no smaller corner, grey blur or shadow shows under it; the other three keep
  Arc's 12 pt. With it hidden the page card's shadow follows the card's rounder corner too. The
  `floating-sidebar-window-corners` scenario stands macOS 27's corners in (`cra://debug?windowCorners=`); the real
  screen corner needs the reporter (cryptoAlgorithm).
- **#533 (macOS 27 only):** Cra alone on a second display playing a YouTube video with sound; click
  another app on the first display: the video keeps playing in its tab. Cover Cra's window with
  another app, or minimise it: the video goes to Picture in Picture. macOS 26 never called the window
  not visible here, so WindowCoverageTests and `window-coverage-own-parts` stand in; ask the reporter.
- **#550 (macOS 27 only):** in macOS full screen with the sidebar hidden, bring it out over a white
  page and a pink one: its top rests 5 pt below the screen's edge and its shadow touches it all round,
  with no strip of page colour above it. macOS 26 places the panels right without the fix, so
  FloatingSidebarTests (AppKit's own constraint) and `floating-sidebar-shadow` stand in; ask the reporter.
- **#1672 (macOS 27 only):** two Cra windows with a see-through theme over a busy wallpaper, one key: under each the
  shadow is a soft dark fade, as under the other apps' windows, never a light box with hard edges. On 27.0 to 27.2 the
  window keeps the system's shadow (WindowShadow.drawsShadow); the `window-shadow-macos27` scenario checks which shadow it
  picks with the macOS 27 way forced, this is how it looks. Ask the reporter.
- **#2266 (macOS 27.3 and later):** the same two windows: from 27.3 Cra draws the shadow itself again, so it must still
  be the soft dark fade, also under a maximized window (no see-through band under its bottom edge, #1688), and an idle,
  visible see-through window must leave the GPU near where it is with the window hidden (Activity Monitor ▸ Window ▸ GPU
  History, or `ioreg -r -d 1 -c IOAccelerator`'s "Device Utilization %"). `window-shadow-macos27-3` checks which shadow it
  picks; no Mac here runs 27.3, so ask zhanglolo or aerialascent.
- **#1693 (macOS 26 and 27):** a Cra window with a see-through theme and another app's window, then Mission Control: hovered,
  the blue outline hugs the Cra window as it does the other one, and no separate shadow thumbnail shows. Then drag the
  window (the shadow moves with it, no trail), swipe to another desktop and back (the shadow goes and comes with the
  window), minimize and bring it back. The outline is the Dock's, so `window-outline-macos26` and `window-outline-macos27`
  check what it is drawn round (no attached window reaches outside).
- **#2810 (macOS 27.3 and later):** two Cra windows with a see-through theme, each on its own desktop. Open Mission Control
  with a slow three-finger swipe: no full-size shadow stays behind the shrinking window. Pick the other desktop: the first
  window's shadow isn't there, and it is under its window again back on the first one.
  `window-shadow-mission-control-macos27` plays 27.3 on the macOS it runs on.
- **#1238 (macOS 27 only):** with a window in macOS full screen, ⇧⌘N, then close the new window with the close
  button in the title bar macOS slides down (and once with ⇧⌘W): it leaves full screen, closes, and Mission Control
  shows no black "Fullscreen" Space left behind. macOS 26's own close takes the Space, so FullScreenWindowCloseTests
  and `close-fullscreen-window-space` (the macOS 27 way forced) stand in; ask the reporter.

### Boosts

- **Library Boost switch:** hover a Boost and switch it off and on. The knob and track move and change
  colour together over 150 ms. Reverse a click in mid-flight to check that the knob starts where it is.
  With Reduce Motion on, both update immediately. `library-boost-switch` checks that the two states
  save while the Library stays open; the recorded frames check the motion.

- **#478:** open a Boost on a page of dark and light text, tint it, then drag the small wheel handle
  away from the big one: only the small handle moves, dark pixels change hue and light ones keep the
  big handle's hue. Drag the big handle afterwards: the offset between them stays. The connector
  follows the orbit and keeps its direction past half a turn. Either dot has three sizes: at rest,
  larger under the pointer, and largest while held and hovered, with no pointer change. CraCore pins
  the geometry and the colourize; only the gesture and the hover animation need a person to watch them.
- **PR #889:** open the Boost editor beside Arc's on the same site, untinted and then tinted: the frame's
  width and corners, the ring's colours, the dot grid, the faint colour wash on the face and the hairline
  round each handle look the same. CraCore pins the ring's colour stops; the drawing needs an eye.
- **The Web Store Boost:** on a new test profile, open an extension's page on chromewebstore.google.com (uBlock
  Origin Lite): the install button reads "Add to Cra", and no "Switch to Chrome to install extensions and themes"
  banner shows, as in Arc 1.176.0. Nor does Google's newer "Switch to Chrome?" popup under the account bar, which Arc
  still shows (Google shows it to a new visitor: clear the test profile's cookies first; turned off, it comes back).
  Library ▸ Boosts lists "Add to Cra" for the store; its right-click menu has Turn
  Off and no Rename or Delete, and the Site Control Center's row has no chevron. Turned off, a reload brings the banner
  and "Add to Chrome" back. CraCore pins the merge, the switch and the script on a stand-in page (BuiltInBoostsTests);
  google.com's HSTS keeps the store off the scenarios' plain-HTTP server, so the real page needs a person.

### Sidebar, tabs and the command bar

- **Discussions #637:** with Settings ▸ Design ▸ Sidebar ▸ Tab size at a height of 28 pt and text sizes of 11 and 14, a busy sidebar (favorites,
  pinned folders, a split, a tab playing sound, developer-mode rows with their host line) looks tidy: titles, favicons, the
  close button and the speaker are centred and not clipped, and dragging either slider changes every open window at once.
- **#794:** with Japanese (Romaji) input on, the Kana key (or Karabiner's ⌘ tap that sends it) switches to Japanese and Eisu back,
  in the command bar, a tab's rename field and the find bar as on a web page (kana-key-cra-fields checks the routing).
- **#483:** with no selected tab and the sidebar saved hidden, it comes straight out floating and
  stays visible when the pointer leaves and when another app comes to the front. Its button switches
  between docked and floating. Open a page: it remains while the pointer is over it, then slides away
  when the pointer leaves. Switch to an empty space and it comes straight back.
- **#483, docking:** dock the sidebar from floating over both the empty card and a real page. It grows
  into place, its corners square and its shadow fades without the page jumping. Undocking in the empty
  window still snaps to floating; smoothing that direction is a follow-up.

- **PR #268, ⌘T:** next to Arc on a themed space and on a default one: the selected row is the
  space's colour (gold on a gold space), white text and a white arrow tile; the info badge takes the
  space's darkest tone. Recent open tabs show "Switch to Tab" before typing. Arrow through results
  and check every row's inks follow the selection; long titles truncate before the trailing action.

- **#2320, resting drag:** with a real pointer, hold a tab still on the middle of a closed folder, then a file from the
  Finder on a tab: each row lights up, blinks twice and opens after the Mac's own spring-loading wait. A scenario can't
  rest a real pointer.
- **#419/#422, insertion line:** drag a tab between two Today rows, then a page's link, with a real
  pointer, on a dark space and a light one: a hollow ring 2 pt before the favicons, then a line to 3 pt
  inside the row, near-white on dark. Put it next to Arc's on the same spaces; Arc's ink was measured
  only on a dark space (#EFEFEC over #383830), so check the light one.

- **#971, Dia's drag gap:** with Open folders on cards on, drag a Today tab down past three tabs, into an
  open group, past its last tab, onto a closed folder, and an open group by its header, with a real
  pointer, next to Dia 1.60.1: no line; the rows slide 41 pt in about 0.12 s, easing out; the floating
  row is the open tab's look with its ✕, a little see-through, no shadow, 38 pt high, its middle 9 pt
  above the pointer, and it takes the width and indent of the level it will land at as Dia's does,
  without a jump (a dragged open group floats as its whole card); a closed folder's box slides down in
  its color with the rows; a dropped row is in place at once.

- **#393, Ask on Page:** with Apple Intelligence on and Settings ▸ Max ▸ Ask on Page on, press ⌘F on a
  long article: the card reads "Find or ask…"; typing a word finds it (count, ↑ ↓, highlights in the
  page). Type a question: Return asks once the count says 0 (Ask asks at once). The question in the space's
  colour, "This page was long, so I read the first N%.", an answer with its key words in bold and a quote on
  a rule. Find on Page selects and scrolls to the whole quote in the page, also one across a Wikipedia "[3]";
  a quote the page doesn't have says "Quote not found" when the answer is done. Ask a follow-up; past 450 pt the conversation scrolls
  with fades. Esc or ✕ closes it and the next ⌘F starts over. Compare with Arc's card on the same page
  (Arc's own numbers are in arc-reverse-engineering.md; its placement, corner and colours weren't read).

- **#1097, Ask on Page in a Peek:** the same settings, ⇧-click a link to a long article so it opens in a
  Peek, and ⌘F there: the same card over the Peek's page, top trailing, in the space's colour. Ask a
  question, then Find on Page: the quote is selected and scrolled to in the Peek, not in the tab behind it.
  Esc closes the card and leaves the Peek open. `ask-on-page-peek` covers the rest with the test model.

- **#417, Ask on Page follow-ups:** on a long article ask something the page can't answer ("why did el
  salvador succeed?"), then "Summarize the key points of this article in bullet points": the second answer
  is a summary, not the first answer again, and no answer starts with "BEGIN DIALOGUE", "Human:" or a made-up
  question. Then a factual follow-up gets its own quote. The model is on-device and varies, so ask a few times.
  On a release-notes page (crabrowser.app's 0.1.43 notes), ask "summarize the top features", then "list out
  all the features released today": each answer is a list of at most eight short points, one per line, with
  no quotes and no Find on Page, naming more than the first feature and no point twice. "Summarize it with
  quotes" still quotes the page.

- **Ask on Page, long answers and unanswerable questions:** ask a long article something it doesn't say
  ("why did el salvador succeed?"): the answer never quotes a solar-power page or J.W. Peters. Known on
  the on-device model (16 Nov 2026): it often adds page quotes that don't answer such a question, and it
  refuses some topics (slavery, disasters, religion) with "Sorry, I encountered an error". Ask for "the
  key points of this entire article in detailed bullet points": the window and the page keep scrolling smoothly
  while it writes, and the answer never vanishes and starts over.

- **#407, Instant Links:** with Apple Intelligence on and Settings ▸ Max ▸ Instant Links on, type
  "top 3 pizza places in naples" in ⌘T and press Shift-Return: the bar closes, "Searching the web for you…"
  shows at the top of Today with the flower turning once a second and the selected row's fill, and about 3 s later
  three tabs of real Google results replace it, the first selected. Try "greek and italian restaurants in a
  split" (a split of two at the top of Today), "folder of ramen recipes" (a folder of 5 at the end of Pinned,
  named after the phrase) and an Italian phrase ("le 4 migliori piste da sci in friuli": 4 tabs). Return on the
  same text still searches normally, and with the setting off Shift-Return does too. Run it in a fresh profile
  for the first run (the model's first answer is slower), in an incognito space (the engine's own results page
  opens) and with Reduce Motion on (the flower stands still). Put the row and the flower next to Arc's on the
  same phrase. Find a phrase the model refuses (a guardrail's false positive: "youtube mkbhd" did once) or one
  in a language it doesn't support, and check it opens the phrase as a plain search, not the error row.
  Google blocks hidden pages now and then: with its page unreadable (a captcha or `/sorry`) a search opens
  Google's results page as one tab, whatever the count, and four searches at once in one profile ("greek, italian,
  thai and indian restaurants in a split") can trip Google's `/sorry`, so try that once and note what opened.

- **PR #324, 5-Second Previews:** with Apple Intelligence on and Settings ▸ Max ▸ 5-Second Previews
  on, rest 1 s on a story title on Hacker News, a Google result and a link in a post on X: a loading
  card hangs under the link, then the answer streams in (picture, bold line, 2–4 rows), next to Arc's
  on the same link (arc-reverse-engineering.md has its measurements). A story's "comments" link, a
  Google side-panel link and a plain hover on any other site show nothing; Shift held as the pointer
  reaches a link shows the answer, or the small card for a link within the site. Leaving the link
  closes it at once unless the pointer is on the card. Share ▸ Copy as Text and Copy as Image paste as
  Arc's do. Check a beige and a dark space, 1x and 2x.

- **Music notes:** on a release build, play a favorite on YouTube Music, SoundCloud or Spotify
  (the 1x/2x side-by-side with Arc used nts.live and a local tone, 11–12 Nov). Notes rise from the
  icon's top edge, stop 8 pt above the top row and in lower rows drift over the tile above. Pause:
  they go at once, and a quick resume brings them back. Mute and Reduce Motion: they keep floating,
  as Arc's do. A regular YouTube video shows none. By hand: split favorites in both orientations,
  dragging a playing favorite, space swipes and a space with no favorites, for clipping
  regressions. If notes look denser or wider than Arc's, take a minute-long recording of each.

- **#196:** hover a Today tab and move onto its ✕ several times. The ✕ never vanishes before
  the click.
- **#7:** click a tab while moving the pointer a few points on a trackpad. It opens.
- **#429:** two windows on pages with a text field. Press ⌘L in the first, then click the second's
  field without closing the bar, and type and paste. The text lands in the second window, never the
  first. Do the same from a Little Window's bar.
- **#551:** ⌘T, type part of an address, ⌘Tab to another app and back. The bar is still open with
  what was typed and takes typing at once; while the other app was in front it stayed behind that
  app's windows. Leave again and come back by clicking the page: the bar closes. Same with ⌘L in a
  Little Window.
- **Row press:** next to Arc, hold the button on a pinned tab, a Today tab, a split, New Tab and a
  Favorites tile. Each pushes in slightly about its centre (a tile a little more) and springs back
  on release; a drag doesn't leave it pushed in, a double-click on a tab dips once, folders don't move.
- **#3, #208:** a middle click on a sidebar tab row closes it; one in a page never does. ⇧⌘J
  opens Downloads in the sidebar; Esc or the back arrow closes the Library.
- **#233:** with a real mouse, its back button over the sidebar goes to the previous space and
  forward to the next, docked and in the hidden sidebar (⌘S); over a page they still go back and
  forward in the tab's history. A mouse that emits button 3/4 does this on mouse-up. An MX Master
  with Logi Options+ does not: set Back/Forward to the keystrokes ⌥← and ⌥→ (a plain shortcut, not
  the smart Back gesture) on the Cra profile. Console should log `Cra: mouse key back:`. The
  scenario never sees a real button or that key, so only this check proves the monitor does.
  With Options+'s own Back and Forward assignments (the gesture, an MX Ergo's default) the same
  holds: Console logs `Cra: mouse swipe back:`. In Split View the pane under the pointer goes back,
  not the focused one, and a tab a link opened stays open when it has nothing behind it, as in Arc (only
  the toolbar's Back, ⌘[ and a two-finger swipe close it). The scenario `mouse-back-link-tab` sends both
  the button and the swipe event; this check is that a real mouse and Options+ send those.
- **#714:** ⌥← / ⌥→ typed on the keyboard reach the page: on a YouTube video with chapters they skip to the
  previous and next chapter, and the tab stays (Console: `Cra: mouse key back: left for the page, typed on the
  keyboard`). Then the #233 check above with Logi Options+'s ⌥← / ⌥→ keystrokes: they must still go back and
  forward, which proves Options+ posts them from its own process (an event from the keyboard has source process 0).
  If Options+ types them as a keyboard does, they reach the page instead and #233's keystroke assignment needs
  another tell.
- **#260:** on a built-in trackpad, every space change by a two-finger swipe over the sidebar
  ticks once: a short flick, a slow drag (since #1392 the tick comes as it sets off), and a swipe
  into the Library and back out. A sideways wheel never ticks (Arc). `PageDetentHaptics` holds the rule; only a finger feels the tick.
- **#1392:** every swipe between spaces ticks once, as the sidebar sets off toward the next space,
  so a quick flick lifted early ticks every time; a slow drag adds none at half, and back past half
  ticks for home. With Settings ▸ Advanced ▸ "Haptic feedback when switching spaces" off, no swipe
  ticks at all.
- **#370:** on a built-in trackpad, click a link that opens a new tab, then swipe back with two
  fingers over its page: Chromium's back arrow shows, and letting go closes the tab and shows the
  one the link was clicked in, as the Back button does. On a pinned tab or a split pane with no
  history the arrow never shows; a tab with pages behind it swipes through those first. The
  `swipe-back` scenario asks the swipe's two questions (`cra://debug?swipeBack=`); only a finger
  makes the gesture.
- **#495:** open a Little Window (⌥⌘N, then a page, or a link from another app) and swipe back with
  two fingers over its page: Chromium's back arrow shows, and letting go closes the window, as ⌘[
  does. A page it went on to comes first; a Peek never closes this way. The
  `little-window-swipe-back` scenario asks the swipe's questions (`cra://debug?littleSwipeBack=`).
  The same swipe over the window's address bar does the same, and a swipe to the left there goes
  forward (`little-window-bar-swipe` feeds the bar trackpad events, `cra://debug?littleBarSwipe=`).
- **Library ▸ Spaces reorder:** drag a card diagonally by its handle, cross another card and return.
  Check the gap follows the pointer, Escape restores the order and the card never flashes on pickup or drop.
- **#12:** a two-finger swipe in the hidden sidebar (⌘S) switches spaces, and the next space
  draws mid-swipe. There is one link bubble only, and the dashed ring shows only on a
  cross-space keyboard switch.
- **#28:** the speaker sits between favicon and title, a click mutes, and it doesn't blink
  between tracks.
- **#47:** ⌘T highlights the New Tab row; the list scrolls only enough to show the active row.
- **#85, #543:** ⌘Return keeps the bar open; the "New Tab Created" toast shows only while the sidebar
  is hidden, for a ⌘-clicked, middle-clicked or Open Link in New Tab link too.
- **#92:** in a Little Window, ⌃⌘2 sends the page to the window already on space 2.
- **#174:** with a page text field focused, ⌘Space switches input source and ⌘` switches
  windows.
- **#194:** in Google Docs, ⇧⌘C copies the URL instead of opening Word count; DevTools still
  gets ⇧⌘C.
- **#192:** in a page's rich text field, ⇧⌘V pastes plain text. (That Edit ▸ Paste and Match Style is enabled
  there, also after an installed site's window has opened (#2333): `paste-match-style-delegate`, and
  `paste-match-style-web-app` from the real menu.)
- **#33:** hover the player stack: check the volume slider, the Picture in Picture button, and
  the light card in a light space.
- **#382:** rest the pointer where ⌘T's third row will appear and press ⌘T without touching the
  mouse: the top row stays selected (Return opens it); type, and the rows that change under the
  still pointer leave the top row selected too; move the pointer a little and the row under it
  takes the selection. HoverGateTests pins the rule; this checks AppKit's events on a real screen.

- **#1217:** in Google Sheets (signed in), put `60%` in A1 and `0.04` in A2, copy A1, select A2 and press ⌥⌘V: A2
  shows `4%` (Paste format only), as in Chrome. In a plain field on another site ⌥⌘V still pastes, and with nothing
  focused it opens the copied link (#610). The `paste-and-go` scenario checks a field that keeps the key; this is Sheets.
- **Sidebar in Chrome's bookmarks (@rei_notion, 18 Dec 2026):** open chrome://bookmarks, choose ⋮ ▸ Export bookmarks and
  Save: the file lists the bookmarks bar with a folder per space (its emoji and name), its Favorites folder, then its pinned
  folders and tabs in sidebar order; Today tabs are not in it. The sidebar-bookmarks scenario opens the save sheet but can't
  press Save (macOS hosts the panel outside the app).

### Peek, Little Window, Picture in Picture, split view, Capture

- **Prime Video ads on Safari's engine:** with Block ads on Strict, play a free, ad-supported episode: each break is
  jumped over and playback goes on. `filter-hls-skip` covers a stand-in stream; Amazon's stream changes.
- **Subtitles in Picture in Picture (Discussion #2485):** on YouTube and on Prime Video with Safari's Engine off, turn
  subtitles on and start Picture in Picture: the line shows at the bottom of the window and keeps up with another tab in
  front. `pip-subtitles` covers a text track and a player laying out its text as YouTube does; the real players change.
- **#2680:** turn on Settings ▸ Tabs & Links ▸ Behavior ▸ "Tuck Picture in Picture away at the screen's edge" and drag a
  playing video's window past the right edge with the mouse, held by its middle and by its right end: a strip with a chevron
  stays, and the sound goes on. Click the strip, then tuck it away again and drag the strip in: both times it is back where
  it was. Then the left edge, with the Dock on that side too. Then two fingers on the trackpad instead of the mouse, let go
  slowly and with a flick: past the edge the window tucks away, and a flick from mid-screen still goes to a corner.
- **#2400:** with Cra in full screen, a video in Picture in Picture on a desktop and another app in front, pinch and swipe
  over the window before any click: a pinch does nothing, and the app keeps the keyboard (type while you swipe). Click the
  window once, then pinch, slowly and fast: it resizes each time and the desktop stays. A second later Space and the arrow
  keys still control the video. Click in the other app and type: the text goes there, and a pinch does nothing again.
  Click the window, pinch and at once swipe to Cra's Space: you stay there. Close the video's tab while it is in Picture
  in Picture: no `CraPinchHelper` is left in Activity Monitor. (`PictureInPicturePinchHelperTests` checks which touches
  count and whose turn it is; only a trackpad sends the pinch.)
- **#741:** with a video in Picture in Picture and another app in front, pinch over the window: nothing happens, as in
  Arc (macOS gives a pinch only to the app in front). Click the window once: Cra comes forward (its menu bar), no
  browser window shows even for a moment, and a pinch now resizes it, again and again. The other app's windows stay
  in front of Cra's browser window. Do it once from another app's full-screen Space too (#206): you stay on that Space.
  (`pip-pinch-background` checks the click's decision in a test copy, which never comes forward.)
- **#2394:** with Cra in full screen and a YouTube video playing, swipe on the trackpad to a desktop, resize the Picture
  in Picture window by a corner, and swipe back without a click: the video comes home. Once more with a slow swipe back.
  One left alone comes home too, and one opened with the page's own button stays (#2017). (`WindowCoverageTests` checks
  the decision; ⌃→ from a scenario brought Cra forward another way and the video home without the fix.)
- **#2326:** with Dark websites on, Gmail in a light theme and in a picture theme is drawn dark, and YouTube's own
  dark theme keeps its look with no flash as it loads (the fixture stands in for Gmail, which needs an account). In the
  picture theme, scroll a newsletter with dark and white parts and resize the window: Gmail stays dark throughout.
- **Dark websites, real sites:** with Dark websites on, open linkedin.com and reddit.com signed out and signed in: both
  are drawn dark and nothing flashes, Google's sign-in box included (scenario `dark-websites-light-dark` stands in).
- **#1061:** play a YouTube video aloud, then switch away and back quickly a dozen times (about 1.5 s on the other tab,
  sometimes right after switching to another video). Every return puts the video back in the page, never "Playing in
  picture-in-picture" over a black player; if one ever sticks, `document.exitPictureInPicture()` in DevTools settles at
  once and the video comes home. Needs YouTube: a plain video passes 12 fast returns, and the stuck state (the page
  keeps its video in Picture in Picture after the browser's session is gone) was never reached in a test copy. The fix is
  in the engine (`cra-pip-session-gone.patch`: a session the browser drops ends Picture in Picture in the page).
- **#373:** with Settings ▸ Links ▸ "⌥⌘-click opens a Little Window" on (on by default since #1771), hold ⌥ and ⌘ and
  click a link on a page with the pointer: the link opens in a Little Window and the page stays where it is, from
  a normal tab, a pinned tab, a target=_blank link and a WebKit tab (a DRM site, whose page gets no posted click). With the switch off, ⌥⌘-click opens Split View (#298);
  with ⇧ or ⌃ down as well, it is another click. (`option-command-click-little-window` posts the click through
  the app's event queue; a click from the hardware, with the keys held on the keyboard, is this line.)
- **Little Window opening:** with the pointer on a link in another app (Mail, Notes), click it and record the screen at
  60 fps, once with Cra hidden and once with that app's window over Cra's browser window. The strip, "Open in" and a
  blank page area grow together out of the pointer, in front of the other app's window from the first frame: five to
  seven sizes on the way, none held longer than 50 ms, the full size within 150 ms of the first. The page loads at
  full size and takes the keyboard. With Reduce Motion on, the window opens at full size. ⌥⌘N always shows its card
  at its final size with the command bar in it.
- **#435:** with Settings ▸ Links ▸ "Hide the Little Window toolbar until you need it" on, open a Little Window
  over another app and rest the pointer at its top edge: the bar and the traffic lights slide in over the page,
  which doesn't move; move down past the bar and they go. Open "Open in"'s list and the command bar from the bar:
  it stays out while they are open. (`little-window-toolbar-auto-hide` checks the layout, the strip and the keep
  zone through `cra://debug`; the real pointer's events over the page's view are this line.)
- **#493:** with Settings ▸ Links ▸ "Hide the Peek toolbar until you need it" on, Shift-click a link: the Peek's
  page fills the card. Rest the pointer at the card's top edge: its bar slides in over the page, which doesn't move;
  move down past the bar and it goes. ⌘L opens the address with the bar away, and ✕, Expand and Add to Split beside
  the card still work. (`peek-toolbar-auto-hide` checks the layout, the strip and the keep zone through
  `cra://debug`; the real pointer's events over the card are this line.)
- **#520:** open Gmail in a Peek (Shift-click a mail.google.com link, signed in) and press Escape: Close turns
  into the red Confirm pill, and a second Escape closes the Peek. A quick double Escape closes it at once. Then a
  plain site (github.com) in a Peek: one Escape closes it. (`peek-escape-closes` and `peek-escape-page-uses-it`
  stand in for Gmail with a page that cancels Escape; Gmail's own key handling, which can change, is this line.)
- **#381:** click a link to another site in a favorite, next to Arc doing the same: the peeked page's
  favicon springs onto the tile's top right corner on a white square (black in a dark space), 4 pt
  past the corner, with a soft shadow, and springs off when the Peek closes. Check a split favorite
  too. (`favorite-peek-badge` checks the frame and that nothing clips it; Arc's values come from its
  code, so the side-by-side with Arc and the spring's feel are this line.)
- **PR #221:** opening a Peek fades the page behind and draws it back a little, its margins widening
  while the sidebar stays still, and closing brings it back in one smooth motion with no jump at the
  end. With "Pages fill the window edge to edge" on, the page only fades. (The values are checked
  by the peek-backdrop scenario; this is the motion.)
- **#195:** in a Peek and a Little Window, click in the page, then Back, Forward, Refresh, the
  address and "Open in": each works on the first click. Capture and scroll: the page moves and
  the grey picture and the lens follow. With another app full screen, ⌥⌘N opens a Little
  Window over it, and doesn't when Settings ▸ Links ▸ "Open Little Window when I press ⌥⌘N in any app" is off.
- **#2128:** add Russian or Ukrainian under System Settings ▸ Keyboard ▸ Input Sources, switch to it in another app
  (TextEdit) and press ⌥⌘N there, several times, switching layouts in between: a Little Window opens every time, from
  the key that types N on the Latin layout. (`global-shortcut-any-layout` checks the key Cra registers on each layout;
  this is a real press from another app.)
- **#585:** signed in to Netflix (it plays in WebKit, docs/protected-media.md), play a film and choose
  View ▸ Picture in Picture: the film opens in the system's Picture in Picture window, and choosing it
  again puts it back. Switch tabs while it plays: it opens by itself, and comes home when you go back; press the
  window's ↖ instead and Cra switches to Netflix's tab, where the film plays on (the button is PIPAgent's, which a
  scenario can't press); ✕ pauses it without switching. Netflix's
  player makes its video with `disablePictureInPicture`; the `webkit-pip-opted-out` scenario covers such
  a video on a fixture, this checks the real player and its FairPlay video.
- **#357:** play an embedded YouTube video aloud on a blog (the player in an iframe), switch tabs:
  it goes into Picture in Picture. The `pip-opted-out-frame` scenario covers a player in another site's
  frame on a fixture, pip-leave-tab one in the page itself; this checks YouTube's real embed.
- **#357:** on crabrowser.app/folder with a 4-tab folder, Open All opens one tab and the toolbar's
  crossed-out windows button (or "Pop-ups Blocked" under the sidebar's address) shows; its menu
  opens the rest, and Always Allow Pop-ups from crabrowser.app lets the next Open All open all.
- **#202:** in a Peek, ⌘-click a `target=_blank` link: a background tab opens and the Peek
  stays. A plain click on it takes the Peek away and selects the new tab below the source tab.
- **#242:** Peek a link from a pinned tab, scroll the Peek, click a `target=_blank` link in it: the
  new tab shows with no Peek and the pinned row keeps the peeked page's favicon. Click the pinned
  row: the same Peek is back at the same scroll, the page behind faded, and clicks in it work.
  With the Peek shown, click another tab's row: that tab opens (the Peek waits); a click on the
  faded page beside the card closes it. (Which Peek shows when is the peek-per-tab scenario;
  this is the look, the scroll and the real clicks.)
- **PR #222:** with a Peek open, the browser window keeps its full shadow and coloured traffic
  lights, also after a click in the Peek, as in Arc. A drag from every edge and corner resizes the
  window with the Peek open and the card follows; a click on the background 4 pt or more inside
  the window closes it.
- **#186:** send a link from a full-screen app. The Little Window opens centred on that Space
  with no switch to the desktop, and a video in it can still go full screen.
- **#354:** on two displays, with another app full screen on the primary one and Cra on the
  other: a link that opens a tab, a ⌘-click that opens one behind, a tab whose page has to load,
  a Peek and DevTools all leave the primary display on its full-screen Space.
- **#774:** the same two displays: a click on a link that downloads (with and without Ask Where to
  Save), a page's file picker and an alert leave the primary display on its full-screen Space,
  and only Cra's download flight shows, no arrow of Chromium's.
- **#231:** with Keep Cra in the menu bar on, the C shows in the menu bar in light and dark.
  ⌘Q takes the windows and the Dock icon away, and focus goes to the app behind. A full-screen
  window leaves its Space first. ⌥⌘N from another app opens a Little Window at once, with the
  Dock icon. Closing it takes the icon away again. New Window in the item's menu brings the
  windows back, and Quit Cra there quits.
- **#1399, the Dock tile after Cra quits:** with Midnight picked (Settings ▸ Icon), ⌘Q: Cra's tile in the Dock keeps
  Midnight, with its white border, and is never an empty black tile; so too right after the next launch. With Mono on
  Auto picked, ⌘Q: the tile keeps Mono (on sand in Light, on midnight in Dark, also after switching the appearance
  while Cra is quit), not Segments; check on macOS 14 or 15 too. The Dock's plug-in host can't be reached by a scenario.
- **#319:** with a custom app icon and Keep Cra in the menu bar on, ⌘Q, then New Window from the
  item's menu: ⌘-Tab and the Dock show the custom icon, not Segments
  (app-icon-dock-return.scenario only sees that Cra set it again). Then download a file: during
  and after the download, ⌘-Tab and the Dock still show the custom icon, with Chromium's progress
  badge on it while it runs (app-icon-download.scenario reads what Cra draws, not what the Dock shows).
- **#298:** in a tab on a DRM service (it opens in WebKit, docs/protected-media.md), Option-click a
  link: it opens as a split pane beside the page, as it does in any other tab (that scenario's
  posted click never reaches a WebKit page behind other windows).
- **Fandango at Home** (docs/protected-media.md; a mixed site whose player is a frame, which
  widevine-in-a-frame.scenario and protected-video-prompt.scenario show on fixtures, not the site):
  signed in to athome.fandango.com in Chromium, play a film you own. The toast offers Safari's
  engine with Once and Always. Once: the play page opens in WebKit signed in and the film plays,
  with no reloading. Back on the film's details page the tab is Chromium's again.
- **Protected videos on YouTube** (docs/protected-media.md; it takes an account that owns a
  film, which protected-video-prompt.scenario's fixture can't stand in for): signed in to YouTube
  in Chromium, open a bought film. The toast offers Safari's engine with Once and Always. Once: the
  page opens in WebKit signed in with only `youtube.com`'s cookies copied (cra.log: "copies N cookies
  of youtube.com"; Google's stay in Chromium), the film goes on from where it was, and its quality menu offers
  more than 480p. An ordinary video opened in that tab is Chromium's again, extensions and all.
  The Chromium session is still signed in afterwards.
- **Widevine that fails** (docs/protected-media.md; it takes an account, which widevine-fails.scenario's Clear Key
  fixture can't stand in for): signed in in Chromium to a DRM service that isn't listed (Viaplay, Zattoo or RTL+),
  play a film. Within seconds the tab opens again in WebKit, signed in (cra.log: "Widevine failed on <site>: moves the
  site to Safari's engine", then "copies N cookies"), "<site> plays with Safari's engine" hangs under the compass in
  the address field and folds into it, and the film plays.
  The Site Control Center's switch off takes it back to Chromium, and playing there again leaves it there. Shaka
  Player's Widevine demo (shaka-player-demo.appspot.com), which plays in Chromium, doesn't move.
- **#172:** with a space on its own profile, a Little Window from that space and a Peek from its
  tab see that profile's cookies. The chip names the profile; switching it reloads the page in
  the other profile.
- **#329:** a Little Window's strip is a gradient, deep blue-grey at the left to purple-grey at the
  right, in every space (compare Arc 1.172.1 beside it). Its traffic lights are red, yellow and green while it is the
  window in use and grey behind another, with glyphs under the pointer (Apple's apps, not Arc's grey
  discs: #1321). The address pill is a lighter wash over the strip, also under the pointer.
- **#330:** the address pill reads the host only (no port, path or query). An http page shows an
  orange open padlock on a pale orange tile where the magnifier is; an https page and a blank one
  show the magnifier, and so does a window still waiting for its first response.
- **#206:** a video's PiP and Meet's PiP stay on top over a full-screen app, and clicking or
  dragging them doesn't bring Cra forward.
- **#198:** in a Meet call with automatic picture-in-picture on, leaving the tab opens Meet's
  PiP and coming back closes it. The tab shows the recording dot and doesn't sleep.
- **#1054:** in a real Meet call with automatic picture-in-picture off, switch to another tab: the
  sidebar player shows the call's card (the tab's icon, a microphone and a camera). Its microphone
  mutes Meet and shows `mic.slash`; Meet's own mute button changes the card too; its camera turns
  Meet's camera off (`video.slash.fill`). Leaving the call removes the card.
- **#2586:** in a real Meet call, share the entire screen with its sound (macOS 14.2 or later): macOS asks
  once to let Cra record this Mac's audio. After Allow the others hear what the Mac plays, you still hear the
  call, and the microphone keeps working. (CraCore checks the text macOS needs to ask; the answer is a person's.)
- **#134:** with another app in front, the PiP edges show resize cursors, and a click on play
  doesn't move the window.
- **#516:** on a trackpad, swipe the PiP with two fingers hard into each edge of the screen, into
  the menu bar and into the Dock, and keep pushing before you lift. The window stops with the hidden
  pointer still on it, then flies into a corner on the lift, and the pointer shows again there.
  The CraCore test covers where it stops; only real fingers show that the lift still reaches it.
- **#534:** on a trackpad, pinch the PiP open and closed, with Cra in front and with another app in
  front: it follows the fingers smoothly in the video's shape, stops where an edge drag does at its
  smallest and at the screen's edges, a window in a corner grows out of it, and a two-finger swipe
  still throws it. Next to Arc's, check where it grows from. **#573:** rest two fingers on the
  trackpad first, then pinch: it resizes as well, with Cra in front and with another app in
  front, and `pip: pinched` shows in cra.log. The overlay harness and the scenario hand AppKit the
  events in an order a trackpad can send (scroll and magnify that may begin, the pinch, the
  scroll's cancel at the lift) and the magnify through the app's event monitor; synthetic gestures
  posted through the window server didn't reach a background app at all, so only real fingers show
  that a trackpad's do.
- **#246:** a YouTube video's PiP shows no Chrome strip (site icon, host, dark top band) at any
  point, also in the first seconds; with the pointer away it is the bare video. On hover: Back to
  Tab on the left (with its words from 400 pt wide), the host centred and whole, Close on the
  right, one even dim layer.
- **#460:** a YouTube PiP opened from the player's button and by leaving the tab: hover it, click
  it, press keys while it is in front, swipe it, switch apps and Spaces. Only Arc's controls ever
  show, never Chrome's (Back to Tab, ±10 s, progress bar, captions) under them. If they do, cra.log
  has a "pip: Chromium's window got event type N, dropped" or "became key" line saying how.
- **#262:** hover a YouTube PiP after a drag on its edges, a resize, a trip to another app's
  full-screen Space and back, and a click on Cra's window: only Cra's controls show (no grey ±10,
  no second ✕, no scrubber). Play/pause alone in a window under 280 pt wide, with the ±15 pair
  and a bigger play/pause from 280 pt; `cra.log` has no "Chromium's window became key".
- **#178:** in a split, the focused pane's ring shows (also over docked DevTools), and so does
  the card shadow.
- **#90:** Capture on a second display and behind other windows isn't blank. It goes to the
  clipboard with the "Screenshot Copied to Clipboard" toast, and Save offers Downloads.
  Full-page capture shows "Capture in Progress" first. Share keeps the control center open. On
  an https page with a certificate error the lock reads "Not Secure" and opens the certificate
  sheet.
- **crash-certificate-sheet-unreadable:** on an https site whose chain has an Ed25519 or ML-DSA certificate (macOS's
  sheet can't list those), the Site Control Center offers no lock button and Cra keeps running; on an ordinary
  https site the lock still opens the sheet. `scripts/test-certificate-window.sh` drives Apple's sheet itself; only a
  real site shows the wiring, since a test copy can't load a page with an untrusted test chain.
- **#723:** open the Site Control Center in dark and in light appearance. Its arrow has the panel's
  colour, with no seam where they meet, and the popover's rounded corners show no square fill behind them.

### Extensions and developer mode

- **#2499:** with Dashlane installed and the Mac busy (a large build running), quit and reopen Cra, then click
  Dashlane's icon: its popup shows in about a second. `ps -Ao pri,command | grep -- --extension-process` shows its
  processes near 47, not 4.
- **#203:** import a store extension from Arc, open a page, then reload the extension in
  `chrome://extensions`: it stays on and shows as from the Web Store. "Add to Chrome" puts
  nothing in `~/Downloads` and shows no save panel.
- **#43:** Load unpacked in `chrome://extensions`. The extension shows in the open Extensions
  popover within about 1 s, and so does an on/off switch.
- **#41:** on a test copy, `Extensions.triggerAction` on a turned-off extension answers "No
  enabled extension…" instead of crashing.
- **#8:** a Bitwarden popup opens in under 0.5 s and hangs from the button's right edge. A
  dragged popup reopens at the same offset after the window moves.
- With Cra in native full screen and Bitwarden locked, open its separate vault-unlock window:
  it appears over Cra on the same macOS Space, accepts the password and closes normally without
  switching to a desktop. Compare with Arc; also check windowed Cra and a second display.
- **#38:** in full screen, SwitchyOmega's Options doesn't slide the Space away, and a second
  click selects the open options tab.
- **#42:** clicking the URL in the developer bar edits it in place with the whole URL selected
  (Return loads, Esc cancels). A long press on the Extensions button doesn't close and reopen
  the popover.
- **#9:** for a pinned extension, Monochrome, Symbol, Choose Image… and Original Icon each work
  and survive a restart.
- **#89, #1733:** in developer mode the ⌄ chevron lists Reload ⌘R, Refresh (Ignore Cache) ⇧⌘R, Clear
  Cookies and Refresh (Arc's rows), then View Source ⌥⌘U and Developer Tools ⌥⌘I. Tab row
  context menus show their shortcuts.
  A right-click or ⌃-click on the toolbar's ↻ shows the same menu, outside developer mode too
  (#517); a plain click still reloads. In a split, a right-click on the other pane's ↻ focuses that
  pane and Clear Cookies and Refresh reloads that pane, not the one that had the focus.
- **#265:** signed in to a paid Claude plan, Claude in Chrome's toolbar button opens its panel
  and Claude works in it: no "Claude isn't available on this page" and no "Can't reach Claude
  in Chrome". The scenario covers what the extension checks, but only an account gets past
  claude.ai's sign-in.
- **PR #996:** with Claude's panel open on one tab, switch to another tab: the panel goes, and
  comes back as it was when the first tab returns. A second tab opens its own panel. MetaMask's
  panel stays on every tab. extension-side-panel-tab-switch covers this with a stand-in
  extension; only the real one shows what Claude in Chrome sets up.
- **#2350:** in a foreground window, open an extension side panel whose page calls `textarea.focus()`
  on load using its keyboard shortcut: the caret blinks inside the field (`document.hasFocus()` is
  true), typing lands in it without clicking, pressing the shortcut again closes the panel, and
  focus returns to the web page. `extension-side-panel-focus` pins responder handoff and typing in
  the background copy, where `NSApp.isActive` is false and `document.hasFocus()` stays false.

### Profiles, privacy, media and the engine

- **#1793, the first release on Chrome's entitlements** (no hardened-runtime exception on the app, JIT on the Renderer
  and GPU helpers only, library validation off on the plain helper only; `scripts/check-hardened-runtime.sh` stops a
  signed build that claims more; on a Developer ID debug build a page's JavaScript ran, WebGL 2 drew and Google's
  Widevine CDM 4.10.3112.0, put where the component updater leaves it, made MediaKeys in the plain helper).
  On the notarized release app: a Touch ID passkey sign-in (webauthn.io), camera and microphone on a video call
  (meet.google.com, granted in the site prompt and in System Settings), Shaka Player's Widevine demo playing in
  Chromium, an extension's popup and options page, a print preview, and `spctl -a -vv /Applications/Cra.app` saying
  "accepted, source=Notarized Developer ID". Then `codesign -d --entitlements - /Applications/Cra.app` lists no
  `com.apple.security.cs` key.

- **YouTube ads on Standard (X, 7 Dec 2026):** on a test profile with Settings ▸ Privacy on Standard (no Strict lists),
  signed out of YouTube, play a video, then click three suggested videos one after another: each starts at once with no
  ad, no spinner at 0:00 and no ad-blocker wall, and the Shorts feed shows no ad Short. Then on Strict the same. Pausing
  Ad Blocking for youtube.com in the site menu brings the ads back after a reload. `youtube-ads-standard` and
  `filter-node-text-trusted-types` pin the wiring; only real YouTube shows whether uBlock Origin's current rules still
  win. If next videos stall again, check that uBO's script ran: `ytcfg.data_.INNERTUBE_CONTEXT.client.userAgent` gains
  a "; channel" marker once a stall is detected, and YouTube's `if (window.ytcsi)…js_ld` script starts with uBO's code.
- **#2667:** signed in to YouTube on an account it checks for ad blockers (it picks them; most never see the check), a video
  plays on Standard and on Strict instead of "Ad blockers violate YouTube's Terms of Service".
  `ad-blocker-check-scriptlets` pins what uBlock Origin's rules do about it on a fixture.
- **#1595:** signed in to Google, open a site with "Sign in with Google" (FedCM, the box at the page's top right).
  "Continue as <name>" is blue with white text while Cra is in front, and turns grey only with another app in front.
  `host-paints-active` pins the hidden window painting as active; only Google's real IdP shows the brand colours.
- **#111:** reset Cra's camera access (`tccutil reset Camera <bundle id>`), open Meet, click "Use
  microphone and camera" and Allow. One Cra prompt shows, then macOS's own dialog, and nothing
  crashes.
- **#36:** on a new data folder, finish onboarding with an Arc import that brings extensions and
  passwords, so Cra relaunches. The quitting process leaves no crash report.
- **#5:** with Cra running, `ps -axo args | grep 'Cra Helper'`: the renderer, GPU, network,
  storage and audio helpers carry `--seatbelt-client`; only video capture runs without it.
- **#66:** signed in, a Disney+ title and a Prime Video title both play, in Safari's engine.
- **#705:** signed in to discord.com and web.whatsapp.com in sidebar tabs, close each with ⌘W, open it again
  (and once with ⇧⌘T): still signed in. Discord takes its token out of storage while it thinks DevTools are open,
  which Cra's sidebar makes it think, and puts it back as the tab closes (`site-saves-on-close` pins the mechanism).
- **#167:** on a Mac whose first language is Simplified Chinese, cra.log says `chromium locale:
  zh-CN` and chrome://version shows `--lang=zh-CN`.
- **#133:** pick Google in Settings ▸ Privacy ▸ Secure DNS. Without a relaunch, cra.log says
  `secure dns: secure via dns.google` and chrome://settings/security shows the same choice.
- **#190:** with Ask Where to Save Each File on, the save panel is a sheet on Cra's window, and
  Cancel cancels the download.
- **#574:** what a page shows over itself needs a real site or macOS's own prompts, so the
  scenarios (`page-dialogs`, `page-dialog-sign-in`, …) can't reach these: on meet.google.com,
  Present now shows macOS's own sharing picker (no Screen Recording prompt, #1194), and Cancel ends it; on webauthn.io, Register shows Chrome's passkey dialog over the page,
  then Touch ID; a site that asks for a client certificate shows the certificate picker over the page.
- **Web features without a scenario** (docs/web-features.md: macOS's own prompts or a real site; each
  line names its row in Tests/web-features.tsv):
  - **#1194:** on macOS 15 or later, with Cra not allowed in System Settings ▸ Privacy ▸ Screen Recording, Present
    now on meet.google.com (or a Slack huddle's share screen) shows macOS's own picker, not Chrome's dialog of
    thumbnails, and asks for no permission; the window or screen picked is shared, and Stop sharing ends it.
    (`page-share-screen-native-picker` shares through Chromium's fake picker: macOS's own needs a human.)
  - extension popup passkey (#1498): on the signed build, a password manager's popup (any that calls
    navigator.credentials.get from its popup) stays up behind macOS's passkey prompt after "Sign in with a passkey";
    if it closes, cra.log's "extension popup closed by focus:" or "closed by Chrome:" line says which window did it.
  - web feature: passkey with Touch ID. On webauthn.io, Register and then Authenticate each show the
    passkey sheet over the page and take Touch ID.
  - iCloud Keychain passkeys (web-browser.public-key-credential, Apple approved it 8 Dec 2026;
    scripts/check-entitlements.sh stops a release without it): on webauthn.io, Register offers to save the
    passkey in iCloud Keychain (macOS asks once to let Cra use passkeys from iCloud Keychain); it then shows in the
    Passwords app, Authenticate signs in with it, and a site where the Mac already has an iCloud passkey (saved
    from Safari) signs in with that one. Needs Touch ID and the user's iCloud account.
  - Passkey from an extension's popup: in a password manager extension whose popup offers "Sign in with a passkey"
    (any popup that calls navigator.credentials.get), the click shows macOS's passkey sheet on the popup, and the
    popup stays open behind it until the sheet is answered or cancelled, as in Arc. It closed with the sheet in
    0.1.69. Needs the signed build: the sheet comes only with the web-browser passkey entitlement.
  - In a Chromium tab, focus an empty HTTPS sign-in field marked `autocomplete="one-time-code"`.
    Click AutoFill in the toast, or choose Edit → AutoFill Verification Code. Check the site in the
    sheet, choose a suggestion from Messages if macOS offers one, then click Fill. Check the code
    reaches that field. Cancel leaves it empty. Repeat in a Little Window. The command bar and
    sidebar renames should show no code suggestions. Use a test account and keep codes out of recordings.
  - #188: the iCloud Passwords extension (Chrome Web Store) connects to the Passwords app: it asks for the
    6-digit code, then fills a saved password. Needs the user's iCloud account.
  - #1435: a click in a sign-in field that offers passkeys (`autocomplete="username webauthn"` with a conditional
    request, as GitHub's "Username or email address") shows Chrome's dark "Use Passkey from another device" entry
    under it, as Arc 1.176.1 with no extensions does (docs/arc-reverse-engineering.md). Cra keeps it; a password
    manager extension's own list may open beside it, as in Arc. Needs a real click: Chrome's autofill popup opens only
    for one.
  - web feature: client certificate. On a site that asks for one (badssl.com's client certificate
    page), the certificate picker shows over the page, and Cancel shows the site's error.
  - web feature: Bluetooth chooser. On a Web Bluetooth demo (googlechrome.github.io/samples/web-bluetooth),
    Scan asks macOS for Bluetooth the first time, then shows Chrome's chooser on Cra's window; Cancel
    tells the page no device was picked.
  - Keyboard lock: on a page that goes full screen and locks the keyboard (keyboard-lock.glitch.me, or Chrome
    Remote Desktop's full screen), a press of Esc stays with the page, and holding Esc for two seconds leaves full
    screen. (`page-fullscreen-keyboard-lock` presses it; a scenario can't hold a key.)
  - web feature: SaveFrame. Open a PDF (any link to one) and press the viewer's Save button: the file
    saves as a download (or into the save panel with Ask Where to Save Each File on) and shows in the bin.
  - Download a PDF and an image, open the downloads tray at the sidebar's bottom left and drag each row
    onto the tab list: the insertion line shows, and let go it opens as a tab there (the PDF in the PDF
    viewer), behind the page you're on, as in Arc. A .zip dragged the same way is refused. (`drop-file`
    drops them through `cra://debug`; a scenario can't drive a real drag.)
- **#272:** download a large file. The bin over the Library button keeps a ring that fills as it
  downloads; right-clicking its row in the tray and on Library ▸ Downloads offers Pause Download and
  Cancel Download, and a paused row reads "Paused". ⌘Q while it runs asks "Downloads in progress";
  Keep browsing keeps it going. Once it finishes, a check replaces the arrow, and its row's menu
  reads Open / Copy <kind>, Show in Finder, Hide from Cra and Move to Trash.
- **Screenshots in the downloads list:** on a Mac whose screenshots go to the Desktop (the default)
  and where Cra hasn't been allowed the Desktop yet: launching asks nothing. Open the Library once:
  macOS asks for Desktop access; allow it. Press ⇧⌘4 and take a screenshot: within a few seconds it is
  the newest row when you hover the Library button, with its picture, and drags onto a page's upload
  field. Unticking Screenshots in the Media button's "Show media" menu takes it out.
  (`downloads-tray-screenshots` covers a screenshot in ~/Pictures; macOS's question needs a person.)
- **PR #254:** with the release app as the default browser, open a page in Safari on an iPhone
  signed in to the same Apple Account and click the Handoff icon in the Dock. The page opens in
  Cra, in the space Air Traffic Control picks, and not in Safari.
- **#753, dialog corners on macOS 15:** on a Mac with macOS 15, press ⌘Q (with Ask before quitting on) and open
  New Profile. No white shows in the dialog's corners: the dark card rounds with the sheet. On macOS 26 they
  keep Arc's rounder corners. `DialogCornerTests` pins the radius; only macOS 15's own sheet shows the fit.
- **#745, Handoff to the iPhone:** with the release app in front on a web page, swipe up to the app
  switcher on an iPhone signed in to the same Apple Account. A Handoff suggestion at the bottom opens
  that page in the iPhone's default browser. Another tab's page replaces it; an incognito window or a
  chrome:// page offers none. `handoff-offers-page` pins what Cra offers; only a phone shows it arrives.
- **#261, #195:** with Stage Manager on, use Cra full screen with 20 or more visited tabs for ten
  minutes. No grey pane flashes and Stage Manager shows no window coming and going. After a
  minute pass, the GPU helper's footprint (`footprint -p <pid>`) still drops as the hidden tabs
  let go of their tiles (#195: 20 tabs, 386 → about 235 MB).
- **#2596, Mission Control with Stage Manager (macOS 27, and once with two displays):** Stage Manager on, another
  app's window in front and Cra's in the strip. Open Mission Control and pick Cra's window, ten times, and a Little
  Window the same way: it comes in front every time, not only Cra's name in the menu bar. `link-that-never-comes`
  pins the rule with Mission Control open; only a real pick shows macOS's own order. Then click Cra in the strip, ten
  times: it comes out once, and doesn't fly back in first. Else see "coming forward" in cra.log.
- **#2673, the shadow and the Dock (macOS 27.3 or later):** a Cra window with a see-through theme, minimized with ⌘M and
  brought back with a click in the Dock, five times. The shadow grows out of the Dock with the window and never stands
  there first, and nothing flickers a second later: the light line at the window's edge stays as bright as it was
  (`window-rim-macos27`). macOS 26 never showed it; `window-shadow-dock` pins the rest.
- **#308:** in full screen, drag the toolbar, the sidebar's top strip and the page's margin by
  hand. The window stays put. With the sidebar hidden, the pointer at the top of the screen
  reveals the title bar with the traffic lights in it. The `fullscreen-window-chrome` scenario
  checks the window's flags; only a hand drag shows that AppKit honours them.
- **Blocked requests:** with Block Ads & Trackers on, ziplyfiber.com, fidelity.com and
  allstate.com show their pages. They stayed white while a blocked request was cancelled instead of
  failed: Adobe Target hides the page until its request ends. (The scenario checks the failure and
  that the blocked host is never asked; this needs the real sites.)
- **Install count:** within an hour of the release going live, Phantom's "Cra installs" site
  (phantom.kildahl.dk) shows check-ins from the new version under Version, and from Intel too under
  Chip once Intel Macs have updated. None means released copies aren't checking in (docs/sharing.md,
  "Install count"); the `install-checkin` scenario only proves a test copy does.

- **#2071, an installed site's notifications:** on a signed release build, install a site that notifies (File ▸ Install
  Page as App… on app.fastmail.com, or Slack), open it from Applications ▸ Cra Apps and allow notifications in its
  window: macOS asks once whether the site's app (under its own name and icon, not Cra's) may send notifications. Allow
  it, then get a notification from the site, with the app open and quit: Notification Center shows the site's icon and
  name, as Chrome's and Safari's web apps do, and clicking it opens the site. A site allowed before the update gets
  Chrome's prompt to turn its notifications on in macOS when its window comes forward. The `web-app-notification-icon`
  scenario checks that Chrome hands the notification to the site's launcher; only a real Mac shows the banner.
- **#2334, installed sites' apps on their own:** on a release build with a site installed as an app (Fastmail), open it,
  then quit Cra with ⌘Q and once more with the Dock icon's Quit: the app's window stays and keeps working, Cra's icon
  leaves the Dock and its browser windows go (⌘Q asks "Quit Cra?" first, as ever). Close the app's window: Cra is no
  longer running (Activity Monitor). With
  Cra quit, open the app from Applications ▸ Cra Apps: only the app's icon shows in the Dock, never Cra's (not even for
  a moment), and opening Cra from Applications brings its icon and windows back. Log out with the app open: Cra and the
  app both quit, no question in the way. The `web-app-outlives-quit` and `web-app-launch-no-dock-icon` scenarios start
  Cra as a launcher would and quit it from its menu; only a real Mac shows the Dock and LaunchServices' launch.

### Notify Me

- **Max ▸ Notify Me (Cra's own):** on a release build with Apple Intelligence on, watch a real page (a product page, a
  status page) for a sentence, and press Check Now in Settings ▸ Max ▸ Watched Pages once the page says it. The macOS notification shows as a banner with the page's name and the page's own line (or the amounts compared), with Cra behind another
  app, and clicking it brings Cra forward and shows the page (the tab already open, else a new one in the watch's profile).
  The `page-watch` scenario checks the unread dot and what was delivered with a fake model; it can't see a banner or a click.
- **First watch:** the first Notify Me made on a Mac that never answered asks for permission to send notifications, once;
  allowing it posts banners, and refusing (or System Settings ▸ Notifications turning Cra off) leaves the popover and
  Settings saying matches show in Cra only, while the dot and the toast still work. A test copy never shows the prompt.
- **Signed-in page:** a page behind a real sign-in (a site you are signed in to in that space's profile) is read as you, and a
  watch on it records a failed check, not a changed page, after you sign out of the site (it redirects to its sign-in page).
- **A shop's stated price:** watch a real product page whose source has a schema.org offer for "the price drops below" an
  amount above its price: the notification comes at once and reads "Price: <amount> <currency>". The harness checks the
  lines and `PageWatchStructuredTests` the reading; only a real shop shows what its markup really holds.
- **A shop's discount:** watch a real product page on sale (amazon.de shows the discount as a badge, "-40 %") for "the
  discount is more than" an amount under its badge: the notification comes at once and reads the badge as the page writes
  it. `PageWatchConditionTests` and the harness check the comparison and --real the model's reading on amazon.de's lines
  of 5 Dec 2026; only a real shop shows how it writes a discount today.
- **A watch that keeps failing:** sign out of a watched site and press Check Now six times in Settings ▸ Max ▸ Watched Pages
  (or wait out the backoff): one banner says the page asks to sign in, clicking it opens the page, and the row says the same.
- **Real model:** a real page judged by the real model: a price drop, a restock or "registration opens" sentence matches its
  change, and a page that only changed a date or a rotating teaser does not (scripts/test-page-watch.sh --real measures
  recorded diffs; this is a real page).

### Sync

- **PR #289:** with a signed build on two Macs and Sync with iCloud on, a tab opened on one Mac
  shows on the other within about a minute, and back, five times in a row. Settings ▸ General
  shows "Synced" on both and never asks which sidebar to keep after the first answer. Needs
  real iCloud: the harness only stands in for a file that is still downloading.
- **PR #289:** the same with a folder in Dropbox, OneDrive or a similar service instead of iCloud.
- **#2166:** with a signed build on two Macs and Settings ▸ Sync ▸ Sync through CloudKit on, a tab archived on one Mac
  is in Library ▸ Archive on the other within a round or two; restoring it there takes it out of the first Mac's Archive
  and puts it back in both sidebars. A Mac on the Documents container (CloudKit off) and the iPhone don't change. Needs
  real CloudKit: the harness (`theArchiveReachesTheOtherMacThroughCloudKit`) only stands in for the zone.
- **#1368:** with the signed release installed over one that showed a "Cra" folder in iCloud Drive, and Sync with iCloud
  on: Finder's iCloud Drive no longer lists "Cra" (after Cra has launched once), System Settings ▸ Apple Account ▸
  iCloud ▸ Manage lists Cra, and a tab opened on this Mac still shows on a Mac running the previous release and in the
  iPhone's Spaces from your Mac. Needs real iCloud and the Developer ID profile.
- **#2814:** on a TestFlight build, with a Mac on the same Apple ID that has iCloud Drive off and Sync through CloudKit
  on: the iPhone's Spaces show that Mac's within a few seconds of opening them, and a page pinned to a Space on the phone
  shows on the Mac within a minute. Needs real CloudKit: the tests stand in for the zone.
- **Easels in sync:** with a signed build on two Macs and Sync with iCloud on, an easel with a
  few pictures and captures made on one Mac opens on the other with every picture, within about
  a minute; a title changed on each Mac shows on both; deleting it in Library ▸ Easels removes it
  on the other Mac and closes its tab there. Needs real iCloud: the harness doesn't download
  pictures in a subfolder file by file.

### iPhone

- **#1324, the page menu through a Duo fold:** with a page open on an iPhone Duo, open the page menu,
  fold and unfold: no bar + covers the menu, and the + returns when the menu closes. XCUIDevice can't
  change the Duo's posture, so this check stays here.
- **#866, the open iPhone Duo:** on a TestFlight build on an iPhone Duo (or the Duo simulator, which needs Xcode 27),
  unfolded: App Settings from the tab switcher's gear opens at full height; the bottom bar's tab and menu buttons sit
  within 540 pt in the middle; the onboarding Next button and the Spaces sync intro's buttons are no wider than 540 pt;
  the tab switcher shows a phone-sized card in the middle with its neighbours. Folded, everything is as on an iPhone.
- **#1230 #1231 #1232, the closed iPhone Duo:** on a TestFlight build on a real iPhone Duo, closed: turned clockwise
  and back the other way, the bar's ⌃ and tab buttons stand clear of the camera; on a dark page that declares white
  (`<meta name=theme-color content=white>` over a dark body) the bar is dark and the time white, upright and on its side;
  held upright, a swipe up and a little to the side scrolls a Wikipedia page without sliding it sideways, and the
  scroll indicator runs down the screen's edge. XCUIDevice can't turn the closed Duo's simulator, and the Duo layout
  readout `DuoLayoutTests` needs isn't on main (Discussion #1233).
- **#1734, the open iPhone Duo's pages stay put:** on a TestFlight build on a real iPhone Duo, opened and held with its
  status column standing down the side, open apple.com and swipe lightly to the left: the page doesn't slide over by the
  column's width. The decision is locked by `MobilePageSideScrollTests` (a page beside the rail has no side scroll room,
  #1682); in the Duo simulator an XCUITest drag left the page in place even with that room given back, so no UI test
  can tell the two apart.
- **#1242, the widget's mic button:** on a TestFlight build on a real iPhone with Cra's small and medium widgets on the
  home screen, tap the mic, with Cra running in the background and again after quitting it: Cra opens listening. The
  mic runs the app's Voice Search intent (`openAppWhenRun`, performed in the app), not a `cra://voice` link, which iOS
  hands over with no source app; `scripts/lint.py` (`widget-voice-intent`) keeps it so. Widget buttons do nothing in
  the iOS 26 simulator. Then open `cra://voice` from a note or Safari: Cra opens on the search sheet, not listening.
- **#1294, Summarize after a refusal:** on a TestFlight build on a real iPhone with iOS 26 and Apple Intelligence on,
  open a long politics story (https://lite.cnn.com/2026/12/06/politics/chuck-schumer-retires-senator was the report's)
  and Summarize: a summary shows, with the sparkle on its sections when it came from the plain text retry, not "too
  little text". macOS 26.7's model refuses that story's typed summary ("May contain sensitive content") and writes the
  plain one; the iOS 27.2 simulator's model wrote the typed one, so `testARefusedSummaryIsWrittenAsPlainTextAndADeclinedOneSaysSo`
  checks the retry with the fake model's refusal.
- **#1241, a page's location:** on a TestFlight build on a real iPhone, open a store finder or weather site that asks
  for the location: iOS asks for Cra, then the page gets the position. `LocationTests` checks it on the simulator's
  simulated location.
- **#2245, a Wallet pass from a page:** on a TestFlight build on a real iPhone, tap an airline's or a ticket site's
  "Add to Apple Wallet": the Add Pass sheet comes up on its own, as in Safari, and Add puts the pass in Wallet. The same
  link in a tab in the background, or finishing while Cra is in the background, only announces it; a tap on that toast
  brings up the sheet. Only Apple's certificate
  chain signs a pass Wallet takes, so the UI test's pass (`testAWalletPassIsKnownByItsTypeAndAnUnsignedOneIsStillKept`)
  is unsigned and only checks the naming and the toast; `MobileDownloads.arrival` holds the decision.
- **#2282, a bundle of Wallet passes from a page:** on a TestFlight build on a real iPhone, check in for a booking with
  two passengers or two legs and tap "Add all to Apple Wallet" (a `.pkpasses` bundle): one Add Passes sheet comes up
  with every pass, as in Safari, and Add puts them all in Wallet. A tap on the bundle in Settings ▸ Downloads brings up
  the same sheet. The UI test's passes (`testABundleOfWalletPassesFromThePageGoesToOneAddPassesSheet`) are unsigned,
  so `-CraFakeWallet` stands an alert in for Wallet's sheet there; `WalletPassBundle` and `MobileDownloads.arrival` hold the decision.
- **#939, pinch on a page that forbids zooming:** on a TestFlight build on an iPhone with iOS 17 or 18, open a page
  whose viewport says `maximum-scale=1, user-scalable=no` (ads.vk.com was the report's) and pinch out, then turn to
  landscape and pinch in: the page zooms both ways, as in Safari. iOS 27's WebKit zooms such pages anyway, so
  `testAPinchZoomsAPageThatForbidsZooming` passes there with or without `ignoresViewportScaleLimits`, and Xcode 27.2
  offers no iOS 18 simulator to see it fail.
- **#1002, Page Zoom fills the screen:** on a TestFlight build on a real iPhone (an open iPhone Duo in landscape if
  one is at hand), open apple.com, ⋯ › Display Options › Page Zoom − to 50 %: the page is laid out again wider and
  fills the screen, as in Safari, not shrunk into part of it with white beside it. The simulators never showed the
  shrink (WebKit zoomed the page back in there, so the stepper seemed to do nothing); `PageZoomTests` measures the
  layout width instead.
- **#1071, x.com stays in Cra:** on a TestFlight build on a real iPhone with the X app removed, Open App Links in...
  set to Cra, type x.com in the bar: X's own page loads in the tab, with no "Open this page in another app?" and no
  Safari. Before, x.com took the app's bare WebKit user agent for an in-app web view and redirected it to
  `x-safari-https://redirect.x.com`. `testAPageThatSendsInAppWebViewsToSafariStaysInCra` checks a page that does the same
  check; only the real x.com shows X still uses that check.
- **#504:** on a TestFlight build with the default-browser entitlement, Settings ▸ Set Cra as
  Default Browser opens Cra's page in iOS Settings with a "Default Browser App" row; picking Cra
  there makes a link tapped in Messages open in Cra. Settings ▸ Apps ▸ Default Apps ▸ Browser App
  lists Cra too. Needs a real iPhone and Apple's signing: the policy test only sees the file.

- **Opening the search sheet (`MobileSearchMotion`):** on a real iPhone in dark mode beside Arc Search, over a
  page: tap the pill. The sheet moves on the frame after the finger lifts, solid from the start, the plus at the
  field's left with "Search..." to its right, and the mic and eyes fade in with the field as it opens (the new tab drawer's `drawerAccessorySpan`; the page menu's address editor keeps Arc Search's second half). Needs a human eye:
  the simulator's frame timing is not the phone's.

- **The new tab drawer's field growing out of the pill:** on a real iPhone over a light page and a dark
  one, tap the pill, and pull it up and let go. The field's white lift grows with the field, its ends
  rounded all the way: no square corners inside the rounded edge. The lift was a bare layer on Core
  Animation's own timing and lagged behind the field; a UI test cannot catch a frame mid-move. After a search, open it
  again: the mic and the mask only fade in with the field, without springing up from small, which
  they did when the sheet still remembered the clear button.

- **#675:** on a TestFlight build on a real iPhone with System Haptics on, press the New Tab pill, the
  tab stack and the up arrow: one very subtle tick as the finger comes down and nothing as it lets go. In
  the page menu, tapping the address gives the same subtle tick; the tiles and rows a light one, Pin and
  Summarize also on release, and the capsule only on release. Nothing with System Haptics off. The
  simulator plays no haptics; `BarHapticsTests` and `MenuHapticsTests` only count them.

- **The pill's press:** on a real iPhone beside Arc Search, tap the New Tab pill quickly, then press and
  hold it: it presses in under the finger (94 %, Arc Search's about 94.5 %) and comes back out without
  growing past its size (it puffed up to 106 %). `PillPressTests` covers a held press; a quick tap's way
  back needs an eye.

- **The swipe across the page (`MobilePageSwipe`):** on a TestFlight build on a real iPhone with System
  Haptics on, beside Arc Search. Tap a link, then drag the page right slowly: it holds back, a quarter of the
  finger's way, then lets go with one tick about 75 pt in and catches up; the page it goes back to is under it,
  a third of the way along, with a soft shadow on the page's edge, and nothing jumps when its picture gives way
  to the live page. On a tab's first page the hold is harder: still for the first 16 pt, an eighth of the
  finger's way after, the tick about 185 pt in, and from it the page shrinks into a card while the tab before
  it lifts off the tab button's front card and flies in beside it. Let go before the tick, both go back; after
  it, the tab closes and the next page shows without a black frame. Everything moves at 120 Hz, the cards'
  flight included, and the release never stutters. `PageGestureTests` pins the geometry, the hold and where it
  lets go; the tick, the frame rate and the feel need a phone.

- **The bar's settle:** on a TestFlight build on a real iPhone, flick the page up and down quickly,
  each flick landing while the bar is still moving, and flick from near the bottom where the
  home-indicator swipe can take the touch: the bar always comes to rest fully open or closed, never
  between them. The simulator cannot stage a system gesture taking the page's pan;
  `testFlicksLandingOnASettleLeaveTheBarAtAnEnd` covers the flicks themselves.

- **The tab row's settle (PR #882):** on a real iPhone with five or more tabs, flick the tab row and
  take a card up before the row lands: the row holds still under the held
  card, then settles on the card it was heading to once the card is let go or thrown away, also when
  a card thrown just before lands meanwhile (`aHeldRowResumesOnItsCardAfterAnEarlierThrowLands`). Catch the
  row with a finger while it springs back from past either end: it stays under the finger. Throw a card
  up and flick the row before it has flown off: the row lands on the card the flick was heading for
  (`aFlickStillLandsOnItsCardWhenAnEarlierThrowLeaves`). XCUITest
  waits for the row to rest before its next gesture, so it can't stage any of these;
  `catchingTheRowPastAnEndHoldsItWhereItIs` covers the catch's arithmetic.

- **The page under the bar (iOS 26):** on a TestFlight build on a real iPhone, open a long page with
  a sticky or fixed `bottom: 0` element and drag the bar slowly both ways, then let it settle: the
  element rides on the bar's top every frame, never under it and never apart from it, the page's
  scroll stays even under the finger the whole way, the page's content shows through the bar's
  frosted material, and the last line scrolls clear of the bar.
  `PageUnderBarTests` pins the geometry in the simulator; the blur and the frame rate are a phone's
  to judge. Then open a workbook in Excel for the web, signed in, on an iPhone and an iPad: the
  sheet tabs and the status bar under them sit on the bar's top, all tappable; the simulator has no
  signed-in Office account, so `testAScreenSizedAppKeepsItsBottomStripAboveTheBar` stands in with a
  `100vh` page.

- **Pull to refresh:** on a TestFlight build on a real iPhone with System Haptics on, pull a page down
  from its top: the page's whole view comes down with the pull (its content stays at the top inside it, so
  the page does not scroll) and the coloured band behind the status bar grows edge to edge to meet it, its
  bottom staying on the page's visible top; letting go springs the page back. The reload ring sits in the
  band, filling clockwise from the top in the status bar's ink (white or dark grey), clear at its tail with
  the end ink fading in to 90 % opaque, and only the tip rounded; at the 128 pt line a solid second lap
  springs out over its seam, further and bouncier the faster the pull (a slow pull barely nudges it).
  Ticks start at 24 pt, one every 2 pt, faint and strengthening, and the strongest lands on that line as
  a heavier tick; pushing the pull back up ticks down through them again, and past the line the pull can
  go further in silence. Pushing it back past the top hands the drag to the page's scrolling, so it
  continues without lifting. Letting go plays one medium impact as the page reloads; on a full pull the
  solid second lap turns 108° in 0.3 s as it fades, and short of the line it unwinds back to the top. A
  short pull and one dragged back up before letting go are silent. Nothing with System Haptics off.
  `MobilePullHapticsTests` pins the sequence; `PullHapticsTests` counts the ticks and checks the band
  meets the page.

- **#536:** on a TestFlight build, sign in to a site with a passkey saved in iCloud Keychain and
  one saved in 1Password (webauthn.io works for both): iOS's passkey sheet comes up and the sign-in
  completes. The simulator only reaches the sheet (it has no Face ID enrolled or passkeys saved).

- **#570:** with the default settings, open `https://ww7.readopm.com/read-manga/` and
  `https://ww13.readonepiece.com/` and wait half a minute on each: no "Anna has sent (7) photos",
  "The file is ready to download" or "Something Amazing Awaits!" overlay, tapping the page opens no
  ad tab, and the page menu counts what was scrubbed. "Reload without ad blockers" brings the ads
  back. Needs the real sites (their ad hosts change every few days) and a network that doesn't
  filter them: the Mac this was built on resolves both to a DNS sinkhole. CraCore's FilterListTests
  and the UI test `testAnAdLoaderFromAnUnlistedDomainIsStoppedByItsPath` pin the rules themselves.

- **#570, added lists:** on a real iPhone, add `https://easylist.to/easylist/easylist.txt` under
  Default Site Settings ▸ Block Lists. Its row says "N rules · M rules Cra can’t use" within a few
  seconds of the fetch, the next page load has its rules (a news site loses its ad slots), and a
  relaunch opens the first page without a wait (the compiled lists are looked up, not compiled
  again). Needs a phone for WebKit's compile time and the real list: CraCore's
  `AddedListRulesTests` compile a list of EasyList's shape on the Mac, and
  `testAnAddedListsPathRuleStopsAScriptFromAnUnlistedDomain` pins a served list in the simulator.

- **#2641, a paywall list:** on a real iPhone, add the Bypass Paywalls Clean filter under Default Site
  Settings ▸ Block Lists. Its row counts most of its rules as rules in use, and a site it names shows the
  article after a reload. Needs the real list and sites: `ListPageRulesTests` and the UI test
  `testAnAddedListsScriptletsAndTextRulesRunOnThePage` pin the rules on made-up ones.

- **PR #827, the filter helper's new permissions on an existing profile:** update a Mac from the previous
  release, with EasyList (or any list with network rules) on in Settings ▸ Privacy ▸ Block lists. After
  the update, chrome://extensions in that profile shows no disabled helper and no permission prompt,
  and a page from a blocked ad host still fails to load. The helper (1.2) asks for scripting and site
  access; Chrome grants an unpacked extension's new permissions as it loads, but only an update from
  a real older profile shows that. The scenarios start from a fresh profile.

- **#623, the pull-up's motion:** on a real iPhone at 60 fps, record a drag up from the + pill let go
  halfway and compare it frame by frame with the reporter's Arc Search recording
  (streamable.com/vbu4dx): let go, the sheet stays put until the keyboard comes, then rises with it
  and rests about 0.28 s after letting go, with no sink towards the bar and no overshoot. The
  simulator records at a variable rate, so only a phone settles the timing; CraCore's
  `aLetGoSheetWaitsForTheKeyboardWhereItWasLeft` pins the hold.

- **Closing the search sheet:** on a real iPhone beside Arc Search, open the sheet over a page and tap
  above it: the field rides down on the keyboard into the + pill, and the bar's buttons come back as it
  lands (`MobileSearchSheet.Settling`; the sheet vanished on the close's first frame).

- **#572, the address turning editable:** on a real iPhone, tap the address in the page menu: the
  menu does not visibly close first. The editable field takes the capsule's place in the same
  panel and the keyboard lifts it from there, and the page behind does not zoom out or move: only
  the + button's search pushes it back, and dragging this panel down leaves the page still. The
  simulator records animations at a variable rate, so
  only a phone settles the handoff; `testTheMenusAddressIsEditedInThisTab` pins the end state.

- **Escape closes the search sheet:** on a real iPad with a hardware keyboard, press ⌘T over a page,
  then Escape: the sheet closes and the page stays as it was; Escape on a page with the sheet down
  still reaches the page (a site's own dialog closes). XCTest never delivers Escape to the app in the
  simulator; `MobileKeyCommandsTests.escapeIsThePagesUnlessTheSheetIsUp` pins when it is claimed, and
  `KeyCommandTests` pins ⌘T and ⌘L. On an iPad on iPadOS 26, ⌘T and ⌘L open the search too, also with
  nothing in focus (no tap on the page since it loaded) and on the empty home, and neither opens anything
  under a summary: XCTest on iOS 26 drops ⌘ more often than not, so `KeyCommandTests` runs from iOS 27.

- **A choice in the search sheet (`MobileSheetLeave`):** on a real iPhone in dark mode beside Arc Search, with
  google.com's dark theme on, search for google.com from a page and from the empty home screen. The sheet rises and
  fades, the screen goes black without lightening on the way (the band under the Dynamic Island included), and the
  page appears without a white frame. `testAPageOpenedFromTheSheetIsCoveredUntilItHasDrawn` checks the page and the
  band are out of sight under the cover; the timing needs a human eye.

- **#2064, Browse for Me follow-up context:** on a real iPhone with Apple Intelligence enabled, Browse for Me
  "when is thanksgiving" and tap an elliptical follow-up chip (such as "what about Canada"). The on-device rewrite
  and answer should cover Canadian Thanksgiving rather than generic results for the bare follow-up. Simulator runs
  use `-CraFakeModel YES`, so the real `LanguageModelSession` rewrite and synthesis need a physical device.

## Not pinned yet

Each of these needs a change to production code before a test can pin it: a move into
CraCore (rule 1 in CLAUDE.md), or a `cra://debug` hook a scenario can read. Do the one for an
issue when a change touches that code anyway.

| Issue | What would let a test pin it |
|---|---|
| #202 | Move where a link's tab lands (`BrowserManager.openLinkTab`) into CraCore, e.g. a `LinkTabPlacement` value |
| #172 | Move the Little Window's profile order (opener's page, Peek's tab, target space) out of `LittleWindowController.init`; or a `littleProfile` hook logging its profile folder |
| #186 | `cra://open?…&little=1` honours `CRA_TEST_BACKGROUND`, and `debug?windows=1` logs `collectionBehavior` |
| #178 | Split panes keep their bars with the toolbar hidden (`ShellView.barsShown`), and View ▸ Show Toolbar is disabled in a split: both in files no harness compiles |
| #191 | Move the drop-target rule (a tab over a row's middle splits, never into a folder) out of `SpaceListView` |
| #47 | Move `SpaceListView.revealActiveRow` (scroll the least that shows the row) |
| #139 | Move `navigatedAway` (pinned, URL differs from the saved one) out of `SpaceListView` |
| #3 #21 #86 #195 | Default bindings (⇧⌘J, ⌃⌘1–9, ⇧⌘T, ⌥⌘N) live in `App/KeyBindings.swift`, a known exception |
| #21 | An `undoKey` hook logging whether ⌘Z undoes typing or reopens a tab |
| #49 | `SuggestionEngine` (at most five rows, never the current tab), a known exception |
| #171 | `themeShown` also logs the window's appearance and effective appearance (menus and sheets follow it) |
| #187 | `themeShown` also logs the command bar's appearance and highlight colour |
| #152 | `spaceTip=<n>` logs the tip's text, profile pill and caps |
| #40 #170 | `spaceMenu=1` logs the space header menu's items in order, and the list's right-click menu too |
| #132 #156 | A `windowActive=0\|1` override, since a background scenario window is always "blur, active" |
| #22 | Move `ExtensionStore.Entry.isInstalled` and `isEnabled(inProfile:)` into CraCore |
| #106 | Move the action icon fallback (`default_icon` as a dict or string, else `icons`) into CraCore |
| #9 | Move `IconStyle` into CraCore with a fixture; or `pinExtension` and `extensionIconStyle` hooks plus a toolbar snapshot |
| #89 | A `menuItemsAt=x,y` hook logging each item's title and shortcut |
| #8 | Move `ExtensionPopupWindow.placement(anchor:width:)` and the drag offset into CraCore |
| #137 | A cra.log line when the permission sheet shows (`permission sheet <host>: <kinds> (tab\|little)`), so a scenario can show a Little Window asks for notifications |
| #5 | A `processes` hook logging each helper's `--type=` and whether it runs under the sandbox |
