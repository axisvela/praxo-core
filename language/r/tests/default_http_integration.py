from __future__ import annotations

import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time
from urllib.parse import urlsplit


REPO = Path(__file__).resolve().parents[3]
DRIVER = Path(__file__).resolve().parent / "default_http_driver.R"
OUTER_TIMEOUT_SECONDS = 30.0


def find_rscript() -> str:
    candidate = os.environ.get("RSCRIPT")
    if candidate:
        return candidate
    found = shutil.which("Rscript")
    if found:
        return found
    fallback = Path(r"D:\dev\R\bin\Rscript.exe")
    if fallback.exists():
        return str(fallback)
    raise RuntimeError("Rscript executable not found; set RSCRIPT")


RSCRIPT = find_rscript()


def sse_body(events: list[dict]) -> bytes:
    return "\n\n".join(f"data: {json.dumps(event)}" for event in events).encode(
        "utf-8"
    )


class QuietHandler(http.server.BaseHTTPRequestHandler):
    server_version = "PraxoRHttpFixture/1.0"

    def log_message(self, _format, *_args):
        return

    def do_GET(self):
        self._dispatch()

    def do_POST(self):
        self._dispatch()

    def do_PUT(self):
        self._dispatch()

    def do_DELETE(self):
        self._dispatch()

    def _dispatch(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length else b""
        self.server.requests.append({
            "method": self.command,
            "path": self.path,
            "headers": {
                key.lower(): value for key, value in self.headers.items()
            },
            "body": body.decode("utf-8", errors="replace"),
        })
        parsed = urlsplit(self.path)
        path = parsed.path
        try:
            payload = json.loads(body.decode("utf-8")) if body else {}
        except (UnicodeDecodeError, json.JSONDecodeError):
            payload = {}
        if path.startswith("/stall"):
            time.sleep(1.5)
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/redirect"):
            location = f"http://{self.headers.get('Host')}/target"
            self._send(302, b"redirect", "text/plain", {"Location": location})
            return
        if path.startswith("/target"):
            self._send(200, b"{}", "application/json")
            return
        if not path.startswith("/success"):
            self._send(404, b"not found", "text/plain")
            return
        stream = payload.get("stream") is True or path.endswith(
            ":streamGenerateContent"
        ) or "alt=sse" in parsed.query
        if path.endswith("/chat/completions"):
            if stream:
                self._send(
                    200,
                    sse_body([
                        {"choices": [{"delta": {"content": "o"}}]},
                        {
                            "choices": [{
                                "delta": {"content": "k"},
                                "finish_reason": "stop",
                            }],
                            "usage": {
                                "prompt_tokens": 1,
                                "completion_tokens": 1,
                            },
                        },
                    ]) + b"\n\ndata: [DONE]\n\n",
                    "text/event-stream",
                )
            else:
                self._send_json({
                    "choices": [{
                        "message": {"role": "assistant", "content": "ok"},
                        "finish_reason": "stop",
                    }],
                    "usage": {"prompt_tokens": 1, "completion_tokens": 1},
                })
            return
        if path.endswith("/v1/messages"):
            if stream:
                self._send(
                    200,
                    sse_body([
                        {
                            "type": "message_start",
                            "message": {
                                "usage": {
                                    "input_tokens": 1,
                                    "cache_read_input_tokens": 0,
                                }
                            },
                        },
                        {
                            "type": "content_block_delta",
                            "index": 0,
                            "delta": {"type": "text_delta", "text": "o"},
                        },
                        {
                            "type": "content_block_delta",
                            "index": 0,
                            "delta": {"type": "text_delta", "text": "k"},
                        },
                        {
                            "type": "message_delta",
                            "delta": {"stop_reason": "end_turn"},
                            "usage": {"output_tokens": 1},
                        },
                        {"type": "message_stop"},
                    ]) + b"\n\n",
                    "text/event-stream",
                )
            else:
                self._send_json({
                    "content": [{"type": "text", "text": "ok"}],
                    "stop_reason": "end_turn",
                    "usage": {"input_tokens": 1, "output_tokens": 1},
                })
            return
        if path.endswith(":streamGenerateContent") or path.endswith(
            ":generateContent"
        ):
            if stream:
                self._send(
                    200,
                    sse_body([
                        {
                            "candidates": [{
                                "content": {"parts": [{"text": "o"}]},
                            }]
                        },
                        {
                            "candidates": [{
                                "content": {"parts": [{"text": "k"}]},
                                "finishReason": "STOP",
                            }],
                            "usageMetadata": {
                                "promptTokenCount": 1,
                                "candidatesTokenCount": 1,
                            },
                        },
                    ]) + b"\n\n",
                    "text/event-stream",
                )
            else:
                self._send_json({
                    "candidates": [{
                        "content": {"parts": [{"text": "ok"}]},
                        "finishReason": "STOP",
                    }],
                    "usageMetadata": {
                        "promptTokenCount": 1,
                        "candidatesTokenCount": 1,
                    },
                })
            return
        if path.endswith("/events"):
            self._send(201, b"", "application/json")
            return
        if path.endswith("/v1/traces") or path.endswith("/v1/metrics"):
            self._send(200, b"", "application/json")
            return
        if path.endswith("/sandbox/v1/info"):
            self._send_json({})
            return
        self._send(404, b"not found", "text/plain")

    def _send_json(self, value: dict) -> None:
        self._send(
            200,
            json.dumps(value, separators=(",", ":")).encode("utf-8"),
            "application/json",
        )

    def _send(
        self,
        status: int,
        body: bytes,
        content_type: str,
        headers: dict[str, str] | None = None,
    ) -> None:
        try:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            for key, value in (headers or {}).items():
                self.send_header(key, value)
            self.end_headers()
            if body:
                self.wfile.write(body)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            return


class FixtureServer(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address):
        super().__init__(address, QuietHandler)
        self.requests = []


def run_driver(base_url: str) -> subprocess.CompletedProcess[str]:
    with tempfile.TemporaryDirectory(prefix="praxo-r-curlrc-") as curl_home:
        (Path(curl_home) / "_curlrc").write_text(
            "location\n", encoding="utf-8"
        )
        env = os.environ.copy()
        env["CURL_HOME"] = curl_home
        env["HOME"] = curl_home
        env["USERPROFILE"] = curl_home
        return subprocess.run(
            [
                RSCRIPT,
                "--vanilla",
                str(DRIVER),
                base_url,
            ],
            cwd=str(REPO),
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=OUTER_TIMEOUT_SECONDS,
        )


def main() -> int:
    server = FixtureServer(("127.0.0.1", 0))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        host, port = server.server_address
        base_url = f"http://{host}:{port}"
        start = time.monotonic()
        completed = run_driver(base_url)
        elapsed = time.monotonic() - start
        if completed.returncode != 0:
            raise AssertionError(
                f"R driver failed rc={completed.returncode}\n"
                f"stdout={completed.stdout!r}\nstderr={completed.stderr!r}"
            )
        if "R default HTTP loopback driver passed" not in completed.stdout:
            raise AssertionError(f"driver marker missing: {completed.stdout!r}")
        target_hits = [
            request for request in server.requests
            if request["path"].startswith("/target")
        ]
        if target_hits:
            raise AssertionError(f"redirect target was called: {target_hits}")
        redirects = [
            request for request in server.requests
            if request["path"].startswith("/redirect")
        ]
        if len(redirects) != 10:
            raise AssertionError(
                f"unexpected redirect count: {len(redirects)}"
            )
        stalls = [
            request for request in server.requests
            if request["path"].startswith("/stall")
        ]
        if len(stalls) != 9:
            raise AssertionError(f"unexpected stall count: {len(stalls)}")
        kelivela_requests = [
            request for request in server.requests
            if request["path"].endswith("/sandbox/v1/info")
            and request["path"].startswith("/success")
        ]
        if len(kelivela_requests) != 1:
            raise AssertionError(
                f"unexpected KELIVELA request count: {len(kelivela_requests)}"
            )
        headers = kelivela_requests[0]["headers"]
        if headers.get("authorization") != "Bearer token":
            raise AssertionError(f"KELIVELA auth header missing: {headers}")
        if headers.get("idempotency-key") != "key":
            raise AssertionError(f"KELIVELA idempotency header missing: {headers}")
        if elapsed >= OUTER_TIMEOUT_SECONDS:
            raise AssertionError(f"driver exceeded bound: {elapsed:.2f}s")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2.0)
    print(
        "R default HTTP integration tests passed "
        f"({len(server.requests)} requests, {elapsed:.2f}s)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
