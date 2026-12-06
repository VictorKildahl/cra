#!/usr/bin/env python3
"""scripts/lint.py's local-type-in-long-function: a type declared inside a long function body is found (the compiler
then type-checks the whole body on every build), and string braces or short functions don't confuse it."""
import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("lint", ROOT / "scripts/lint.py")
lint = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lint)


def function(body_lines, local=None, name="handle"):
    lines = [f"    func {name}(_ u: URL) {{"]
    lines += [f"        let x{i} = \"{{ not a brace }}\" // }}" for i in range(body_lines)]
    if local:
        lines.insert(len(lines) // 2, f"        {local}")
    return lines + ["    }"]


class LocalTypeTests(unittest.TestCase):
    def test_a_local_typealias_in_a_long_function_is_found(self):
        found = lint.long_functions_with_local_types(["final class A {"] + function(300, "typealias Key = B.Key") + ["}"])
        self.assertEqual([start for start, _ in found], [2])

    def test_every_kind_of_local_type(self):
        for local in ("struct S {}", "final class C {}", "enum E { case a }", "private struct P {}", "protocol Q {}"):
            self.assertTrue(lint.long_functions_with_local_types(function(250, local)), local)

    def test_a_short_function_or_one_without_a_type_is_fine(self):
        self.assertEqual(lint.long_functions_with_local_types(function(50, "typealias Key = B.Key")), [])
        self.assertEqual(lint.long_functions_with_local_types(function(500)), [])

    def test_the_function_ends_where_its_braces_do(self):
        # Two functions: the long one has no local type, the short one after it does. Neither is found.
        lines = function(300) + function(10, "struct S {}", name="other")
        self.assertEqual(lint.long_functions_with_local_types(lines), [])

    def test_multiline_strings_hide_their_braces(self):
        lines = ["    func f() {", '        let js = """', "        }}}} {", '        """'] + ["        _ = 1"] * 250 + \
                ["        typealias K = Int", "    }"]
        self.assertEqual([start for start, _ in lint.long_functions_with_local_types(lines)], [1])

    def test_the_app_has_none(self):
        found, where = lint.findings()
        hits = {k: where[k] for k in found if k[0] == "local-type-in-long-function"}
        self.assertEqual(hits, {}, "a long function declares a type inside it (scripts/lint.py local-type-in-long-function)")


if __name__ == "__main__":
    unittest.main()
