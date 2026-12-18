from __future__ import annotations

import io
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.adapters._http import (
    ERROR_LIMIT,
    STREAM_LIMIT,
    add_stream_bytes,
    read_bounded,
)
from praxo.adapters.mcp_http import _read_response
from praxo.errors import MCPTransportError, PraxoError


class HttpBudgetTest(unittest.TestCase):
    def test_read_bounded_accepts_exact_limit(self) -> None:
        self.assertEqual(read_bounded(io.BytesIO(b"abcd"), "test", 4), b"abcd")

    def test_read_bounded_rejects_oversized_body(self) -> None:
        with self.assertRaisesRegex(PraxoError, "response exceeds size limit"):
            read_bounded(io.BytesIO(b"abcde"), "test", 4)

    def test_error_limit_is_bounded(self) -> None:
        with self.assertRaisesRegex(PraxoError, "response exceeds size limit"):
            read_bounded(io.BytesIO(b"x" * (ERROR_LIMIT + 1)), "test", ERROR_LIMIT)

    def test_mcp_reader_preserves_transport_error(self) -> None:
        self.assertEqual(_read_response(io.BytesIO(b"abcd"), 4), b"abcd")
        with self.assertRaisesRegex(
            MCPTransportError, "response exceeds size limit"
        ):
            _read_response(io.BytesIO(b"abcde"), 4)

    def test_stream_budget_rejects_overflow_without_allocating(self) -> None:
        self.assertEqual(
            add_stream_bytes(STREAM_LIMIT - 1, 1, "test"), STREAM_LIMIT
        )
        with self.assertRaisesRegex(PraxoError, "stream exceeds size limit"):
            add_stream_bytes(STREAM_LIMIT - 1, 2, "test")


if __name__ == "__main__":
    unittest.main()
