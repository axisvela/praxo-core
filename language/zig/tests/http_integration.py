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


REPO = Path(__file__).resolve().parents[3]
ROOT = REPO / "language" / "zig"
DRIVER = ROOT / "src" / "http_integration_driver.zig"
OUTER_TIMEOUT_SECONDS = 20.0


def find_zig() -> str:
    candidate = os.environ.get("ZIG")
    if candidate:
        return candidate
    found = shutil.which("zig")
    if found:
        return found
    fallback = Path(r"D:\dev\zig\zig-x86_64-windows-0.17.0\zig.exe")
    if fallback.exists():
        return str(fallback)
    raise RuntimeError("zig executable not found; set ZIG")


ZIG = find_zig()


class QuietHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, _format, *_args):
        return

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length else b""
        self._handle("POST", body)

    def do_DELETE(self):
        self._handle("DELETE", b"")

    def _handle(self, method: str, body: bytes) -> None:
        self.server.requests.append({
            "method": method,
            "path": self.path,
        })
        path = self.path.split("?", 1)[0]
        if path.startswith("/target"):
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/redirect/"):
            target = f"http://127.0.0.1:{self.server.server_port}/target"
            self._send(302, b"", "text/plain", {"Location": target})
            return
        if path.startswith("/slow/"):
            time.sleep(1.0)
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/empty/"):
            self._send(500, b"", "text/plain")
            return
        if not path.startswith("/ok/"):
            self._send(404, b"not found", "text/plain")
            return
        suffix = path[len("/ok"):]
        if suffix == "/chat/completions":
            try:
                payload = json.loads(body.decode("utf-8")) if body else {}
            except (UnicodeDecodeError, json.JSONDecodeError):
                payload = {}
            if payload.get("stream") is True:
                sse = (
                    'data: {"choices":[{"delta":{"content":"he"}}]}\n\n'
                    'data: {"choices":[{"delta":{"content":"llo"}}]}\n\n'
                    'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
                    'data: [DONE]\n\n'
                )
                self._send(200, sse.encode("utf-8"), "text/event-stream")
                return
            self._send_json({
                "choices": [{
                    "message": {"content": "hello"},
                    "finish_reason": "stop",
                }],
                "usage": {"prompt_tokens": 3, "completion_tokens": 2},
            })
            return
        if suffix == "/v1/messages":
            try:
                payload = json.loads(body.decode("utf-8")) if body else {}
            except (UnicodeDecodeError, json.JSONDecodeError):
                payload = {}
            if payload.get("stream") is True:
                events = [
                    {"type": "message_start",
                     "message": {"usage": {"input_tokens": 4}}},
                    {"type": "content_block_start", "index": 0,
                     "content_block": {"type": "text", "text": ""}},
                    {"type": "content_block_delta", "index": 0,
                     "delta": {"type": "text_delta", "text": "he"}},
                    {"type": "content_block_delta", "index": 0,
                     "delta": {"type": "text_delta", "text": "llo"}},
                    {"type": "message_delta",
                     "delta": {"stop_reason": "end_turn"},
                     "usage": {"output_tokens": 2}},
                    {"type": "message_stop"},
                ]
                sse = "\n\n".join(
                    "data: " + json.dumps(event, separators=(",", ":"))
                    for event in events
                ) + "\n\n"
                self._send(200, sse.encode("utf-8"), "text/event-stream")
                return
            self._send_json({
                "content": [{"type": "text", "text": "hello"}],
                "stop_reason": "end_turn",
                "usage": {"input_tokens": 3, "output_tokens": 2},
            })
            return
        if suffix == "/v1beta/models/test:generateContent":
            self._send_json({
                "candidates": [{
                    "content": {"parts": [{"text": "hello"}]},
                    "finishReason": "STOP",
                }],
                "usageMetadata": {
                    "promptTokenCount": 3,
                    "candidatesTokenCount": 2,
                },
            })
            return
        if suffix == "/v1beta/models/test:streamGenerateContent":
            sse = (
                'data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}\n\n'
                'data: {"candidates":[{"content":{"parts":[{"text":"llo"}]},'
                '"finishReason":"STOP"}],"usageMetadata":'
                '{"promptTokenCount":4,"candidatesTokenCount":2}}\n\n'
            )
            self._send(200, sse.encode("utf-8"), "text/event-stream")
            return
        if suffix == "/events":
            self._send(201, b"", "application/json")
            return
        if suffix in ("/v1/traces", "/v1/metrics"):
            self._send(204, b"", "application/json")
            return
        if suffix == "/mcp":
            if method == "DELETE":
                self._send(200, b"", "application/json")
                return
            try:
                message = json.loads(body.decode("utf-8")) if body else {}
            except (UnicodeDecodeError, json.JSONDecodeError):
                message = {}
            rpc = message.get("method", "")
            if rpc == "notifications/initialized":
                self._send(202, b"", "application/json",
                           {"mcp-session-id": "sess-1"})
                return
            if rpc == "tools/list":
                result = {"tools": [{
                    "name": "echo",
                    "description": "Echo",
                    "inputSchema": {"type": "object"},
                }]}
            elif rpc == "tools/call":
                result = {"content": [{"type": "text", "text": "ok"}]}
            else:
                result = {
                    "protocolVersion": "2025-03-26",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "zig-fixture", "version": "1"},
                }
            response = {"jsonrpc": "2.0", "result": result}
            if "id" in message:
                response["id"] = message["id"]
            self._send(200, json.dumps(response, separators=(",", ":")).encode("utf-8"),
                       "application/json", {"mcp-session-id": "sess-1"})
            return
        self._send(404, b"not found", "text/plain")

    def _send_json(self, value: dict) -> None:
        self._send(200, json.dumps(value, separators=(",", ":")).encode("utf-8"),
                   "application/json")

    def _send(self, status, body, content_type, headers=None):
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


def compile_driver(temp_dir: str) -> str:
    output = Path(temp_dir) / "driver"
    completed = subprocess.run(
        [
            ZIG,
            "build-exe",
            str(DRIVER),
            "-O",
            "ReleaseSafe",
            f"-femit-bin={output}",
        ],
        cwd=str(REPO),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=120,
    )
    if completed.returncode != 0:
        raise AssertionError(
            f"zig driver build failed rc={completed.returncode}\n"
            f"stdout={completed.stdout!r}\nstderr={completed.stderr!r}"
        )
    if os.name == "nt":
        executable = Path(temp_dir) / "driver.exe"
        shutil.copyfile(output, executable)
        return str(executable)
    return str(output)


def run_driver(driver: str, scenario: str, base_url: str, env: dict) -> tuple[subprocess.CompletedProcess[str], float]:
    start = time.monotonic()
    completed = subprocess.run(
        [driver, scenario, base_url],
        cwd=str(REPO),
        env=env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=OUTER_TIMEOUT_SECONDS,
    )
    return completed, time.monotonic() - start


def main() -> int:
    server = FixtureServer(("127.0.0.1", 0))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        host, port = server.server_address
        base_url = f"http://{host}:{port}"
        with tempfile.TemporaryDirectory(prefix="praxo-zig-http-") as temp_dir, \
                tempfile.TemporaryDirectory(prefix="praxo-zig-curlrc-") as curl_home:
            driver = compile_driver(temp_dir)
            (Path(curl_home) / "_curlrc").write_text("location\n", encoding="utf-8")
            env = os.environ.copy()
            env["CURL_HOME"] = curl_home
            env["HOME"] = curl_home
            env["USERPROFILE"] = curl_home

            scenarios = [
                ("provider_success", 10.0),
                ("provider_redirect", 10.0),
                ("provider_timeout", 5.0),
                ("event_success", 10.0),
                ("event_redirect", 10.0),
                ("event_timeout", 5.0),
                ("mcp_success", 10.0),
                ("mcp_redirect", 10.0),
                ("mcp_timeout", 5.0),
            ]
            for scenario, limit in scenarios:
                before = len(server.requests)
                completed, elapsed = run_driver(driver, scenario, base_url, env)
                expected = f"ok {scenario}"
                if completed.returncode != 0 or expected not in completed.stderr:
                    raise AssertionError(
                        f"{scenario} failed rc={completed.returncode} "
                        f"stdout={completed.stdout!r} stderr={completed.stderr!r}"
                    )
                if elapsed >= limit:
                    raise AssertionError(f"{scenario} exceeded bound: {elapsed:.2f}s")
                if scenario in ("provider_redirect", "event_redirect", "mcp_redirect"):
                    sent = server.requests[before:]
                    if not sent:
                        raise AssertionError(f"{scenario} sent no requests")
                    if any(not request["path"].startswith("/redirect/") for request in sent):
                        raise AssertionError(f"{scenario} unexpected requests: {sent}")
                if scenario in ("provider_timeout", "event_timeout", "mcp_timeout"):
                    sent = server.requests[before:]
                    if not any(request["path"].startswith("/slow/") for request in sent):
                        raise AssertionError(f"{scenario} did not reach slow endpoint")
                if scenario == "mcp_success":
                    if not any(
                        request["method"] == "DELETE" and request["path"] == "/ok/mcp"
                        for request in server.requests
                    ):
                        raise AssertionError("mcp close DELETE was not sent")
        if any(request["path"].startswith("/target") for request in server.requests):
            raise AssertionError("redirect target was called")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2.0)
    print("zig default HTTP loopback integration tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
