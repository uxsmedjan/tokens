"""Check the app's two language resources without launching macOS."""

from pathlib import Path
import json
import re
import unittest


MACOS = Path(__file__).resolve().parents[1] / "macos"


def messages(language):
    path = MACOS / f"{language}.lproj" / "Localizable.strings"
    entries = {}
    for line in path.read_text().splitlines():
        key, value = line.removesuffix(";").split(" = ", 1)
        entries[json.loads(key)] = json.loads(value)
    return entries


class LanguageTests(unittest.TestCase):
    def test_both_languages_cover_the_same_messages_and_arguments(self):
        english, swedish = messages("en"), messages("sv")
        self.assertEqual(english.keys(), swedish.keys())
        for key in english:
            with self.subTest(key=key):
                self.assertEqual(english[key], key)
                self.assertTrue(swedish[key].strip())
                self.assertEqual(re.findall(r"%[@d]", key), re.findall(r"%[@d]", swedish[key]))

    def test_static_labels_have_translations(self):
        english = messages("en")
        for path in MACOS.glob("*.swift"):
            for key in re.findall(r'localized\("([^"]+)"', path.read_text()):
                self.assertIn(key, english)
