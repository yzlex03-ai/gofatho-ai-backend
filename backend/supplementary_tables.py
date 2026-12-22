"""
Read-only access to the quiz and OCR sample tables.

The shipped database (data/gofatho_ai_master.sqlite) does not contain the
`meeze_quiz_bank` or `ocr_sample_documents` tables. Their rows live in
data/phases6_to_8_tables.json. These helpers read the table from SQLite when it
exists (for example in the test fixture) and otherwise from that JSON file, so
the quiz and OCR endpoints work against the real database without changing it.
"""

import json
import os
import sqlite3
from functools import lru_cache
from typing import Any, Dict, List, Optional

BASE_DIR = os.path.dirname(os.path.abspath(__file__))

SUPPLEMENTARY_TABLES = ("meeze_quiz_bank", "ocr_sample_documents")


def _json_candidates() -> List[str]:
    return [
        os.environ.get("GOFATHO_SUPPLEMENTARY_JSON", ""),
        os.path.join(BASE_DIR, "..", "data", "phases6_to_8_tables.json"),
        "/app/data/phases6_to_8_tables.json",
    ]


@lru_cache(maxsize=1)
def _load_json_tables() -> Dict[str, List[Dict[str, Any]]]:
    for path in _json_candidates():
        if path and os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                data = json.load(f)
            return {name: list(data.get(name, [])) for name in SUPPLEMENTARY_TABLES}
    return {name: [] for name in SUPPLEMENTARY_TABLES}


def table_exists(conn: sqlite3.Connection, table: str) -> bool:
    row = conn.execute(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)
    ).fetchone()
    return row is not None


def fetch_rows(conn: Optional[sqlite3.Connection], table: str) -> List[Dict[str, Any]]:
    """All rows of `table`, ordered by id, from SQLite if present, else from the JSON file."""
    if table not in SUPPLEMENTARY_TABLES:
        raise ValueError(f"Unsupported supplementary table: {table}")
    if conn is not None and table_exists(conn, table):
        cur = conn.execute(f"SELECT * FROM {table} ORDER BY id ASC")
        cols = [c[0] for c in cur.description]
        return [dict(zip(cols, r)) for r in cur.fetchall()]
    rows = _load_json_tables().get(table, [])
    return sorted((dict(r) for r in rows), key=lambda r: r.get("id") or 0)


def count_rows(conn: Optional[sqlite3.Connection], table: str) -> int:
    return len(fetch_rows(conn, table))
