"""
Request limits for the Gofatho AI server.

Two kinds of limit protect the server and the Gemini API key it may hold:

1. A general limit on every API endpoint (except the health check), counted per
   client IP and per endpoint: GOFATHO_RATE_LIMIT_PER_MIN (default 60).

2. Limits on calls to Gemini that would be paid for with the server's own
   GEMINI_API_KEY (callers who send their own key in the request body or the
   X-Gemini-Api-Key header are not counted here):
     - GOFATHO_GEMINI_RATE_LIMIT_PER_MIN  per client IP, all Gemini endpoints together (default 10)
     - GOFATHO_GEMINI_RATE_LIMIT_PER_DAY  per client IP, rolling 24 hours (default 100)
     - GOFATHO_GEMINI_DAILY_CAP           all clients together, per UTC day (default 500)
   Setting a Gemini limit to 0 stops the server's key from being used at all.

Every limit answers HTTP 429 with a Retry-After header when it is reached.

Client IPs: by default the server counts the address of the connection itself.
Behind a reverse proxy (Render, Hugging Face Spaces) that address is the proxy's,
so set GOFATHO_TRUSTED_PROXY_HOPS to the number of proxies in front of the
server. The client IP is then read from X-Forwarded-For, counting that many
entries from the right, which are the ones the proxies added. Entries further
left can be written by the client and are never used. IPv6 clients are counted
per /64 network, so one machine cannot dodge the limit by changing addresses.

The counters live in this process's memory: they reset when the server restarts
and are not shared between several running copies of the server.
"""

from __future__ import annotations

import ipaddress
import os
import threading
import time
from collections import deque
from datetime import datetime, timedelta, timezone
from typing import Callable, Deque, Dict, Optional, Tuple

from fastapi import HTTPException, Request

DEFAULT_GENERAL_PER_MIN = 60
DEFAULT_GEMINI_PER_MIN = 10
DEFAULT_GEMINI_PER_DAY = 100
DEFAULT_GEMINI_DAILY_CAP = 500

MINUTE = 60.0
DAY = 86400.0

# Paths that are never limited (platform health checks poll these).
EXEMPT_PATHS = {"/api/v1/health"}


def env_limit(name: str, default: int) -> int:
    """Reads a non-negative integer limit from the environment, falling back to the default."""
    raw = os.environ.get(name, "").strip()
    if not raw:
        return default
    try:
        value = int(raw)
    except ValueError:
        return default
    return value if value >= 0 else default


def _normalize_ip(raw: str) -> Optional[str]:
    candidate = raw.strip()
    # "[2001:db8::1]:443" or "203.0.113.7:51234" from some proxies
    if candidate.startswith("[") and "]" in candidate:
        candidate = candidate[1 : candidate.index("]")]
    elif candidate.count(":") == 1:
        candidate = candidate.split(":", 1)[0]
    try:
        ip = ipaddress.ip_address(candidate)
    except ValueError:
        return None
    if isinstance(ip, ipaddress.IPv6Address):
        if ip.ipv4_mapped is not None:
            return str(ip.ipv4_mapped)
        return str(ipaddress.ip_network(f"{ip}/64", strict=False))
    return str(ip)


def client_ip(request: Request) -> str:
    """Returns the key used to count a client's requests (an IPv4 address or an IPv6 /64)."""
    peer = (request.client.host if request.client else "") or ""
    hops = env_limit("GOFATHO_TRUSTED_PROXY_HOPS", 0)
    chosen = peer
    if hops > 0:
        forwarded = ",".join(request.headers.getlist("x-forwarded-for"))
        entries = [e.strip() for e in forwarded.split(",") if e.strip()]
        # Fewer entries than trusted proxies means the request did not come
        # through them, so the connection address is the only one to trust.
        if len(entries) >= hops:
            chosen = entries[-hops]
    normalized = _normalize_ip(chosen)
    if normalized:
        return normalized
    return f"unparsed:{(chosen or 'anonymous')[:64]}"


class SlidingWindowCounter:
    """Thread-safe sliding-window request counter keyed by an arbitrary string."""

    def __init__(self, clock: Callable[[], float] = time.monotonic) -> None:
        self._clock = clock
        self._lock = threading.Lock()
        self._hits: Dict[str, Tuple[float, Deque[float]]] = {}
        self._last_sweep = clock()

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()
            self._last_sweep = self._clock()

    def tracked_keys(self) -> int:
        with self._lock:
            return len(self._hits)

    def hit(self, key: str, limit: int, window: float) -> Optional[int]:
        """Counts one request. Returns None if allowed, or seconds to wait if the limit is reached."""
        now = self._clock()
        with self._lock:
            self._maybe_sweep(now)
            _, q = self._hits.get(key, (window, deque()))
            while q and (now - q[0]) >= window:
                q.popleft()
            if len(q) >= limit:
                self._hits[key] = (window, q)
                wait = window - (now - q[0]) if q else window
                return max(1, int(wait + 0.999))
            q.append(now)
            self._hits[key] = (window, q)
            return None

    def _maybe_sweep(self, now: float) -> None:
        # Drops clients with no requests left inside their window, so memory
        # does not grow with every address that has ever connected.
        if now - self._last_sweep < MINUTE:
            return
        self._last_sweep = now
        stale = [k for k, (w, q) in self._hits.items() if not q or (now - q[-1]) >= w]
        for k in stale:
            del self._hits[k]


class DailyCounter:
    """Thread-safe counter that starts again at 00:00 UTC each day."""

    def __init__(self, now_utc: Callable[[], datetime] = lambda: datetime.now(timezone.utc)) -> None:
        self._now_utc = now_utc
        self._lock = threading.Lock()
        self._day = self._now_utc().date()
        self._count = 0

    def reset(self) -> None:
        with self._lock:
            self._day = self._now_utc().date()
            self._count = 0

    def _roll(self) -> datetime:
        now = self._now_utc()
        if now.date() != self._day:
            self._day = now.date()
            self._count = 0
        return now

    def try_add(self, cap: int) -> Optional[int]:
        """Adds one if under the cap. Returns None if added, or seconds until the next UTC day."""
        with self._lock:
            now = self._roll()
            if self._count >= cap:
                tomorrow = datetime.combine(self._day + timedelta(days=1), datetime.min.time(), tzinfo=timezone.utc)
                return max(1, int((tomorrow - now).total_seconds() + 0.999))
            self._count += 1
            return None

    def used_today(self) -> int:
        with self._lock:
            self._roll()
            return self._count


def _too_many(message: str, retry_after: int) -> HTTPException:
    return HTTPException(status_code=429, detail=message, headers={"Retry-After": str(retry_after)})


class RequestLimits:
    def __init__(self) -> None:
        self.general = SlidingWindowCounter()
        self.gemini_per_ip = SlidingWindowCounter()
        self.gemini_daily = DailyCounter()

    def reset(self) -> None:
        self.general.reset()
        self.gemini_per_ip.reset()
        self.gemini_daily.reset()

    def check_general(self, request: Request) -> None:
        path = request.url.path
        if path in EXEMPT_PATHS:
            return
        limit = env_limit("GOFATHO_RATE_LIMIT_PER_MIN", DEFAULT_GENERAL_PER_MIN)
        wait = self.general.hit(f"{client_ip(request)}|{path}", limit, MINUTE)
        if wait is not None:
            raise _too_many(
                f"Rate limit exceeded ({limit} requests per minute to this endpoint). Please retry shortly.",
                wait,
            )

    def reserve_gemini_call(self, request: Request) -> None:
        """Call just before the server spends its own GEMINI_API_KEY on a request."""
        ip = client_ip(request)
        per_min = env_limit("GOFATHO_GEMINI_RATE_LIMIT_PER_MIN", DEFAULT_GEMINI_PER_MIN)
        per_day = env_limit("GOFATHO_GEMINI_RATE_LIMIT_PER_DAY", DEFAULT_GEMINI_PER_DAY)
        cap = env_limit("GOFATHO_GEMINI_DAILY_CAP", DEFAULT_GEMINI_DAILY_CAP)

        wait = self.gemini_per_ip.hit(f"{ip}|minute", per_min, MINUTE)
        if wait is not None:
            raise _too_many(
                f"AI request limit reached ({per_min} per minute). Please retry shortly.", wait
            )
        wait = self.gemini_per_ip.hit(f"{ip}|day", per_day, DAY)
        if wait is not None:
            raise _too_many(
                f"Daily AI request limit reached for this device ({per_day} per 24 hours). Please try again later.",
                wait,
            )
        wait = self.gemini_daily.try_add(cap)
        if wait is not None:
            raise _too_many(
                "The server's daily AI request limit has been reached. It resets at midnight UTC.", wait
            )

    def snapshot(self) -> Dict[str, int]:
        return {
            "requests_per_min_per_endpoint": env_limit("GOFATHO_RATE_LIMIT_PER_MIN", DEFAULT_GENERAL_PER_MIN),
            "gemini_requests_per_min_per_client": env_limit("GOFATHO_GEMINI_RATE_LIMIT_PER_MIN", DEFAULT_GEMINI_PER_MIN),
            "gemini_requests_per_day_per_client": env_limit("GOFATHO_GEMINI_RATE_LIMIT_PER_DAY", DEFAULT_GEMINI_PER_DAY),
            "gemini_daily_cap": env_limit("GOFATHO_GEMINI_DAILY_CAP", DEFAULT_GEMINI_DAILY_CAP),
            "gemini_server_key_calls_today": self.gemini_daily.used_today(),
        }
