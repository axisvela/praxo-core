from __future__ import annotations

import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import time


REPO = Path(__file__).resolve().parents[3]
DRIVER = Path(__file__).resolve().parent / "http_integration.zig"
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
        try:
            message = json.loads(body.decode("utf-8")) if body else {}
        except (UnicodeDecodeError, json.JSONDecodeError):
            message = {}
        self.server.requests.append({"path": self.path, "body": message})
        path = self.path.split("?", 1)[0]
        if path.startswith("/redirect"):
            self._send(302, b"", "application/json", {"Location": "/target"})
            return
        if path.startswith("/target"):
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/timeout"):
            time.sleep(2.0)
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/accepted"):
            method = message.get("method", "")
            if method == "notifications/initialized":
                self._send(202, b"", "application/json")
                return
            if method == "tools/list":
                result = {
                    "tools": [{
                        "name": "echo",
                        "description": "Echo",
                        "inputSchema": {"type": "object"},
                    }],
                }
            elif method == "tools/call":
                result = {
                    "content": [{"type": "text", "text": "ok"}],
                }
            else:
                result = {
                    "protocolVersion": "2025-03-26",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "zig-fixture", "version": "1"},
                }
            self._send_json({
                "jsonrpc": "2.0",
                "id": message.get("id"),
                "result": result,
            })
            return
        self._send(404, b"not found", "text/plain")

    def _send_json(self, value: dict) -> None:
        self._send(
            200,
            json.dumps(value, separators=(",", ":")).encode("utf-8"),
            "application/json",
        )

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
            "--dep",
            "praxo",
            f"-Mroot={DRIVER}",
            f"-Mpraxo={REPO / 'language' / 'zig' / 'src' / 'praxo.zig'}",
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

            accepted, elapsed = run_driver(driver, "accepted", base_url, env)
            if accepted.returncode != 0 or "ok accepted" not in accepted.stderr:
                raise AssertionError(
                    f"accepted scenario failed rc={accepted.returncode} "
                    f"stdout={accepted.stdout!r} stderr={accepted.stderr!r}"
                )
            methods = [
                request["body"].get("method")
                for request in server.requests
                if request["path"].startswith("/accepted")
            ]
            if methods != [
                "initialize",
                "notifications/initialized",
                "tools/list",
                "tools/call",
            ]:
                raise AssertionError(f"unexpected MCP methods: {methods}")

            redirect_before = len(server.requests)
            redirect, _ = run_driver(driver, "redirect", base_url, env)
            if redirect.returncode != 0 or "ok redirect" not in redirect.stderr:
                raise AssertionError(
                    f"redirect scenario failed rc={redirect.returncode} "
                    f"stdout={redirect.stdout!r} stderr={redirect.stderr!r}"
                )
            redirect_requests = server.requests[redirect_before:]
            if len(redirect_requests) != 1:
                raise AssertionError(f"unexpected redirect requests: {redirect_requests}")
            if not redirect_requests[0]["path"].startswith("/redirect/mcp"):
                raise AssertionError(f"redirect source path mismatch: {redirect_requests}")
            if any(request["path"].startswith("/target") for request in server.requests):
                raise AssertionError("redirect target was called")

            timeout, timeout_elapsed = run_driver(driver, "timeout", base_url, env)
            if timeout.returncode != 0 or "ok timeout" not in timeout.stderr:
                raise AssertionError(
                    f"timeout scenario failed rc={timeout.returncode} "
                    f"stdout={timeout.stdout!r} stderr={timeout.stderr!r}"
                )
            if timeout_elapsed >= 5.0:
                raise AssertionError(f"timeout not bounded: {timeout_elapsed:.2f}s")
            if not any(
                request["path"].startswith("/timeout/mcp")
                for request in server.requests
            ):
                raise AssertionError("timeout fixture did not receive request")
            if elapsed >= OUTER_TIMEOUT_SECONDS:
                raise AssertionError(f"accepted scenario exceeded bound: {elapsed:.2f}s")
        if any(request["path"].startswith("/target") for request in server.requests):
            raise AssertionError("redirect target was called")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2.0)
    print("zig MCP HTTP loopback integration tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
