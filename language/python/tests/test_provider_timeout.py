from __future__ import annotations

import sys
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.adapters.anthropic import AnthropicConfig, AnthropicModel
from praxo.adapters.gemini import GeminiConfig, GeminiModel
from praxo.adapters.openaicompat import OpenAIConfig, OpenAICompatibleModel
from praxo.errors import PraxoError
from praxo.model import Message, Request


class ProviderTimeoutTest(unittest.IsolatedAsyncioTestCase):
    async def test_stalled_default_transports_map_to_praxo_error(self) -> None:
        class Stall(BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                self.rfile.read(int(self.headers.get("Content-Length", "0")))
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", "10")
                self.end_headers()
                try:
                    self.wfile.write(b"{")
                    self.wfile.flush()
                    time.sleep(0.4)
                except OSError:
                    pass

            def log_message(self, *args: Any) -> None:
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Stall)
        server.daemon_threads = True
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f"http://127.0.0.1:{server.server_port}"
        request = Request(messages=[Message(role="user", content="hi")])
        models = (
            (
                "openai",
                OpenAICompatibleModel(
                    OpenAIConfig(
                        base_url=base + "/v1",
                        model="m",
                        api_key="k",
                        timeout=0.05,
                    )
                ),
            ),
            (
                "anthropic",
                AnthropicModel(
                    AnthropicConfig(
                        api_key="k",
                        model="m",
                        base_url=base,
                        timeout=0.05,
                    )
                ),
            ),
            (
                "gemini",
                GeminiModel(
                    GeminiConfig(
                        api_key="k",
                        model="m",
                        base_url=base,
                        timeout=0.05,
                    )
                ),
            ),
        )
        try:
            for name, model in models:
                with self.subTest(provider=name):
                    with self.assertRaisesRegex(PraxoError, "request timed out"):
                        await model.generate(request)
                    with self.assertRaisesRegex(PraxoError, "request timed out"):
                        await model.generate_stream(request, lambda _delta: None)
        finally:
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
