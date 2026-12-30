import importlib.util
import tempfile
import unittest
from pathlib import Path

VALIDATOR = Path(__file__).with_name('verify-intent-descriptions.py')
spec = importlib.util.spec_from_file_location('verify_intent_descriptions', VALIDATOR)
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)


def scan(source):
    with tempfile.TemporaryDirectory() as root:
        Path(root, 'Intent.swift').write_text(source)
        return validator.problems(root)


class IntentDescriptionTests(unittest.TestCase):
    def test_apple_and_iphone_in_a_description_are_rejected(self):
        issues = scan('static var description = IntentDescription(\n    "Apple Intelligence on this iPhone reads it."\n)')
        self.assertEqual(len(issues), 2)

    def test_apple_in_a_title_is_allowed(self):
        self.assertEqual(scan('static var title: LocalizedStringResource = "Log Apple Pay Purchase"'), [])

    def test_shipped_intents_pass(self):
        self.assertEqual(validator.problems(Path(__file__).parent.parent / 'Rolyn'), [])


if __name__ == '__main__':
    unittest.main()
