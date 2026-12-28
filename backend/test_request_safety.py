#!/usr/bin/env python3
"""
Tests for the size limits and plain error messages in request_safety.py, and for
how the API server applies them.

Gemini is never called: the server's network calls are replaced with stubs.
"""
import json
import os
import sqlite3
import sys
import unittest
from unittest import mock

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
if BASE_DIR not in sys.path:
    sys.path.insert(0, BASE_DIR)

# Reuse the baseline suite's database selection (shipped database, or the JSON fixture).
import test_gofatho_backend_baseline as baseline  # noqa: E402

from fastapi.testclient import TestClient  # noqa: E402

import fastapi_rag_server as srv  # noqa: E402
import request_safety as limits  # noqa: E402

FAKE_KEY = "caller-test-key-not-real-0002"
ENV_VARS = ["GEMINI_API_KEY", "GOFATHO_RATE_LIMIT_PER_MIN", "GOFATHO_DB_PATH"]


class ServerCase(unittest.TestCase):
    def setUp(self):
        saved = {name: os.environ.get(name) for name in ENV_VARS}

        def restore():
            for name, value in saved.items():
                if value is None:
                    os.environ.pop(name, None)
                else:
                    os.environ[name] = value
            srv.rate_limiter.reset()

        self.addCleanup(restore)
        os.environ.pop("GEMINI_API_KEY", None)
        os.environ.pop("GOFATHO_RATE_LIMIT_PER_MIN", None)
        os.environ["GOFATHO_DB_PATH"] = baseline.TEST_DB_PATH
        srv.rate_limiter.reset()
        self.client = TestClient(srv.app)

        patcher = mock.patch.object(srv, "call_gemini_json", return_value=None)
        self.gemini = patcher.start()
        self.addCleanup(patcher.stop)

    def detail(self, response, status):
        self.assertEqual(response.status_code, status, response.text[:300])
        detail = response.json()["detail"]
        self.assertIsInstance(detail, str)
        return detail


class TestTextLimits(ServerCase):
    def test_longest_question_is_answered_and_one_more_letter_is_refused(self):
        longest = ("Saro " * limits.MAX_MESSAGE_CHARS)[: limits.MAX_MESSAGE_CHARS]
        self.assertEqual(self.client.post("/api/v1/chat", json={"message": longest}).status_code, 200)
        calls = self.gemini.call_count
        detail = self.detail(self.client.post("/api/v1/chat", json={"message": longest + "a"}), 422)
        self.assertEqual(detail, "'message' is too long. The most it can hold is 2,000 characters.")
        self.assertEqual(self.gemini.call_count, calls)

    def test_every_text_field_that_does_work_has_a_limit(self):
        long_text = "a" * (limits.MAX_IMAGE_BASE64_CHARS // 100)
        cases = [
            ("/api/v1/translate", {"text": long_text}, "text"),
            ("/api/v1/transliterate", {"text": long_text}, "text"),
            ("/api/v1/tts", {"text": long_text}, "text"),
            ("/api/v1/ometo/convert", {"text": long_text}, "text"),
            ("/api/v1/chat/deep_rag", {"query_text": long_text}, "query_text"),
            ("/api/v1/voice/converse", {"raw_transcript": long_text}, "raw_transcript"),
            ("/api/v1/morph/analyze_sentence", {"sentence": long_text}, "sentence"),
            ("/api/v1/ocr/translate_image", {"ocr_text_or_base64": long_text}, "ocr_text_or_base64"),
            ("/api/v1/quiz/grade", {"quiz_code": long_text, "selected_option": "A"}, "quiz_code"),
        ]
        for path, body, field in cases:
            with self.subTest(path=path):
                detail = self.detail(self.client.post(path, json=body), 422)
                self.assertIn(f"'{field}' is too long", detail)

    def test_no_text_field_was_forgotten(self):
        """Every text field of every request model must say how long it may be."""
        forgotten = []
        for name, schema in srv.app.openapi()["components"]["schemas"].items():
            for field, spec in schema.get("properties", {}).items():
                if name in ("HTTPValidationError", "ValidationError"):
                    continue
                for option in spec.get("anyOf", [spec]):
                    limited = "maxLength" in option or "pattern" in option
                    if option.get("type") == "string" and not limited:
                        forgotten.append(f"{name}.{field}")
                    if option.get("type") == "array" and "maxItems" not in option:
                        forgotten.append(f"{name}.{field}")
        self.assertEqual(forgotten, [])

    def test_long_history_is_refused(self):
        history = [{"role": "user", "text": "Saro"}] * (limits.MAX_HISTORY_ITEMS + 1)
        detail = self.detail(self.client.post("/api/v1/chat", json={"message": "Saro", "history": history}), 422)
        self.assertIn("'history' has too many items", detail)

    def test_long_correction_is_refused_and_not_saved(self):
        with mock.patch.object(srv, "get_db", side_effect=AssertionError("the database was opened")):
            body = {"source_text": "x", "source_lang": "eng_Latn", "suggested_gofatho_latin": "a" * 2001}
            self.detail(self.client.post("/api/v1/feedback", json=body), 422)

    def test_long_search_text_is_refused(self):
        r = self.client.get("/api/v1/dictionary", params={"q": "a" * (limits.MAX_QUERY_BYTES + 1)})
        self.assertEqual(self.detail(r, 414), "The search text is too long.")


class TestBodyLimit(ServerCase):
    def test_large_body_is_refused_with_cors_headers(self):
        origin = srv.ALLOWED_ORIGINS[0]
        r = self.client.post(
            "/api/v1/chat",
            content=b"x" * (limits.MAX_BODY_BYTES + 1),
            headers={"Content-Type": "application/json", "Origin": origin},
        )
        self.assertIn("too large", self.detail(r, 413))
        self.assertEqual(r.headers.get("access-control-allow-origin"), origin)

    def test_body_without_a_stated_length_is_counted_too(self):
        piece = b"x" * 1_000_000
        sent = []

        def pieces():
            for _ in range(20):
                sent.append(1)
                yield piece

        r = self.client.post("/api/v1/chat", content=pieces(), headers={"Content-Type": "application/json"})
        self.assertIn("too large", self.detail(r, 413))


class TestMessages(ServerCase):
    def test_errors_never_repeat_what_was_sent(self):
        secret = "my-own-gemini-key-" * 20
        r = self.client.post("/api/v1/chat", json={"message": "Saro", "gemini_api_key": secret})
        self.detail(r, 422)
        self.assertNotIn("my-own-gemini-key", r.text)

    def test_missing_field_and_broken_json(self):
        self.assertEqual(self.detail(self.client.post("/api/v1/chat", json={}), 422), "'message' is missing.")
        r = self.client.post("/api/v1/chat", content=b"{oops", headers={"Content-Type": "application/json"})
        self.assertEqual(self.detail(r, 422), "The request is not valid JSON.")

    def test_database_problem_is_explained_without_details(self):
        with mock.patch.object(srv, "get_db", side_effect=sqlite3.OperationalError("no such table: secret_name")):
            r = self.client.get("/api/v1/dictionary?q=lo77o")
        self.assertIn("language data", self.detail(r, 503))
        self.assertNotIn("secret_name", r.text)


class TestSpeechAndPhotosSayWhatTheyCannotDo(ServerCase):
    def photo(self, key=FAKE_KEY, **extra):
        body = {"ocr_text_or_base64": "aGVsbG8=", "is_base64_image": True, **extra}
        return self.client.post("/api/v1/ocr/translate_image", json=body, headers={"X-Gemini-Api-Key": key})

    def test_speech_to_text_says_it_is_not_available(self):
        self.assertIn("cannot turn speech into text", self.detail(self.client.post("/api/v1/asr"), 501))

    def test_text_to_speech_does_not_claim_sound(self):
        body = self.client.post("/api/v1/tts", json={"text": "Saro"}).json()
        self.assertFalse(body["audio_available"])
        self.assertIsNone(body["model"])
        self.assertEqual(body["status"], "text_only")

    def test_health_lists_no_speech_model(self):
        self.assertEqual(self.client.get("/api/v1/health").json()["voice_models"], {"asr": None, "tts": None})

    def test_photo_without_a_key_is_refused(self):
        self.assertIn("not set up", self.detail(self.photo(key=""), 503))

    def test_photo_that_cannot_be_read_is_not_treated_as_text(self):
        with mock.patch("ocr_vision_translator.urllib.request.urlopen", side_effect=OSError("offline")):
            r = self.photo()
        self.assertIn("could not be read", self.detail(r, 502))
        self.assertNotIn("aGVsbG8", r.text)

    def test_photo_that_is_read_still_works(self):
        reply = {"raw_ocr_text": "Saro", "english_translation": "Hello"}
        gemini = {"candidates": [{"content": {"parts": [{"text": json.dumps(reply)}]}}]}
        with mock.patch("ocr_vision_translator.urllib.request.urlopen") as net:
            net.return_value.__enter__.return_value.read.return_value = json.dumps(gemini).encode()
            r = self.photo()
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["english_translation"], "Hello")

    def test_only_photo_types_are_accepted(self):
        self.assertEqual(self.detail(self.photo(mime_type="application/pdf"), 422), "'mime_type' is not valid.")

    def test_empty_page_is_refused(self):
        r = self.client.post("/api/v1/ocr/translate_image", json={"ocr_text_or_base64": "  "})
        self.assertIn("cannot be empty", self.detail(r, 422))


if __name__ == "__main__":
    unittest.main(verbosity=2)
