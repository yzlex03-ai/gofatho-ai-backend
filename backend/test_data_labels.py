#!/usr/bin/env python3
"""
Checks the rules by which the app tells full translations from word-by-word
glosses (flutter_app/lib/models/gofatho_models.dart) against the shipped database.

A gloss repeats the Gofa words it could not replace. A translation does not. If
new rows are added to the database and these tests fail, update the app's rules.
"""
import hashlib
import os
import re
import sqlite3
import unittest
from pathlib import Path

ROOT = Path(os.path.dirname(os.path.abspath(__file__))).parent
DB = ROOT / "data" / "gofatho_ai_master.sqlite"
APP_DB = ROOT / "flutter_app" / "assets" / "gofatho_ai_master.sqlite"
BUNDLED = ROOT / "flutter_app" / "lib" / "services" / "bundled_database.dart"
MODELS = ROOT / "flutter_app" / "lib" / "models" / "gofatho_models.dart"


def share_repeated(translation: str, gofa: str) -> float:
    words = [w for w in re.findall(r"\w+", translation.lower()) if len(w) > 1]
    known = set(re.findall(r"\w+", gofa.lower()))
    return sum(w in known for w in words) / len(words) if words else 0.0


class TestTranslationLabels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        conn = sqlite3.connect(DB.as_uri() + "?mode=ro", uri=True)
        cls.phrases = conn.execute(
            "SELECT id, domain, gofatho_latin, gofatho_fidel, english, amharic FROM everyday_phrasebook"
        ).fetchall()
        cls.exercises = conn.execute(
            "SELECT gofatho_prompt_latin, english_translation FROM curriculum_meeze_exercises"
        ).fetchall()
        cls.samples = conn.execute("SELECT id, synced_to_cloud FROM translation_feedback").fetchall()
        conn.close()

    def check(self, machine, full):
        self.assertGreater(sum(machine) / len(machine), 0.4)
        self.assertLess(sum(full) / len(full), 0.05)

    def test_the_app_uses_the_rules_checked_here(self):
        code = MODELS.read_text(encoding="utf-8")
        self.assertIn("englishIsMachine => domain.startsWith('School & Grade');", code)
        self.assertIn("amharicIsMachine => id > 120 && !domain.startsWith('Proverbs');", code)
        self.assertIn("isSample => id <= 8 && syncedToCloud;", code)

    def test_english(self):
        machine = [share_repeated(e, g) for _, d, g, _, e, _ in self.phrases if d.startswith("School & Grade")]
        full = [share_repeated(e, g) for _, d, g, _, e, _ in self.phrases if not d.startswith("School & Grade")]
        self.assertEqual((len(machine), len(full)), (1304, 768))
        self.check(machine, full)

    def test_amharic(self):
        def is_machine(row):
            return row[0] > 120 and not row[1].startswith("Proverbs")

        machine = [share_repeated(r[5], r[3]) for r in self.phrases if is_machine(r)]
        full = [share_repeated(r[5], r[3]) for r in self.phrases if not is_machine(r)]
        self.assertEqual((len(machine), len(full)), (1885, 187))
        self.check(machine, full)

    def test_every_textbook_exercise_is_a_gloss(self):
        shares = [share_repeated(e, g) for g, e in self.exercises]
        self.assertGreater(sum(shares) / len(shares), 0.4)

    def test_only_the_eight_samples_ship_as_feedback(self):
        self.assertEqual(self.samples, [(i, 1) for i in range(1, 9)])


class TestDataReachesTheApp(unittest.TestCase):
    def test_the_app_and_the_server_ship_the_same_data(self):
        self.assertEqual(APP_DB.read_bytes(), DB.read_bytes(), "Copy the new database to both places.")

    def test_the_app_knows_when_its_data_changed(self):
        digest = hashlib.sha256(APP_DB.read_bytes()).hexdigest()
        self.assertIn(
            f"const int bundledDataVersion = 0x{digest[:7]};",
            BUNDLED.read_text(encoding="utf-8"),
            "The database changed. Put the value above in bundled_database.dart, "
            "or people who already have the app will keep the old data.",
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
