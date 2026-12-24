#!/usr/bin/env python3
"""
Tests for the request limits in rate_limits.py and how the API server applies them.

Gemini is never called: the server's call_gemini_json and the OCR pipeline's
network call are replaced with stubs, so these tests only count requests.
"""
import os
import sys
import unittest
from datetime import datetime, timezone
from unittest import mock

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
if BASE_DIR not in sys.path:
    sys.path.insert(0, BASE_DIR)

# Reuse the baseline suite's database selection (shipped database, or the JSON fixture).
import test_gofatho_backend_baseline as baseline  # noqa: E402

from fastapi.testclient import TestClient  # noqa: E402
from starlette.requests import Request  # noqa: E402

import fastapi_rag_server as srv  # noqa: E402
import rate_limits  # noqa: E402

FAKE_SERVER_KEY = "server-test-key-not-real-0001"
FAKE_CALLER_KEY = "caller-test-key-not-real-0002"
LIMIT_ENV_VARS = [
    "GOFATHO_RATE_LIMIT_PER_MIN",
    "GOFATHO_GEMINI_RATE_LIMIT_PER_MIN",
    "GOFATHO_GEMINI_RATE_LIMIT_PER_DAY",
    "GOFATHO_GEMINI_DAILY_CAP",
    "GOFATHO_TRUSTED_PROXY_HOPS",
    "GEMINI_API_KEY",
]
GEMINI_REPLY = {
    "gofatho_latin": "Saro",
    "gofatho_fidel": "ሳሮ",
    "amharic": "ሰላም",
    "english": "Hello",
    "grammar_notes": "",
}


def make_request(peer: str = "198.51.100.10", forwarded=None, path: str = "/api/v1/chat") -> Request:
    headers = []
    for value in forwarded or []:
        headers.append((b"x-forwarded-for", value.encode("latin-1")))
    scope = {
        "type": "http",
        "method": "POST",
        "path": path,
        "raw_path": path.encode(),
        "query_string": b"",
        "headers": headers,
        "client": (peer, 50000),
        "server": ("testserver", 80),
        "scheme": "http",
    }
    return Request(scope)


class LimitEnvMixin:
    def setUp(self):
        self._saved_env = {k: os.environ.get(k) for k in LIMIT_ENV_VARS}
        for k in LIMIT_ENV_VARS:
            os.environ.pop(k, None)
        os.environ["GOFATHO_DB_PATH"] = baseline.TEST_DB_PATH
        srv.rate_limiter.reset()

    def tearDown(self):
        for k, v in self._saved_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        srv.rate_limiter.reset()


class TestClientIp(LimitEnvMixin, unittest.TestCase):
    def test_uses_connection_address_by_default_and_ignores_forwarded_header(self):
        req = make_request(peer="198.51.100.10", forwarded=["203.0.113.99"])
        self.assertEqual(rate_limits.client_ip(req), "198.51.100.10")

    def test_one_trusted_proxy_uses_rightmost_forwarded_entry_not_client_written_ones(self):
        os.environ["GOFATHO_TRUSTED_PROXY_HOPS"] = "1"
        # The client wrote "1.2.3.4"; the proxy appended the real address it saw.
        req = make_request(peer="10.0.0.5", forwarded=["1.2.3.4, 203.0.113.7"])
        self.assertEqual(rate_limits.client_ip(req), "203.0.113.7")

    def test_two_trusted_proxies_and_repeated_headers(self):
        os.environ["GOFATHO_TRUSTED_PROXY_HOPS"] = "2"
        req = make_request(peer="10.0.0.5", forwarded=["1.2.3.4", "203.0.113.7, 10.0.0.9"])
        self.assertEqual(rate_limits.client_ip(req), "203.0.113.7")

    def test_missing_forwarded_header_falls_back_to_connection_address(self):
        os.environ["GOFATHO_TRUSTED_PROXY_HOPS"] = "1"
        req = make_request(peer="198.51.100.10")
        self.assertEqual(rate_limits.client_ip(req), "198.51.100.10")

    def test_ipv6_clients_are_grouped_by_64_network(self):
        a = rate_limits.client_ip(make_request(peer="2001:db8:1:2::1"))
        b = rate_limits.client_ip(make_request(peer="2001:db8:1:2:ffff::9"))
        self.assertEqual(a, b)
        self.assertEqual(a, "2001:db8:1:2::/64")

    def test_ipv4_mapped_ipv6_and_port_suffix(self):
        self.assertEqual(rate_limits.client_ip(make_request(peer="::ffff:203.0.113.7")), "203.0.113.7")
        os.environ["GOFATHO_TRUSTED_PROXY_HOPS"] = "1"
        self.assertEqual(
            rate_limits.client_ip(make_request(peer="10.0.0.5", forwarded=["203.0.113.7:51234"])),
            "203.0.113.7",
        )

    def test_garbage_forwarded_value_does_not_crash(self):
        os.environ["GOFATHO_TRUSTED_PROXY_HOPS"] = "1"
        ip = rate_limits.client_ip(make_request(peer="10.0.0.5", forwarded=["not-an-ip"]))
        self.assertTrue(ip.startswith("unparsed:"))


class TestCounters(unittest.TestCase):
    def test_sliding_window_blocks_then_frees_up(self):
        now = [1000.0]
        c = rate_limits.SlidingWindowCounter(clock=lambda: now[0])
        self.assertIsNone(c.hit("k", 2, 60))
        self.assertIsNone(c.hit("k", 2, 60))
        wait = c.hit("k", 2, 60)
        self.assertIsNotNone(wait)
        self.assertGreaterEqual(wait, 59)
        now[0] += 61
        self.assertIsNone(c.hit("k", 2, 60))

    def test_zero_limit_blocks_everything(self):
        c = rate_limits.SlidingWindowCounter()
        self.assertIsNotNone(c.hit("k", 0, 60))

    def test_stale_clients_are_forgotten(self):
        now = [0.0]
        c = rate_limits.SlidingWindowCounter(clock=lambda: now[0])
        for i in range(50):
            c.hit(f"client-{i}", 5, 60)
        self.assertEqual(c.tracked_keys(), 50)
        now[0] += 120
        c.hit("fresh", 5, 60)
        self.assertEqual(c.tracked_keys(), 1)

    def test_daily_counter_resets_at_utc_midnight(self):
        moment = [datetime(2026, 12, 22, 23, 59, 0, tzinfo=timezone.utc)]
        d = rate_limits.DailyCounter(now_utc=lambda: moment[0])
        self.assertIsNone(d.try_add(2))
        self.assertIsNone(d.try_add(2))
        wait = d.try_add(2)
        self.assertEqual(wait, 60)
        moment[0] = datetime(2026, 12, 23, 0, 0, 1, tzinfo=timezone.utc)
        self.assertEqual(d.used_today(), 0)
        self.assertIsNone(d.try_add(2))

    def test_bad_env_values_fall_back_to_defaults(self):
        with mock.patch.dict(os.environ, {"GOFATHO_GEMINI_DAILY_CAP": "lots"}):
            self.assertEqual(rate_limits.env_limit("GOFATHO_GEMINI_DAILY_CAP", 500), 500)
        with mock.patch.dict(os.environ, {"GOFATHO_GEMINI_DAILY_CAP": "-3"}):
            self.assertEqual(rate_limits.env_limit("GOFATHO_GEMINI_DAILY_CAP", 500), 500)
        with mock.patch.dict(os.environ, {"GOFATHO_GEMINI_DAILY_CAP": "0"}):
            self.assertEqual(rate_limits.env_limit("GOFATHO_GEMINI_DAILY_CAP", 500), 0)


class TestServerGeminiLimits(LimitEnvMixin, unittest.TestCase):
    def setUp(self):
        super().setUp()
        os.environ["GEMINI_API_KEY"] = FAKE_SERVER_KEY
        os.environ["GOFATHO_RATE_LIMIT_PER_MIN"] = "1000"
        self.client = TestClient(srv.app)
        patcher = mock.patch.object(srv, "call_gemini_json", return_value=dict(GEMINI_REPLY))
        self.gemini = patcher.start()
        self.addCleanup(patcher.stop)

    def chat(self, **kwargs):
        body = {"message": "Saro", "topic": "general"}
        body.update(kwargs.pop("body", {}))
        return self.client.post("/api/v1/chat", json=body, **kwargs)

    def test_per_client_minute_limit_returns_429_with_retry_after(self):
        os.environ["GOFATHO_GEMINI_RATE_LIMIT_PER_MIN"] = "2"
        self.assertEqual(self.chat().status_code, 200)
        self.assertEqual(self.chat().status_code, 200)
        blocked = self.chat()
        self.assertEqual(blocked.status_code, 429)
        self.assertIn("Retry-After", blocked.headers)
        self.assertIn("per minute", blocked.json()["detail"])
        self.assertEqual(self.gemini.call_count, 2)

    def test_limit_is_shared_across_chat_translate_and_ocr(self):
        os.environ["GOFATHO_GEMINI_RATE_LIMIT_PER_MIN"] = "2"
        self.assertEqual(self.chat().status_code, 200)
        with mock.patch("ocr_vision_translator.urllib.request.urlopen", side_effect=OSError("offline")) as net:
            r = self.client.post(
                "/api/v1/ocr/translate_image",
                json={"ocr_text_or_base64": "aGVsbG8=", "is_base64_image": True},
            )
            self.assertEqual(r.status_code, 200)
            self.assertEqual(net.call_count, 1)
        r = self.client.post(
            "/api/v1/translate",
            json={"text": "zzqx unknown words here", "source_lang": "eng_Latn", "target_lang": "gof_Latn"},
        )
        self.assertEqual(r.status_code, 429)

    def test_per_client_daily_limit(self):
        os.environ["GOFATHO_GEMINI_RATE_LIMIT_PER_DAY"] = "3"
        for _ in range(3):
            self.assertEqual(self.chat().status_code, 200)
        blocked = self.chat()
        self.assertEqual(blocked.status_code, 429)
        self.assertIn("24 hours", blocked.json()["detail"])

    def test_global_daily_cap_applies_across_clients(self):
        os.environ["GOFATHO_GEMINI_DAILY_CAP"] = "2"
        os.environ["GOFATHO_TRUSTED_PROXY_HOPS"] = "1"
        self.assertEqual(self.chat(headers={"X-Forwarded-For": "203.0.113.1"}).status_code, 200)
        self.assertEqual(self.chat(headers={"X-Forwarded-For": "203.0.113.2"}).status_code, 200)
        blocked = self.chat(headers={"X-Forwarded-For": "203.0.113.3"})
        self.assertEqual(blocked.status_code, 429)
        self.assertIn("midnight UTC", blocked.json()["detail"])
        health = self.client.get("/api/v1/health").json()
        self.assertEqual(health["rate_limits"]["gemini_server_key_calls_today"], 2)
        self.assertEqual(health["rate_limits"]["gemini_daily_cap"], 2)

    def test_zero_cap_switches_server_key_off(self):
        os.environ["GOFATHO_GEMINI_DAILY_CAP"] = "0"
        self.assertEqual(self.chat().status_code, 429)
        self.assertEqual(self.gemini.call_count, 0)

    def test_forged_forwarded_header_cannot_dodge_limit_behind_one_proxy(self):
        os.environ["GOFATHO_GEMINI_RATE_LIMIT_PER_MIN"] = "1"
        os.environ["GOFATHO_TRUSTED_PROXY_HOPS"] = "1"
        # Same real client (rightmost entry), different made-up entries in front.
        self.assertEqual(self.chat(headers={"X-Forwarded-For": "1.1.1.1, 203.0.113.50"}).status_code, 200)
        self.assertEqual(self.chat(headers={"X-Forwarded-For": "2.2.2.2, 203.0.113.50"}).status_code, 429)

    def test_forwarded_header_ignored_without_trusted_proxy(self):
        os.environ["GOFATHO_GEMINI_RATE_LIMIT_PER_MIN"] = "1"
        self.assertEqual(self.chat(headers={"X-Forwarded-For": "203.0.113.60"}).status_code, 200)
        self.assertEqual(self.chat(headers={"X-Forwarded-For": "203.0.113.61"}).status_code, 429)

    def test_callers_own_key_is_not_counted(self):
        os.environ["GOFATHO_GEMINI_RATE_LIMIT_PER_MIN"] = "1"
        os.environ["GOFATHO_GEMINI_DAILY_CAP"] = "1"
        for _ in range(3):
            self.assertEqual(self.chat(headers={"X-Gemini-Api-Key": FAKE_CALLER_KEY}).status_code, 200)
            self.assertEqual(self.chat(body={"gemini_api_key": FAKE_CALLER_KEY}).status_code, 200)
        self.assertEqual(self.gemini.call_args[0][0], FAKE_CALLER_KEY)
        self.assertEqual(srv.rate_limiter.gemini_daily.used_today(), 0)

    def test_no_server_key_means_nothing_is_counted(self):
        os.environ.pop("GEMINI_API_KEY", None)
        os.environ["GOFATHO_GEMINI_DAILY_CAP"] = "0"
        self.assertEqual(self.chat().status_code, 200)

    def test_requests_that_do_not_reach_gemini_are_not_counted(self):
        os.environ["GOFATHO_GEMINI_DAILY_CAP"] = "0"
        # Plain-text OCR never calls Gemini.
        r = self.client.post(
            "/api/v1/ocr/translate_image",
            json={"ocr_text_or_base64": "Saro pe7adii? Lo77o na7a.", "is_base64_image": False},
        )
        self.assertEqual(r.status_code, 200)


class TestGeneralLimit(LimitEnvMixin, unittest.TestCase):
    def setUp(self):
        super().setUp()
        self.client = TestClient(srv.app)

    def test_endpoints_without_gemini_are_limited_too(self):
        os.environ["GOFATHO_RATE_LIMIT_PER_MIN"] = "2"
        self.assertEqual(self.client.get("/api/v1/dictionary?q=lo77o").status_code, 200)
        self.assertEqual(self.client.get("/api/v1/dictionary?q=lo77o").status_code, 200)
        blocked = self.client.get("/api/v1/dictionary?q=lo77o")
        self.assertEqual(blocked.status_code, 429)
        self.assertIn("Retry-After", blocked.headers)
        # Each endpoint has its own allowance.
        self.assertEqual(self.client.get("/api/v1/phrasebook").status_code, 200)

    def test_health_check_is_never_limited(self):
        os.environ["GOFATHO_RATE_LIMIT_PER_MIN"] = "1"
        for _ in range(5):
            self.assertEqual(self.client.get("/api/v1/health").status_code, 200)

    def test_429_keeps_cors_headers_for_allowed_origins(self):
        os.environ["GOFATHO_RATE_LIMIT_PER_MIN"] = "1"
        origin = srv.ALLOWED_ORIGINS[0]
        self.client.get("/api/v1/phrasebook", headers={"Origin": origin})
        blocked = self.client.get("/api/v1/phrasebook", headers={"Origin": origin})
        self.assertEqual(blocked.status_code, 429)
        self.assertEqual(blocked.headers.get("access-control-allow-origin"), origin)


if __name__ == "__main__":
    unittest.main(verbosity=2)
