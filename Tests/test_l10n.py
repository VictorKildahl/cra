#!/usr/bin/env python3
"""scripts/l10n.py (Discussion #240): its keys are the ones CraCore's L10nString builds, and `check` fails on a
translation that can't fill its values or a broken shipped list, never on text that isn't translated yet."""
import contextlib
import importlib.util
import io
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("l10n", ROOT / "scripts/l10n.py")
l10n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(l10n)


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
        self.assertEqual(l10n.words_in_values('n == 1 ? L10n.tr("1 item") : L10n.tr("\\(n) items")'), [])
        self.assertEqual(l10n.words_in_values('L10n.tr("Delete your \\(item.title ?? L10n.tr("Pull Requests")) Live Folder?")'), [])

    def test_no_text_in_cras_code_picks_english_words_inside_a_value(self):
        found = []
        for folder, _ in l10n.SOURCES:
            for path in sorted((ROOT / folder).rglob("*.swift")):
                found += [f"{path.relative_to(ROOT)}:{line}" for line in l10n.words_in_values(path.read_text(encoding="utf-8"))]
        self.assertEqual(found, [])


class Check(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        shutil.copytree(ROOT / "resources/l10n/en.lproj", self.folder / "en.lproj")
        self.saved = l10n.L10N
        l10n.L10N = str(self.folder)

    def tearDown(self):
        l10n.L10N = self.saved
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


if __name__ == "__main__":
    unittest.main()
