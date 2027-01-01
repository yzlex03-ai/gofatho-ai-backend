#!/usr/bin/env python3
"""
Checks that the project has one version number. It is written in two places,
flutter_app/pubspec.yaml and backend/server_version.py, and everything else
reads it from them.
"""
import re
import subprocess
import unittest
from pathlib import Path

from server_version import VERSION

ROOT = Path(__file__).resolve().parent.parent
PUBSPEC = ROOT / "flutter_app" / "pubspec.yaml"
CHECKED = {".py", ".dart", ".yml", ".yaml", ".gradle", ".plist", ".xml", ".kt", ".sh", ".md"}
WRITTEN_IN = {"flutter_app/pubspec.yaml", "backend/server_version.py"}


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class TestOneVersion(unittest.TestCase):
    def test_the_server_has_the_apps_version(self):
        found = re.search(r"^version: (\d+\.\d+\.\d+)\+(\d+)$", PUBSPEC.read_text(encoding="utf-8"), re.M)
        self.assertIsNotNone(found, "pubspec.yaml needs a line like 'version: 6.2.2+23'")
        self.assertEqual(VERSION, found.group(1), "Set the same version in backend/server_version.py.")

    def test_android_and_ios_read_it_from_the_pubspec(self):
        gradle = read("flutter_app/android/app/build.gradle")
        self.assertIn("versionCode = flutter.versionCode", gradle)
        self.assertIn("versionName = flutter.versionName", gradle)
        plist = read("flutter_app/ios/Runner/Info.plist")
        self.assertIn("<string>$(FLUTTER_BUILD_NAME)</string>", plist)
        self.assertIn("<string>$(FLUTTER_BUILD_NUMBER)</string>", plist)

    def test_it_is_written_nowhere_else(self):
        files = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, text=True, check=True)
        exact = re.compile(rf"(?<![\d.]){re.escape(VERSION)}(?![\d.])")
        copies = [
            name
            for name in files.stdout.split("\0")
            if Path(name).suffix in CHECKED
            and name not in WRITTEN_IN
            and not Path(name).name.startswith("test_")
            and exact.search(read(name))
        ]
        self.assertEqual(copies, [], "Read the version instead of repeating it.")


if __name__ == "__main__":
    unittest.main(verbosity=2)
