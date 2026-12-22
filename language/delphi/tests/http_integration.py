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


ROOT = Path(__file__).resolve().parents[1]
DRIVER = Path(__file__).resolve().parent / "http_integration.lpr"
OUTER_TIMEOUT_SECONDS = 20.0


def find_fpc() -> str:
    candidate = os.environ.get("FPC")
    if candidate:
        return candidate
    found = shutil.which("fpc")
    if found:
        return found
    fallback = Path(r"D:\dev\fpc\bin\i386-Win32\fpc.exe")
    if fallback.exists():
        return str(fallback)
    raise RuntimeError("Free Pascal compiler not found; set FPC")


FPC = find_fpc()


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
        path = self.path.split("?", 1)[0].rstrip("/") or "/"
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
                    "serverInfo": {"name": "delphi-fixture", "version": "1"},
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
    completed = subprocess.run(
        [
            FPC,
            "-Mobjfpc",
            "-Scghi",
            "-O2",
            "-Fusrc",
            "-Futests",
            f"-FE{temp_dir}",
            str(DRIVER),
        ],
        cwd=str(ROOT),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=120,
    )
    if completed.returncode != 0:
        raise AssertionError(
            f"delphi driver build failed rc={completed.returncode}\n"
            f"stdout={completed.stdout!r}\nstderr={completed.stderr!r}"
        )
    executable = Path(temp_dir) / ("http_integration.exe" if os.name == "nt" else "http_integration")
    if not executable.is_file():
        raise AssertionError(f"delphi driver executable missing: {executable}")
    return str(executable)


def run_driver(driver: str, scenario: str, base: str) -> tuple[subprocess.CompletedProcess[str], float]:
    start = time.monotonic()
    completed = subprocess.run(
        [driver, scenario, base],
        cwd=str(ROOT),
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
        base = f"http://{host}:{port}"
        with tempfile.TemporaryDirectory(prefix="praxo-delphi-http-",
                                          ignore_cleanup_errors=True) as temp_dir:
            driver = compile_driver(temp_dir)

            success, _ = run_driver(driver, "success", base)
            if success.returncode != 0 or "ok success" not in success.stdout:
                raise AssertionError(
                    f"success scenario failed rc={success.returncode} "
                    f"stdout={success.stdout!r} stderr={success.stderr!r} "
                    f"requests={server.requests!r}"
                )
            if not any(
                request["method"] == "DELETE" and request["path"] == "/ok/mcp"
                for request in server.requests
            ):
                raise AssertionError("mcp close DELETE was not sent")

            before = len(server.requests)
            redirect, _ = run_driver(driver, "redirect", base)
            if redirect.returncode != 0 or "ok redirect" not in redirect.stdout:
                raise AssertionError(
                    f"redirect scenario failed rc={redirect.returncode} "
                    f"stdout={redirect.stdout!r} stderr={redirect.stderr!r}"
                )
            redirect_requests = server.requests[before:]
            if not redirect_requests:
                raise AssertionError("redirect scenario sent no requests")
            if any(request["path"].startswith("/target") for request in server.requests):
                raise AssertionError("redirect target was called")

            before = len(server.requests)
            timeout, elapsed = run_driver(driver, "timeout", base)
            if timeout.returncode != 0 or "ok timeout" not in timeout.stdout:
                raise AssertionError(
                    f"timeout scenario failed rc={timeout.returncode} "
                    f"stdout={timeout.stdout!r} stderr={timeout.stderr!r}"
                )
            if elapsed >= 10.0:
                raise AssertionError(f"timeout scenario not bounded: {elapsed:.2f}s")
            if not any(request["path"].startswith("/slow/") for request in server.requests[before:]):
                raise AssertionError("timeout scenario did not reach slow endpoint")

            empty, _ = run_driver(driver, "empty", base)
            if empty.returncode != 0 or "ok empty" not in empty.stdout:
                raise AssertionError(
                    f"empty scenario failed rc={empty.returncode} "
                    f"stdout={empty.stdout!r} stderr={empty.stderr!r}"
                )
        if any(request["path"].startswith("/target") for request in server.requests):
            raise AssertionError("redirect target was called")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2.0)
    print("delphi default HTTP loopback integration tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
