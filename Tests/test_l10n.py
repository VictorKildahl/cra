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
        saved = l10n.keys
        l10n.keys = lambda: {piece.text: piece}
        out = io.StringIO()
        try:
            with contextlib.redirect_stdout(out), self.assertRaises(SystemExit) as stop:
                l10n.check()
        finally:
            l10n.keys = saved
        self.assertEqual(stop.exception.code, 1)
        self.assertIn("AppDelegate.swift:1: 'Open in ' is part of a sentence", out.getvalue())

    def test_no_key_in_cras_code_is_part_of_a_sentence(self):
        self.assertEqual([k.text for k in l10n.keys().values() if l10n.piece_of_a_sentence(k.text)], [])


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
