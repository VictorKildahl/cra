# Design system

Cra draws every screen from one vocabulary: the same role gets the same corner, ink, duration,
shadow and type size wherever it appears. A hover fill on a glyph button looks and fades the same
in the toolbar, the find bar and a popover. Corners nested in other corners stay concentric.
Nothing that moves ignores Reduce Motion.

The values are not a scale Cra picked. Arc is the spec ([reviewing.md](reviewing.md) §2), and Arc's
values are a family measured from Arc: a page card's 6 pt corner, a menu's 12, a menu row's 7, a
row hover's 4.5 % black. So each token is one role's value, written down once. Most are measured; some
(the shadows, the text inks, the toolbar's glyph button corner) have no measurement recorded, and both
the code and the gallery say so. Measure Arc before moving other views onto one of those.

## See it

Type `cra://design` in the command bar (or `open cra://design`). The gallery opens in its own window:
- **The tokens:** every corner, ink, duration, shadow and type size by its role, on Arc's light and dark
  dialog grounds side by side, with its value and the Arc it was measured on, or "not measured".
- **The shared components:** dialog buttons and a Settings card.
- **As drawn today:** the roles the audit found drawn differently, beside each other.

It draws from the tokens and components themselves (`UI/Design/DesignGalleryWindow.swift`, the lists in CraCore's
`DesignGallery`), so it can't drift from the app. `design-gallery.scenario` checks that it opens and shows every
section.

## Where it lives

- **`Packages/CraCore/Sources/CraCore/Design/Design.swift`** holds `Design.Radius`, `Design.Ink`,
  `Design.Motion`, `Design.Shadow` and `Design.TypeSize`. Where a surface's measured enum already holds a
  value (`SidebarHoverTiming`, `ToolbarColor`, `LinkSummaryCardLayout`, `CardShadow`…), the token reads it from
  there, so one measurement moves both.
- **A surface Arc draws differently keeps its own enum** in CraCore (`…Tones`, `…Metrics`), with the
  measurement beside the number. It is part of the vocabulary too: what matters is that a view never
  writes the number itself.
- **`DesignTests`** pins the tokens to the measured enums and to Arc's values. It also checks
  concentric corners, text inks stepping down, shadows rising with elevation, and Reduce Motion
  stilling movement.

## The rules (`scripts/lint.py`)

| Rule | Fails on |
|---|---|
| `design-raw-radius` | a corner radius written as a number in a view under `Sources/Cra/UI` |
| `design-raw-duration` | an animation duration written as a number |
| `design-raw-font-size` | a font size written as a number |
| `design-raw-ink` | a grey ink or fill written as an opacity (`.primary.opacity(0.08)`, `withAlphaComponent(0.1)`, `NSColor(white:alpha:)`) |
| `design-circular-corner` | `NSBezierPath(roundedRect:)`, `CGPath(roundedRect:)`, or a layer's `cornerRadius` with no `cornerCurve` (circles and capsules, `… / 2`, are fine). SwiftUI's `RoundedRectangle` is continuous by default |
| `reduce-motion-direct-read` | macOS's Reduce Motion read from `NSWorkspace` or SwiftUI's `accessibilityReduceMotion`, which miss `cra://debug?reduceMotion` and `CRA_TEST_REDUCE`; use `ReduceMotion.isOn` |

The miniature drawings in `UI/Settings/Pictures` are drawn to scale and exempt. Code older than the
rules is grandfathered in `Tests/lint-baseline.txt`, per file. A file that gains a finding fails; a
file that loses one prompts `scripts/lint.py --update-baseline`. The baseline only comes down.

## Adding a value

1. **Is it a role the vocabulary has?** Use the token: `Design.Radius.popover`,
   `Design.Ink.glyphHover(light:)`, `Design.Motion.hover`.
2. **Is it measured from Arc and specific to one surface?** Put it in that surface's CraCore enum,
   with the measurement (Arc version, scale, how), and read it from there.
3. **Is it a new shared role?** Add it to `Design`, with its source, and a line in `DesignTests`.
4. **Nested shape?** `Design.Radius.concentric(outer:inset:)`, unless Arc measured otherwise (Arc's
   menu rows are 7 in a 12 menu at an 8 inset); then write the measurement down.
5. **Something that moves?** `Design.Motion.moving(_:reduceMotion: ReduceMotion.isOn)`. A fade of
   colour or opacity alone may keep its duration.

## Known inconsistencies (audit, 21 Dec 2026)

Same role, different values, and no Arc measurement behind the difference. Each fix changes what is
on screen, so it needs before and after pictures. Bugs come first.

**Bugs**

1. *Fixed 22 Dec 2026:* the Peek bar's hover was always white, so on a light page it couldn't be seen
   (`peek-bar-hover.scenario`).
2. *Fixed 22 Dec 2026* for toasts, Peek, the link summary card and the update banners, which moved with
   Reduce Motion on (`reduce-motion-overlays.scenario`, `test-shiny-toast.sh`, `test-link-summary-panel.sh`).
   Still moving: the Peek badge, the Easel tiles, and list row insert, remove and reorder (only folder
   toggles check it). The lift and press of the round buttons beside a Peek stay on purpose: Arc's run
   under Reduce Motion too (#385).
3. **Eight views read Reduce Motion directly**, so scenarios can't switch it (see `reduce-motion-direct-read`
   in the baseline).

**Corners**

4. **The Library's item card is 12** (`LibraryItemCell`), but `DownloadsTrayRow.corner`
   says it is 10.
5. **Settings cards:** AgentsPane is 12 and the MCP agent tiles are 10, next to Arc's 5.5 card. The
   selected row is 8 in Shortcuts and 6 in Profiles, and the 8 is rounder than the card it sits in.
6. **Circular corners beside continuous ones:**
   - Arc menus drawn with `NSBezierPath` (back/forward, + menu, … menu) while popovers, toasts and
     hover cards are continuous.
   - `NSImage.roundedMask` (FolderPreview's blur, the style editor's blur under a continuous 22 pt
     card).
   - The pinned/Today highlight and the space header in the sidebar.
7. **Dialog text field:** AppDialog is 6, Edit Pinned URL is 5.5 (Arc), at the same height.
8. **The toolbar's glyph buttons are 7** with no measurement recorded. The sidebar's header and dock are 6,
   measured on Arc 1.177, so those are right; measure the toolbar's.

**Inks and fills**

9. **URL-field pin hover is hardcoded at 0.15 / 0.09** (`SpaceColumnView.swift:1459`), next to
   `SidebarTones.pillHover` (0.145 / 0.09).
10. **Light glyph hover on bars:** 0.05 measured in the toolbar; the find bar, the Little Arc strip
    and the extension side panel use 0.06, 0.06 and 0.08, none of them measured.
11. **Library rows use three text-ink pairs** (0.82 / 0.55, 0.82 / 0.5, 0.85 / 0.5).
12. **Folder preview vs favorite preview card** (dark): row hover 0.078 vs 0.07, title 0.83 vs 0.9.
13. **Library grid tiles:** a Media tile hovers to 0.13 and scale 1.05; an Easel tile to 0.08 and 1.06.
14. **Shadows:** six variants for a popover's elevation; three near-copies for hover cards.
15. **Destructive red** comes from six sources; `DialogPalette.destructiveFill` should be the one.
16. **Disabled ink** at ×0.4, ×0.45, ×0.55 and 0.5.

**Motion and type**

17. **Hover fades outside the sidebar** run at 0.10, 0.12 and 0.20 with no measurement; the measured control
    hover is 0.15.
18. **Toast text in three sizes** (14 semibold, 14.5 regular, 11.5 medium) and **button labels in five
    styles**; fractional sizes without a measurement (13.5, 14.5, 12.5, 11.5).
19. **A row's trailing ✕ is 24 pt (Arc's tab ✕)**, but the group and live-folder ✕ are 26 pt with no
    hover fade.
