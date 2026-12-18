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
    iter_bounded_lines,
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

    def test_iter_bounded_lines_accepts_exact_limits_and_partial_tail(self) -> None:
        lines = list(
            iter_bounded_lines(
                io.BytesIO(b"ab\ncd\n: ignored"),
                "test",
                line_limit=10,
                stream_limit=15,
            )
        )
        self.assertEqual(lines, [b"ab\n", b"cd\n", b": ignored"])

    def test_iter_bounded_lines_rejects_stream_overflow(self) -> None:
        with self.assertRaisesRegex(PraxoError, "stream exceeds size limit"):
            list(
                iter_bounded_lines(
                    io.BytesIO(b"a\nb\n"), "test", line_limit=4, stream_limit=3
                )
            )

    def test_iter_bounded_lines_bounds_reads_before_overflow(self) -> None:
        class RecordingSource:
            def __init__(self) -> None:
                self.remaining = 1 << 20
                self.requests: list[int] = []
                self.bytes_returned = 0

            def read(self, size: int) -> bytes:
                self.requests.append(size)
                count = min(size, self.remaining)
                self.remaining -= count
                self.bytes_returned += count
                return b"x" * count

        source = RecordingSource()
        with self.assertRaisesRegex(PraxoError, "stream line exceeds limit"):
            list(
                iter_bounded_lines(
                    source, "test", line_limit=64, stream_limit=1 << 20
                )
            )
        self.assertLessEqual(source.bytes_returned, 65)
        self.assertTrue(source.requests)
        self.assertLessEqual(max(source.requests), 65)

    def test_iter_bounded_lines_rejects_oversized_ignored_line(self) -> None:
        with self.assertRaisesRegex(PraxoError, "stream line exceeds limit"):
            list(
                iter_bounded_lines(
                    io.BytesIO(b":" + b"a" * 64 + b"\ndata: {}\n"),
                    "test",
                    line_limit=16,
                    stream_limit=256,
                )
            )

    def test_iter_bounded_lines_propagates_read_error(self) -> None:
        class BrokenSource:
            def read(self, size: int) -> bytes:
                raise OSError("read failed")

        with self.assertRaisesRegex(OSError, "read failed"):
            list(iter_bounded_lines(BrokenSource(), "test"))


if __name__ == "__main__":
    unittest.main()
