"""
The server's version. It is always the app's version: see "Releasing a new
version" in README.md. The server cannot read flutter_app/pubspec.yaml itself,
because the app's files are not copied to where the server runs.
backend/test_version.py fails if the two differ.
"""

VERSION = "6.2.2"
