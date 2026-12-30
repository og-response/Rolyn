#!/usr/bin/env python3
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_unique_keys as lint


class UniqueKeysLintTests(unittest.TestCase):
    def test_trapping_initializer_is_an_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "ios" / "Rolyn" / "Features"
            root.mkdir(parents=True)
            (root / "Home.swift").write_text(
                "let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })\n"
            )
            errors = lint.scan(Path(tmp) / "ios" / "Rolyn")
        self.assertEqual(len(errors), 1)
        self.assertIn("repeats an id", errors[0])
        self.assertIn("Dictionary(first:)", errors[0])

    def test_first_wins_initializer_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "ios" / "Rolyn" / "Features"
            root.mkdir(parents=True)
            (root / "Home.swift").write_text("let byId = Dictionary(first: rows)\n")
            self.assertEqual(lint.scan(Path(tmp) / "ios" / "Rolyn"), [])


if __name__ == "__main__":
    unittest.main()
