"""
Size limits and plain error messages for the Gofatho AI server.

Three things live here:

1. `RequestSizeLimitMiddleware` stops reading a request once its body is larger than
   MAX_BODY_BYTES and answers HTTP 413. It counts the bytes that arrive, so a
   request that leaves out or understates Content-Length is stopped too. An
   address with more than MAX_QUERY_BYTES after the '?' gets HTTP 414.

2. The longest text each kind of field may hold. The request models use these, so
   a longer text is refused before any search or Gemini call.

3. `validation_message` turns FastAPI's list of validation errors into one plain
   sentence. It never repeats what the caller sent, because that can be a long
   text, a photo or somebody's own Gemini key.

Every refusal is JSON with one `detail` sentence, like the request limits in
rate_limits.py.
"""

from __future__ import annotations

import json
from typing import Any, Dict, Iterable, List

# Characters, not bytes. A page of text is about 3,000 characters.
MAX_MESSAGE_CHARS = 2_000        # one question or one text to translate
MAX_NOTE_CHARS = 2_000           # each long field of a correction
MAX_LABEL_CHARS = 100            # language codes, topics, place names, ids
MAX_KEY_CHARS = 200              # a caller's own Gemini key
MAX_PAGE_CHARS = 6_000           # text already read from a page
MAX_IMAGE_BASE64_CHARS = 8_000_000  # a photo of about 6 MB
MAX_HISTORY_ITEMS = 20
MAX_HISTORY_ITEM_CHARS = 8_000   # earlier answers are longer than questions

# Room for the largest photo and the JSON around it.
MAX_BODY_BYTES = MAX_IMAGE_BASE64_CHARS + 100_000

# The part of the address after '?'. A Fidel letter takes 9 bytes there.
MAX_QUERY_BYTES = 8_000

# The photo types Gemini accepts.
IMAGE_TYPE_PATTERN = r"^image/(jpeg|png|webp|heic|heif)$"


class RequestSizeLimitMiddleware:
    """Refuses request bodies over `max_bytes` with HTTP 413, and never holds more than that much."""

    def __init__(self, app: Any, max_bytes: int = MAX_BODY_BYTES) -> None:
        self.app = app
        self.max_bytes = max_bytes

    async def __call__(self, scope: Dict[str, Any], receive: Any, send: Any) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        if len(scope.get("query_string", b"")) > MAX_QUERY_BYTES:
            await self._refuse(send, 414, "The search text is too long.")
            return

        for name, value in scope.get("headers", []):
            if name == b"content-length" and value.isdigit() and int(value) > self.max_bytes:
                await self._refuse_body(send)
                return

        # Read the body here, counting it, then hand it on whole.
        chunks: List[bytes] = []
        total = 0
        while True:
            message = await receive()
            if message["type"] != "http.request":
                return  # the caller went away
            chunk = message.get("body", b"")
            total += len(chunk)
            if total > self.max_bytes:
                await self._refuse_body(send)
                return
            chunks.append(chunk)
            if not message.get("more_body", False):
                break

        body = b"".join(chunks)
        delivered = False

        async def replay() -> Dict[str, Any]:
            nonlocal delivered
            if not delivered:
                delivered = True
                return {"type": "http.request", "body": body, "more_body": False}
            return await receive()

        await self.app(scope, replay, send)

    async def _refuse_body(self, send: Any) -> None:
        limit = f"{self.max_bytes / 1_000_000:.0f} MB"
        await self._refuse(send, 413, f"This request is too large. The most this server takes is about {limit}.")

    async def _refuse(self, send: Any, status: int, detail: str) -> None:
        payload = json.dumps({"detail": detail}).encode("utf-8")
        await send(
            {
                "type": "http.response.start",
                "status": status,
                "headers": [
                    (b"content-type", b"application/json"),
                    (b"content-length", str(len(payload)).encode("ascii")),
                    (b"connection", b"close"),
                ],
            }
        )
        await send({"type": "http.response.body", "body": payload})


def _field_name(location: Iterable[Any]) -> str:
    """The name of the field, without the 'body' or 'query' in front. Only names the server defines."""
    parts = [str(p) for p in location if isinstance(p, str) and p not in ("body", "query", "header", "path")]
    return parts[-1] if parts else "request"


def validation_message(errors: Iterable[Dict[str, Any]]) -> str:
    """One plain sentence about the first problem. Never includes the value that was sent."""
    first = next(iter(errors), None)
    if first is None:
        return "The request could not be read."
    kind = str(first.get("type", ""))
    if kind == "json_invalid":
        return "The request is not valid JSON."
    field = _field_name(first.get("loc", ()))
    ctx = first.get("ctx") or {}
    if kind == "string_too_long":
        return f"'{field}' is too long. The most it can hold is {ctx.get('max_length'):,} characters."
    if kind == "too_long":
        return f"'{field}' has too many items. The most it can hold is {ctx.get('max_length'):,}."
    if kind == "string_too_short":
        return f"'{field}' cannot be empty."
    if kind == "missing":
        return f"'{field}' is missing."
    return f"'{field}' is not valid."
