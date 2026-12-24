#!/usr/bin/env python3
"""scripts/l10n.py (Discussion #240): its keys are the ones CraCore's L10nString builds, and `check` fails on a
translation that can't fill its values or a broken shipped list, never on text that isn't translated yet."""
import contextlib
import importlib.util
import io
import json
import os
import plistlib
import re
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("l10n", ROOT / "scripts/l10n.py")
l10n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(l10n)

# Read-only repo-wide scan caches (mirroring Tests/test_lint.py). Used ONLY by repo-invariant tests so
# unit tests that monkeypatch l10n.L10N / l10n.ENGLISH_LIST / l10n.PLUGINS / l10n.keys stay isolated.
_orig_keys = l10n.keys
_orig_plain = l10n.plain
_keys_cache = None
_plain_cache = None
_sources_cache = None


def _repo_keys():
    global _keys_cache
    if _keys_cache is None:
        _keys_cache = _orig_keys()
    return _keys_cache


def _repo_plain():
    global _plain_cache
    if _plain_cache is None:
        _plain_cache = _orig_plain()
    return _plain_cache


def _repo_sources():
    global _sources_cache
    if _sources_cache is None:
        seen, out = set(), []
        for folder, _ in l10n.SOURCES:
            for path in sorted((ROOT / folder).rglob("*.swift")):
                if path not in seen:
                    seen.add(path)
                    out.append((str(path.relative_to(ROOT)), path.read_text(encoding="utf-8")))
        _sources_cache = out
    return _sources_cache


class Keys(unittest.TestCase):
    def test_a_key_is_built_as_l10nstring_builds_it(self):
        self.assertEqual(l10n.key_of('"Close Tab"'), "Close Tab")
        self.assertEqual(l10n.key_of('"Switch to \\(name) (\\(count) tabs)"'), "Switch to %@ (%@ tabs)")
        self.assertEqual(l10n.key_of('"Zoom \\(zoom)%"'), "Zoom %@%%")
        self.assertEqual(l10n.key_of('"Line\\nTwo \\u{2019}"'), "Line\nTwo \u2019")
        self.assertEqual(l10n.key_of('"In \\(name ?? "Arc")"'), "In %@", "a literal inside a value is part of the value")

    def test_a_translation_fits_when_it_fills_every_value_once(self):
        self.assertTrue(l10n.fits("Открыть %@", "Open %@"))
        self.assertTrue(l10n.fits("%2$@ в %1$@", "%@ in %@"))
        self.assertFalse(l10n.fits("Открыть", "Open %@"))
        self.assertFalse(l10n.fits("%@ %@", "Open %@"))
        self.assertFalse(l10n.fits("%d", "Open %@"), "only %@: a %d would read a value that isn't a number")

    def test_a_counted_form_reads_one_number(self):
        self.assertTrue(l10n.reads_one_number("%lld tabs"))
        self.assertTrue(l10n.reads_one_number("one tab"))
        self.assertFalse(l10n.reads_one_number("%lld of %lld"))
        self.assertFalse(l10n.reads_one_number("%@ tabs"))


class Views(unittest.TestCase):
    def test_a_view_in_a_sentence_is_found(self):
        """`L10n.tr` makes a String, so an icon in it showed its debug dump on the iPhone and the Mac (22 Dec 2026)."""
        self.assertEqual(l10n.views_in_text('Text(L10n.tr("Hold \\(Text("anywhere").italic()) to"))'), [1])
        self.assertEqual(l10n.views_in_text('\nL10n.tr("Press the \\(Image(nsImage: icon)) icon")'), [2])
        self.assertEqual(l10n.views_in_text('Text(L10n.tr("Press the \\(L10nSlots.at(0)) icon"), slots: [Text(Image(nsImage: icon))])'), [])


class WordsInValues(unittest.TestCase):
    def test_an_english_word_chosen_inside_a_value_is_found(self):
        """#2405: "with \\(n) \\(n == 1 ? "item" : "items")" shows "items" in every language."""
        self.assertEqual(l10n.words_in_values('L10n.tr("with \\(n) \\(n == 1 ? "item" : "items").")'), [1])
        self.assertEqual(l10n.words_in_values('\nL10n.tr("Cra scrubbed \\(n) tracker\\(n == 1 ? "" : "s")")'), [2])
        self.assertEqual(l10n.words_in_values(
            'L10n.tr("In use: \\(Self.rules(rules)) from \\(lists == 1 ? "1 list" : "\\(number(lists)) lists").")'), [1])
        self.assertEqual(l10n.words_in_values('L10n.tr("from \\(lists == 1 ? one : "\\(number(lists)) lists").")'), [1])
        self.assertEqual(l10n.words_in_values('n == 1 ? L10n.tr("1 item") : L10n.tr("\\(n) items")'), [])
        self.assertEqual(l10n.words_in_values('L10n.tr("\\(n) \\(L10n.plural("rules", one: "rule", n))")'), [])
        self.assertEqual(l10n.words_in_values('L10n.tr("\\(on ? names.joined(separator: " and ") : none)")'), [])
        self.assertEqual(l10n.words_in_values('L10n.tr("Mode: \\(mode == "automatic" ? auto : other)")'), [])
        self.assertEqual(l10n.words_in_values('L10n.tr("Delete your \\(item.title ?? L10n.tr("Pull Requests")) Live Folder?")'), [])

    def test_counts_go_through_plural_not_a_key_for_one_and_a_key_for_the_rest(self):
        """Russian has other words for 2 tabs and 5 tabs, which "1 tab" and "%@ tabs" can't give it (#2406)."""
        found = _repo_keys()
        for old in ("1 rule", "%@ rules", "1 list", "%@ lists", "%@ of 1 tab", "%@ of %@ tabs", "%@ of 1 favorite", "%@ of %@ favorites",
                    "New Group with %@ Items", "New Group with %@ Tabs", "New Folder with %@ Items", "Share %@ Items…"):
            self.assertNotIn(old, found)
        for counted in ("rules", "tabs", "favorites", "%lld lists", "New Group with %lld Items", "New Group with %lld Tabs",
                        "New Folder with %lld Items", "Share %lld Items…"):
            self.assertEqual(found[counted].kind, "plural", counted)

    def test_no_text_in_cras_code_picks_english_words_inside_a_value(self):
        found = []
        for rel, text in _repo_sources():
            found += [f"{rel}:{line}" for line in l10n.words_in_values(text)]
        self.assertEqual(found, [])


class NotText(unittest.TestCase):
    """Translators found these in PR #2390: a translation of something Cra compares, not shows, broke what read it."""

    def test_no_state_is_read_from_the_start_of_a_translated_text(self):
        """Settings ▸ AI ▸ Agents looked for the translated "Could not start" in the server's English words."""
        found = []
        for rel, text in _repo_sources():
            code = l10n.strip_comments(text)
            found += [f"{os.path.basename(rel)}: {m.group(0)}" for m in re.finditer(r"has(?:Prefix|Suffix)\(\s*L10n\.\w+\([^)]*", code)]
        self.assertEqual(found, [])

    def test_the_docks_process_name_is_not_text(self):
        """The window server calls the Dock "Dock" in every language; translated, Mission Control was never seen (#698)."""
        places = [place for k in _repo_keys().values() if k.text == "Dock" for place in k.places]
        self.assertEqual([p for p in places if "WindowCoverage" in p], [])


class PlainText(unittest.TestCase):
    """Text that skips L10n on the iPhone, or in the Mac files checked so far (#2486), fails the check, so a new
    screen can't ship words no translator sees."""

    def plain(self, swift):
        return [text for _, text in l10n.plain_in(swift)]

    def test_words_a_person_reads_are_found(self):
        self.assertEqual(self.plain('alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))'), ["Cancel"])
        self.assertEqual(self.plain('button.accessibilityLabel = "Show Bottom Bar"'), ["Show Bottom Bar"])
        self.assertEqual(self.plain('Text("ADVERTISEMENT"); alert(title: "OK")'), ["ADVERTISEMENT", "OK"])
        self.assertEqual(self.plain('let title = "Read \\(count) pages"'), ["Read %@ pages"])
        self.assertEqual(self.plain('Text(open ? L10n.tr("Open") : "Closed")'), ["Closed"])
        self.assertEqual(self.plain('case .oneDay: return "1 day"'), ["1 day"])
        self.assertEqual(self.plain('let left = "\\(count) tabs"'), ["%@ tabs"])
        self.assertEqual(self.plain('let html = """\n<h2>Sources</h2><p>\\(body)</p>\n"""'), ["Sources"])

    def test_words_inside_a_value_are_found(self):
        self.assertEqual(self.plain('Text(L10n.tr("Blocked \\(n) \\(n == 1 ? "tracker" : "trackers")"))'), ["tracker", "trackers"])
        self.assertEqual(self.plain('Text("\\(host ?? "All sites")")'), ["All sites"])

    def test_text_through_l10n_and_names_nobody_reads_pass(self):
        for swift in ('Text(L10n.tr("Close Tab"))', 'L10n.plural("%lld Tabs", one: "%lld Tab", n)',
                      'view.accessibilityIdentifier = "Bar Tabs"', 'Image("LaunchMark")', 'UIImage(systemName: "xmark.circle")',
                      'if LaunchOptions.value("CraTrace") == "YES" {}', 'fatalError("init(coder:) is not used")',
                      '// a comment with "Some Words"', 'let id = "menu-row-displayOptions"', 'URL(string: "https://example.com/Some")'):
            self.assertEqual(self.plain(swift), [], swift)

    # promise: #2486
    def test_what_the_mac_app_puts_on_screen_is_found_and_its_log_is_not(self):
        def shown(swift):
            return [text for _, text in l10n.shown_in(swift)]
        self.assertEqual(shown('window.title = title.isEmpty ? "Little Window" : title'), ["Little Window"])
        self.assertEqual(shown('Text(copied ? L10n.tr("Copied") : "Copy Link")'), ["Copy Link"])
        self.assertEqual(shown('Toggle(home ? "\\(p.name) (its settings)" : p.name, isOn: on)'), ["%@ (its settings)"])
        self.assertEqual(shown('AppDialog(title: "Clear it?", message: "It is gone for good.")'), ["Clear it?", "It is gone for good."])
        self.assertEqual(shown('showToast("No article to read"); view.toolTip = "Close Tab"'), ["No article to read", "Close Tab"])
        for swift in ('CraLog.note("tab sleep discards the page")', 'Text(L10n.tr("Close Tab"))', 'Text("Cra")',
                      'CraLog.note(f.stringValue == old ? "name unchanged" : "new name here")', 'SettingsHeader("Links")'):
            self.assertEqual(shown(swift), [], swift)
        files = [os.path.basename(p) for p in l10n.mac_files()]
        self.assertIn("MCPAgentInstaller.swift", files)
        self.assertNotIn("MCPPage.swift", files)
        self.assertNotIn("PerformancePane.swift", files)

    def test_every_checked_text_goes_through_l10n_or_is_listed(self):
        self.assertEqual(_repo_plain(), [])

    def test_a_listed_text_that_is_gone_fails(self):
        saved = l10n.ENGLISH_LIST
        with tempfile.TemporaryDirectory() as folder:
            copy = Path(folder) / "l10n-english.tsv"
            copy.write_text(Path(saved).read_text(encoding="utf-8") + "iOS/Cra/Gone.swift\tOld words\ta reason\nno tabs\n", encoding="utf-8")
            l10n.ENGLISH_LIST = str(copy)
            try:
                problems = l10n.plain()
            finally:
                l10n.ENGLISH_LIST = saved
        self.assertEqual(len(problems), 2, problems)
        self.assertIn("with tabs between", problems[0])
        self.assertIn('iOS/Cra/Gone.swift no longer has "Old words"', problems[1])


class SpokenOnTheMac(unittest.TestCase):
    """What VoiceOver reads is text too: Settings' picture tiles read an English sentence around translated names
    (found by the Turkish translation, #2428)."""

    LABEL = re.compile(r"(?:[aA]ccessibilityLabel\(\s*(?:Text\(\s*)?|\blabel:\s*)$")

    def english_in(self, swift):
        """The spoken labels with words of their own, their values left out, that don't go through L10n."""
        code, out = l10n.strip_comments(swift), []
        for _, literal, before in l10n.literals(code):
            if not self.LABEL.search(before) or (before.rstrip().endswith("label:") and "\\(" not in literal):
                continue
            own = literal
            for a, b in reversed(l10n.interpolations(literal)):
                inside = [text for _, text, start in l10n.literals(literal[a:b]) if not start.endswith("L10n.tr(")]
                own = own[:a - 2] + " ".join(inside) + own[b + 1:]
            if re.search(r"[A-Za-z]{2}", own) and own != '"Cra"':
                out.append(literal)
        return out

    def test_an_english_sentence_around_values_is_found(self):
        self.assertEqual(len(self.english_in('Tile(label: "\\(title): opens \\(place)")')), 1)
        self.assertEqual(len(self.english_in('setAccessibilityLabel("\\(name)\\(on ? "" : ", off")")')), 1)
        self.assertEqual(self.english_in('setAccessibilityLabel("\\(title), \\(subtitle)")'), [])
        self.assertEqual(self.english_in('Tile(label: L10n.tr("\\(title): opens \\(place)"))'), [])

    def test_every_label_voiceover_reads_goes_through_l10n(self):
        found = []
        for path in sorted((ROOT / "Sources/Cra/UI").rglob("*.swift")):
            found += [f"{path.name}: {text}" for text in self.english_in(path.read_text(encoding="utf-8"))]
        self.assertEqual(found, [])


class Pieces(unittest.TestCase):
    def test_a_key_that_starts_or_ends_with_a_space_is_part_of_a_sentence(self):
        """#2389: "Open in " + name can't become "Work alanında aç"; "Open in %@" can."""
        self.assertTrue(l10n.piece_of_a_sentence("Open in "))
        self.assertTrue(l10n.piece_of_a_sentence(" them"))
        self.assertTrue(l10n.piece_of_a_sentence("Expanded, "))
        self.assertFalse(l10n.piece_of_a_sentence("Open in %@"))
        self.assertFalse(l10n.piece_of_a_sentence("Click elements on the page to %@ them"))
        self.assertFalse(l10n.piece_of_a_sentence(", "), "a separator that joins names in a list is whole (#2386)")
        self.assertFalse(l10n.piece_of_a_sentence(" · "))

    def test_check_refuses_a_piece_of_a_sentence(self):
        piece = l10n.Key("Open in ", "tr")
        piece.platforms, piece.places = {"mac"}, ["Sources/Cra/App/AppDelegate.swift:1"]
        saved_keys, saved_plain = l10n.keys, l10n.plain
        l10n.keys = lambda: {piece.text: piece}
        l10n.plain = lambda: []
        out = io.StringIO()
        try:
            with contextlib.redirect_stdout(out), self.assertRaises(SystemExit) as stop:
                l10n.check()
        finally:
            l10n.keys, l10n.plain = saved_keys, saved_plain
        self.assertEqual(stop.exception.code, 1)
        self.assertIn("AppDelegate.swift:1: 'Open in ' is part of a sentence", out.getvalue())

    def test_no_key_in_cras_code_is_part_of_a_sentence(self):
        self.assertEqual([k.text for k in _repo_keys().values() if l10n.piece_of_a_sentence(k.text)], [])


class Check(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        shutil.copytree(ROOT / "resources/l10n/en.lproj", self.folder / "en.lproj")
        self.saved = (l10n.L10N, l10n.keys, l10n.plain)
        l10n.L10N = str(self.folder)
        l10n.keys = _repo_keys
        l10n.plain = _repo_plain

    def tearDown(self):
        l10n.L10N, l10n.keys, l10n.plain = self.saved
        shutil.rmtree(self.folder)

    def language(self, code, text):
        (self.folder / f"{code}.lproj").mkdir()
        (self.folder / f"{code}.lproj/Localizable.strings").write_text(text, encoding="utf-8")

    def run_check(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            try:
                l10n.check()
                return 0, out.getvalue()
            except SystemExit as e:
                return e.code, out.getvalue()

    def test_text_not_translated_yet_never_fails(self):
        self.language("ru", '"Close Tab" = "Закрыть вкладку";\n')
        code, out = self.run_check()
        self.assertEqual(code, 0, out)

    def test_text_cra_no_longer_has_is_a_note(self):
        self.language("ru", '"A sentence Cra never had" = "Фраза";\n')
        code, out = self.run_check()
        self.assertEqual(code, 0, out)
        self.assertIn("1 translations for text Cra no longer has", out)

    def test_a_translation_that_drops_a_value_fails(self):
        self.language("ru", '"Open %@" = "Открыть";\n')
        code, out = self.run_check()
        self.assertEqual(code, 1)
        self.assertIn("doesn't fill", out)

    def test_a_shipped_language_needs_its_table_and_a_known_platform(self):
        (self.folder / "shipped.txt").write_text("fr\nru android\n", encoding="utf-8")
        self.language("ru", "")
        code, out = self.run_check()
        self.assertEqual(code, 1)
        self.assertIn("fr has no resources/l10n/fr.lproj", out)
        self.assertIn("not android", out)


class LeftInEnglish(unittest.TestCase):
    """Texts yyamandevrim found in Settings that no language could translate (PR #2444)."""

    def test_a_bundled_live_folder_plugins_command_is_translated(self):
        # Settings ▸ Shortcuts and the command bar show these from resources/live-folder-plugins/*/manifest.json.
        keys = _repo_keys()
        self.assertIn("New GitHub Live Folder", keys)
        self.assertIn("Subscribe to an RSS or Atom feed as a live folder in your sidebar.", keys)

    def test_the_app_icons_detail_line_is_translated(self):
        self.assertIn("%@ mark on %@", _repo_keys())
        source = (ROOT / "Sources/Cra/UI/Settings/AppIconPicker.swift").read_text(encoding="utf-8")
        self.assertIn('L10n.tr("Ready-made")', source)

    def test_profile_names_are_joined_in_one_place_with_a_translated_and(self):
        for path in sorted((ROOT / "Sources/Cra/UI/Settings").glob("*.swift")):
            self.assertNotIn('+ " and " +', path.read_text(encoding="utf-8"), path.name)
        self.assertIn("%@ and %@", _repo_keys())

    def test_text_the_russian_catalog_could_not_reach_is_translated(self):
        """Found reading the complete Russian catalog (PR #2445): English words put into translated sentences."""
        core, app = ROOT / "Packages/CraCore/Sources/CraCore", ROOT / "Sources/Cra/UI"
        keys = _repo_keys()
        wanted = ("%@ from %@", "Return to Agent", "Return (Not Waiting)", "Return this tab to the waiting agent now.",
                  "Move to Folder", "Move to Group", "New Folder", "New Group", "Split View", "Easel")
        self.assertEqual([k for k in wanted if k not in keys], [])
        # A name in a sentence of its own fits no language that declines it: "Move to %@" with "Folder" in it.
        self.assertFalse("Move to %@" in keys)
        self.assertNotIn('"1 Tab"', (core / "MediaPause.swift").read_text(encoding="utf-8"))
        self.assertNotIn('" from "', (core / "DownloadRow.swift").read_text(encoding="utf-8"))
        self.assertNotIn('buttonTitle = "', (core / "MCPHandoff.swift").read_text(encoding="utf-8"))
        # What is shared goes into the question in Cra's language.
        for path in ("Sidebar/List/SidebarMenus.swift", "Windows/AppDialog.swift", "../Services/EaselShare.swift"):
            self.assertNotRegex((app / path).read_text(encoding="utf-8"), r'kind: (String = )?"')

    # promise: #2486
    def test_text_the_turkish_catalog_could_not_reach_is_translated(self):
        """Found looking through Cra in Turkish: English that stayed on screen with every text translated (#2486)."""
        # A Settings row translates the text it is given, but one with a value in it is no key by then.
        opening = re.compile(r'(?:SettingsFootnote\(|\bdetail:)\s*(?=")')
        for path in sorted((ROOT / "Sources/Cra/UI/Settings").glob("*.swift")):
            code = l10n.strip_comments(path.read_text(encoding="utf-8"))
            for m in opening.finditer(code):
                literal = code[m.end():l10n.scan_literal(code, m.end())]
                self.assertEqual(l10n.interpolations(literal), [], f"{path.name}: {literal} needs L10n.tr")
        settings = (ROOT / "Sources/Cra/UI/Settings/ProfilesPane.swift").read_text(encoding="utf-8")
        self.assertIn('(L10n.tr("Passwords"), "key.fill"', settings)
        # A command's name is its English key: New Group and Manage Spaces… in a space's menu.
        menus = (ROOT / "Sources/Cra/UI/Sidebar/List/SpaceColumnView.swift").read_text(encoding="utf-8")
        self.assertNotRegex(menus, r"title \?\? KeyBindingRegistry")
        self.assertNotIn("title: TabGroupEdits.commandName(", menus)
        tabs = (ROOT / "Packages/CraCore/Sources/CraCore/TabsMenu.swift").read_text(encoding="utf-8")
        self.assertNotIn("title = TabGroupEdits.commandName(", tabs)
        # What Cra says after adding itself to an agent, and the Reader's toast.
        installer = (ROOT / "Sources/Cra/Services/MCPAgentInstaller.swift").read_text(encoding="utf-8")
        self.assertNotRegex(installer, r'say\("|message \+ " [A-Z]|: " Cra asks')
        agents = (ROOT / "Packages/CraCore/Sources/CraCore/MCPAgentSetup.swift").read_text(encoding="utf-8")
        self.assertNotIn('afterAdding: "', agents)
        reader = (ROOT / "Sources/Cra/UI/Windows/MainWindowController+Reader.swift").read_text(encoding="utf-8")
        self.assertNotIn('showToast("', reader)


class LiveFolderPlugins(unittest.TestCase):
    def test_live_folder_manifest_titles_and_descriptions_are_extracted(self):
        found = _repo_keys()
        manifests = list(l10n.plugin_manifests())
        self.assertGreaterEqual(len(manifests), 6)
        for rel, data in manifests:
            cmd = data.get("command") or {}
            for field in ("title", "description"):
                if cmd.get(field):
                    self.assertIn(cmd[field], found, rel)
                    self.assertIn("mac", found[cmd[field]].platforms, rel)

    def test_manifest_extraction_reads_custom_plugin_folder(self):
        saved = l10n.PLUGINS
        with tempfile.TemporaryDirectory() as folder:
            plugin = Path(folder) / "demo"
            plugin.mkdir()
            (plugin / "manifest.json").write_text(json.dumps({
                "id": "cra.demo",
                "command": {"title": "New Demo Live Folder", "description": "Watch demo items."},
            }), encoding="utf-8")
            l10n.PLUGINS = folder
            try:
                extracted = list(l10n.plugin_manifests())
            finally:
                l10n.PLUGINS = saved
        self.assertEqual(len(extracted), 1)
        self.assertEqual(extracted[0][1]["command"]["title"], "New Demo Live Folder")
        self.assertEqual(extracted[0][1]["command"]["description"], "Watch demo items.")


class PluginAndPermissionTexts(unittest.TestCase):
    """The rest of shiroemons' list on Discussion #240: what the live folder plugins say, and macOS's permission prompts."""

    def test_what_the_bundled_plugins_say_is_translated(self):
        found = _repo_keys()
        for text in ("Review Requests", "Not signed in to GitHub", "Sign In to %@ with SSO…", "Last 24 hours", "Item Limit",
                     "Repositories with active pull requests.", "Sign In to Google…", "No Jira issues match your filters",
                     "New articles from this feed will show up here automatically", "Add an RSS Live Folder",
                     "SSO ensures all of your organizations’ PRs appear", "Login with SSO to unlock this folder"):
            self.assertIn(text, found)
            self.assertIn("mac", found[text].platforms, text)

    def test_a_plugins_text_is_read_off_its_script(self):
        script = """
const presentation = {folderTitle: "Tickets", icon: "icon.svg", filters: [{id: "mine", title: "My \\"own\\" 100%"}],
    setup: {key: "server", placeholder: "https://a.com"}, statusMessages: {network: "No connection"}};
return {warning: orgs.length ? "Log in first" : null, title: "Open " + org + " now…", message: text, instanceLabel: "A (" + host + ")"};
"""
        self.assertEqual([t for t, _ in l10n.plugin_texts(script)],
                         ["Tickets", 'My "own" 100%%', "No connection", "Log in first", "Open %@ now…"])

    def test_macos_permission_prompts_are_translated(self):
        found = _repo_keys()
        self.assertIn("Web sites you visit can ask to use the camera.", found)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "l10n" / "ru.lproj").mkdir(parents=True)
            (root / "l10n" / "tr.lproj").mkdir()
            (root / "l10n" / "shipped.txt").write_text("ru mac\n", encoding="utf-8")
            for code in ("ru", "tr"):
                (root / "l10n" / f"{code}.lproj" / "Localizable.strings").write_text(
                    '"Use the \\"camera\\"." = "Камера \\"да\\".";\n"Close Tab" = "x";\n', encoding="utf-8")
            (root / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleName": "Cra", "NSCameraUsageDescription": 'Use the "camera".', "NSMicrophoneUsageDescription": "Use the microphone."}))
            saved, l10n.L10N = l10n.L10N, str(root / "l10n")
            try:
                l10n.write_info_strings(str(root / "Info.plist"), str(root / "out"), "mac")
            finally:
                l10n.L10N = saved
            # Only what a shipped language translates: macOS shows Info.plist's English for the rest.
            self.assertEqual(sorted(p.name for p in (root / "out").iterdir()), ["ru.lproj"])
            entries, errors = l10n.read_strings(str(root / "out" / "ru.lproj" / "InfoPlist.strings"))
            self.assertEqual(errors, [])
            self.assertEqual([(k, v) for k, v, _ in entries], [("NSCameraUsageDescription", 'Камера "да".')])

    def test_the_iphones_permission_prompts_are_translated(self):
        prompts = l10n.permission_texts(str(ROOT / "iOS/Support/Info.plist"))
        self.assertEqual(len(prompts), 5)
        found = _repo_keys()
        for text in prompts.values():
            self.assertIn(text, found)
            self.assertIn("ios", found[text].platforms, text)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for code in ("ru", "tr"):
                (root / "l10n" / f"{code}.lproj").mkdir(parents=True)
                (root / "l10n" / f"{code}.lproj" / "Localizable.strings").write_text('"Use the camera." = "x";\n', encoding="utf-8")
            (root / "l10n" / "shipped.txt").write_text("ru mac\ntr ios\n", encoding="utf-8")
            (root / "Info.plist").write_bytes(plistlib.dumps({"NSCameraUsageDescription": "Use the camera."}))
            saved, l10n.L10N = l10n.L10N, str(root / "l10n")
            try:
                l10n.main(["l10n.py", "infoplist", str(root / "Info.plist"), str(root / "out"), "--platform", "ios"])
            finally:
                l10n.L10N = saved
            self.assertEqual([p.name for p in (root / "out").iterdir()], ["tr.lproj"], "only the iPhone's languages")
        # The app's build writes them into the app, where iOS reads them.
        project = (ROOT / "iOS/Cra.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        self.assertRegex(project, r"l10n\.py.* infoplist .*Support/Info\.plist.*UNLOCALIZED_RESOURCES_FOLDER_PATH.*--platform ios")

    def test_the_apps_other_english_texts_are_translated(self):
        found = _repo_keys()
        for text in ("Once", "Always", "Default", "My Boost", "Other Bookmarks", "Container %@", "%@ in %@", "Expand", "Collapse",
                     "Use Website Color", "Use Desktop Wallpaper", "That file is not an image.", "That folder has no manifest.json.",
                     "Installed %@.", "Installed %@ and the skill for %@.", "Cra couldn’t write %@."):
            self.assertIn(text, found)
        app = ROOT / "Sources/Cra"
        for path, english in (("UI/Sidebar/List/SidebarMenus.swift", r'named: "New Folder"|name: "Container'),
                              ("Services/WebKit/WebKitBrowser.swift", r'buttons: \["OK"'),
                              ("Services/ExtensionStore.swift", r'NSLocalizedDescriptionKey: "'),
                              ("UI/Settings/GeneralPage.swift", r'\?\? "Default"')):
            self.assertNotRegex((app / path).read_text(encoding="utf-8"), english, path)


class CoreAndShownGuardrails(unittest.TestCase):
    def test_core_shown_catches_unlocalized_cracore_ui_constants_and_skips_safe_ones(self):
        hits = lambda swift: [text for _, text in l10n.core_shown_in(swift)]
        self.assertEqual(hits('public static let actionName = "New ChatGPT Message"'), ["New ChatGPT Message"])
        self.assertEqual(hits('public static let menuTitle: String = "Share Cra"'), ["Share Cra"])
        self.assertEqual(hits('static let changedSummary = "The page changed."'), ["The page changed."])
        self.assertEqual(hits('DialogAction("Delete Folder")'), ["Delete Folder"])
        for swift in (
            'public static let actionName = L10n.key("New ChatGPT Message")',
            'public static var changedSummary: String { L10n.tr("The page changed.") }',
            'let title = "Cra"',
            'let internalNote = "Not a UI field name"',
        ):
            self.assertEqual(hits(swift), [], swift)
        files = [os.path.basename(p) for p in l10n.core_files()]
        self.assertIn("AppMenu.swift", files)
        self.assertNotIn("MobileArchive.swift", files)
        self.assertNotIn("PerfInsights.swift", files)
        self.assertNotIn("MCPSnapshot.swift", files)
        self.assertNotIn("SettingsIndex+Entries.swift", files)

    def test_surgical_shown_additions_catch_new_controls_without_false_positives(self):
        shown = lambda swift: [text for _, text in l10n.shown_in(swift)]
        for swift, want in (
            ('ShareLink("Share Page", item: url)', ["Share Page"]),
            ('LabeledContent("Version", value: v)', ["Version"]),
            ('DisclosureGroup("Advanced") { EmptyView() }', ["Advanced"]),
            ('view.setAccessibilityValue("Enabled State")', ["Enabled State"]),
            ('view.setAccessibilityTitle("Close Sidebar")', ["Close Sidebar"]),
            ('button.alternateTitle = "Stop Loading"', ["Stop Loading"]),
            ('item.attributedTitle = "Custom Title"', ["Custom Title"]),
        ):
            self.assertEqual(shown(swift), want, swift)
        for swift in ('NSMenu(title: "Internal Menu")', 'SettingsToggleRow("Row", detail: "Explains it.")'):
            self.assertEqual(shown(swift), [], swift)

    def test_plain_error_puts_l10n_first_and_restricts_tsv_to_non_ui_text(self):
        saved = (l10n.ENGLISH_LIST, l10n.plain_files, l10n.mac_files, l10n.core_files)
        with tempfile.TemporaryDirectory() as folder:
            swift = Path(folder) / "Sample.swift"
            swift.write_text('Text("Hello World")\n', encoding="utf-8")
            empty_tsv = Path(folder) / "empty.tsv"
            empty_tsv.write_text("", encoding="utf-8")
            l10n.ENGLISH_LIST = str(empty_tsv)
            l10n.plain_files, l10n.mac_files, l10n.core_files = (lambda: [str(swift)]), (lambda: []), (lambda: [])
            try:
                problems = l10n.plain()
            finally:
                l10n.ENGLISH_LIST, l10n.plain_files, l10n.mac_files, l10n.core_files = saved
        self.assertEqual(len(problems), 1)
        self.assertIn("wrap user-facing text in L10n.tr(…)", problems[0])
        self.assertIn("only list non-UI text that nobody reads", problems[0])


class NonNativeKeycap(unittest.TestCase):
    def test_spelled_out_shortcuts_are_caught_and_native_wording_passes(self):
        for bad in ("Press Command + F", "Press Shift + Enter", "Press Command E", "Hit Control + Tab", "Press Option Esc"):
            self.assertIsNotNone(l10n.non_native_keycap(bad), bad)
        for good in ("Option-click a link", "Control-click", "Choose Option A or Option B", "Open Command Bar", "Press ⌘F", "Press ⇧↩"):
            self.assertIsNone(l10n.non_native_keycap(good), good)

    def test_no_key_in_cras_code_spells_out_a_macos_shortcut(self):
        self.assertEqual([(k.places[0], k.text) for k in _repo_keys().values() if l10n.non_native_keycap(k.text)], [])


if __name__ == "__main__":
    unittest.main()
