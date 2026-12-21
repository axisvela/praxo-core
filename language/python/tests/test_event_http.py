from __future__ import annotations

import sys
import threading
import time
import unittest
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.adapters.harmovela import HarmovelaSink
from praxo.adapters.otel import OtelMetrics, OtelSink
from praxo.errors import PraxoError
from praxo.event import Event


def _event() -> Event:
    return Event(
        type="tool.call",
        session_id="s1",
        run_id="run-123",
        data={"name": "echo", "secret": "hidden"},
        at=datetime(2026, 11, 10, 7, 0, 0, tzinfo=timezone.utc),
    )


def _serve(handler: type[BaseHTTPRequestHandler]) -> ThreadingHTTPServer:
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def _stop(server: ThreadingHTTPServer) -> None:
    server.shutdown()
    server.server_close()


class EventTransportTest(unittest.IsolatedAsyncioTestCase):
    async def test_redirects_are_refused_and_targets_not_contacted(self) -> None:
        target_hits = {"count": 0}

        class Target(BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                target_hits["count"] += 1
                self.rfile.read(int(self.headers.get("Content-Length", "0")))
                self.send_response(200)
                self.send_header("Content-Length", "0")
                self.end_headers()

            def log_message(self, *args: Any) -> None:
                pass

        target = _serve(Target)
        target_url = f"http://127.0.0.1:{target.server_port}/capture"

        class Source(BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                self.rfile.read(int(self.headers.get("Content-Length", "0")))
                self.send_response(302)
                self.send_header("Location", target_url)
                self.send_header("Content-Length", "0")
                self.end_headers()

            def log_message(self, *args: Any) -> None:
                pass

        source = _serve(Source)
        source_url = f"http://127.0.0.1:{source.server_port}"
        try:
            sinks = (
                ("harmovela", HarmovelaSink(source_url)),
                ("otel", OtelSink(source_url + "/v1/traces")),
                ("otel-metrics", OtelMetrics(source_url + "/v1/metrics")),
            )
            for name, sink in sinks:
                with self.subTest(sink=name):
                    with self.assertRaises(PraxoError):
                        if isinstance(sink, OtelMetrics):
                            await sink.record_failure(
                                {
                                    "code": "AGENT_MAX_STEPS",
                                    "category": "resource",
                                    "operation": "run.execute",
                                }
                            )
                        else:
                            await sink.emit(_event())
            self.assertEqual(target_hits["count"], 0)
        finally:
            _stop(source)
            _stop(target)

    async def test_stalled_responses_map_to_praxo_error(self) -> None:
        class Stall(BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                self.rfile.read(int(self.headers.get("Content-Length", "0")))
                self.send_response(200)
                self.send_header("Content-Length", "10")
                self.end_headers()
                try:
                    self.wfile.write(b"x")
                    self.wfile.flush()
                    time.sleep(0.4)
                except OSError:
                    pass

            def log_message(self, *args: Any) -> None:
                pass

        server = _serve(Stall)
        base = f"http://127.0.0.1:{server.server_port}"
        try:
            sinks = (
                ("harmovela", HarmovelaSink(base, timeout=0.05)),
                ("otel", OtelSink(base + "/v1/traces", timeout=0.05)),
                (
                    "otel-metrics",
                    OtelMetrics(base + "/v1/metrics", timeout=0.05),
                ),
            )
            for name, sink in sinks:
                with self.subTest(sink=name):
                    with self.assertRaisesRegex(PraxoError, "timed out"):
                        if isinstance(sink, OtelMetrics):
                            await sink.record_failure(
                                {
                                    "code": "AGENT_MAX_STEPS",
                                    "category": "resource",
                                    "operation": "run.execute",
                                }
                            )
                        else:
                            await sink.emit(_event())
        finally:
            _stop(server)


if __name__ == "__main__":
    unittest.main()
