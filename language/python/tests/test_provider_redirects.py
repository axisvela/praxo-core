from __future__ import annotations

import json
import sys
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.request import Request as HTTPRequest, build_opener

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.adapters.anthropic import AnthropicConfig, AnthropicModel
from praxo.adapters.gemini import GeminiConfig, GeminiModel
from praxo.adapters.openaicompat import OpenAIConfig, OpenAICompatibleModel
from praxo.errors import PraxoError
from praxo.model import Message, Request


class _Capture(BaseHTTPRequestHandler):
    hits: list[str] = []

    def do_POST(self) -> None:
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        _Capture.hits.append(self.path)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")

    def do_GET(self) -> None:
        self.do_POST()

    def log_message(self, *args: object) -> None:
        return


class _Redirector(BaseHTTPRequestHandler):
    target: str = ""
    final_hits: int = 0
    initial_hits: int = 0

    def do_GET(self) -> None:
        if self.path.endswith("/final"):
            self._final()
            return
        self.send_error(405)

    def do_POST(self) -> None:
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path.endswith("/final"):
            self._final()
            return
        _Redirector.initial_hits += 1
        self.send_response(302)
        self.send_header("Location", _Redirector.target)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def _final(self) -> None:
        _Redirector.final_hits += 1
        payload = {
            "choices": [
                {
                    "message": {"role": "assistant", "content": "ok"},
                    "finish_reason": "stop",
                }
            ],
            "usage": {},
        }
        body = json.dumps(payload).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args: object) -> None:
        return


def _serve(handler: type[BaseHTTPRequestHandler]) -> tuple[ThreadingHTTPServer, threading.Thread]:
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, thread


class ProviderRedirectTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self) -> None:
        _Capture.hits = []
        _Redirector.initial_hits = 0

    @classmethod
    def setUpClass(cls) -> None:
        cls.capture, cls.capture_thread = _serve(_Capture)
        cls.redirector, cls.redirector_thread = _serve(_Redirector)
        host, port = cls.capture.server_address
        cls.capture_url = f"http://{host}:{port}/capture"
        dhost, dport = cls.redirector.server_address
        cls.redirect_base = f"http://{dhost}:{dport}"

    @classmethod
    def tearDownClass(cls) -> None:
        for server, thread in (
            (cls.capture, cls.capture_thread),
            (cls.redirector, cls.redirector_thread),
        ):
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)

    def request(self) -> Request:
        return Request(messages=[Message(role="user", content="hi")])

    def _assert_not_forwarded(self) -> None:
        self.assertEqual(_Redirector.initial_hits, 1, "provider did not reach the redirect source")
        self.assertEqual(
            _Capture.hits,
            [],
            "cross-origin redirect target must not receive the request",
        )

    async def test_openai_cross_origin_redirect_rejected(self) -> None:
        _Capture.hits = []
        _Redirector.target = self.capture_url
        model = OpenAICompatibleModel(
            OpenAIConfig(base_url=self.redirect_base, api_key="dummy", model="m")
        )
        with self.assertRaisesRegex(PraxoError, "cross-origin redirect rejected"):
            await model.generate(self.request())
        self._assert_not_forwarded()

    async def test_anthropic_cross_origin_redirect_rejected(self) -> None:
        _Capture.hits = []
        _Redirector.target = self.capture_url
        model = AnthropicModel(
            AnthropicConfig(api_key="dummy", model="m", base_url=self.redirect_base)
        )
        with self.assertRaisesRegex(PraxoError, "cross-origin redirect rejected"):
            await model.generate(self.request())
        self._assert_not_forwarded()

    async def test_gemini_cross_origin_redirect_rejected(self) -> None:
        _Capture.hits = []
        _Redirector.target = self.capture_url
        model = GeminiModel(
            GeminiConfig(api_key="dummy", model="m", base_url=self.redirect_base)
        )
        with self.assertRaisesRegex(PraxoError, "cross-origin redirect rejected"):
            await model.generate(self.request())
        self._assert_not_forwarded()

    async def test_openai_same_origin_redirect_is_followed(self) -> None:
        _Redirector.final_hits = 0
        dhost, dport = self.redirector.server_address
        _Redirector.target = f"http://{dhost}:{dport}/final"
        model = OpenAICompatibleModel(
            OpenAIConfig(base_url=self.redirect_base, api_key="dummy", model="m")
        )
        response = await model.generate(self.request())
        self.assertEqual(response.message.content, "ok")
        self.assertEqual(_Redirector.final_hits, 1)

    def test_unrestricted_redirect_reaches_capture_as_get(self) -> None:
        _Capture.hits = []
        _Redirector.target = self.capture_url
        request = HTTPRequest(self.redirect_base, data=b"{}", method="POST")
        with build_opener().open(request, timeout=5) as response:
            self.assertEqual(response.read(), b"{}")
        self.assertEqual(_Capture.hits, ["/capture"])


if __name__ == "__main__":
    unittest.main()
