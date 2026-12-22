from __future__ import annotations

import contextlib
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
DRIVER = Path(__file__).resolve().parent / "http_integration.lua"
OUTER_TIMEOUT_SECONDS = 5.0


def find_lua() -> str:
    candidate = os.environ.get("LUA")
    if candidate:
        return candidate
    for name in ("lua5.4", "lua54", "lua"):
        found = shutil.which(name)
        if found:
            return found
    fallback = Path(r"D:\dev\lua\bin\lua.exe")
    if fallback.exists():
        return str(fallback)
    raise RuntimeError("Lua 5.4 executable not found; set LUA")


LUA = find_lua()


class QuietHandler(http.server.BaseHTTPRequestHandler):
    server_version = "PraxoHttpFixture/1.0"

    def log_message(self, _format, *_args):
        return

    def _record(self, body: bytes) -> None:
        self.server.requests.append({
            "method": self.command,
            "path": self.path,
            "headers": {key.lower(): value for key, value in self.headers.items()},
            "body": body.decode("utf-8", errors="replace"),
        })

    def do_GET(self):
        self._dispatch()

    def do_POST(self):
        self._dispatch()

    def do_PUT(self):
        self._dispatch()

    def _dispatch(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length else b""
        self._record(body)
        if self.path.startswith("/echo"):
            response = b"created-response"
            self.send_response(201)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)
            return
        if self.path.startswith("/fail"):
            response = b"server error"
            self.send_response(500)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)
            return
        if self.path.startswith("/slow-body"):
            try:
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", "100")
                self.end_headers()
                self.wfile.write(b"partial")
                self.wfile.flush()
                self.server.stop_event.wait(5.0)
                self.wfile.write(b"x" * 93)
                self.wfile.flush()
            except OSError:
                return
            return
        if self.path.startswith("/redirect"):
            self.send_response(302)
            self.send_header(
                "Location", f"http://{self.headers.get('Host')}/target"
            )
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path.startswith("/target"):
            self.server.target_hits += 1
            response = b"redirected"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)
            return
        self.send_error(404)


class FixtureServer(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address):
        super().__init__(address, QuietHandler)
        self.requests = []
        self.target_hits = 0
        self.stop_event = threading.Event()


@contextlib.contextmanager
def loopback_server():
    server = FixtureServer(("127.0.0.1", 0))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        host, port = server.server_address
        yield server, f"http://{host}:{port}"
    finally:
        server.stop_event.set()
        server.shutdown()
        server.server_close()
        thread.join(timeout=2.0)


def run_driver(temp_dir: str, spec: dict, env: dict | None = None,
               timeout: float = OUTER_TIMEOUT_SECONDS) -> tuple[dict, float]:
    request_path = Path(temp_dir) / "request.json"
    request_path.write_text(json.dumps(spec), encoding="utf-8")
    child_env = os.environ.copy()
    if env:
        child_env.update(env)
    start = time.monotonic()
    completed = subprocess.run(
        [LUA, str(DRIVER), str(temp_dir), str(request_path)],
        cwd=str(REPO),
        env=child_env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    elapsed = time.monotonic() - start
    if completed.returncode != 0:
        raise AssertionError(
            f"driver failed rc={completed.returncode} stdout={completed.stdout!r} "
            f"stderr={completed.stderr!r}")
    lines = [line for line in completed.stdout.splitlines() if line.strip()]
    if not lines:
        raise AssertionError("driver produced no result")
    result = json.loads(lines[-1])
    return result, elapsed


def check_clean_temp_dir(temp_dir: str, result: dict) -> None:
    if result.get("leftovers"):
        raise AssertionError(f"leftover temporary files: {result['leftovers']}")
    leftovers = list(Path(temp_dir).glob("praxo-http-*"))
    if leftovers:
        raise AssertionError(f"leftover files in temp dir: {leftovers}")


def check_common_cleanup(result: dict) -> None:
    if result.get("call_ok") is not True:
        raise AssertionError(f"http.request raised: {result.get('error')}")
    if not result.get("temp_paths"):
        raise AssertionError("driver did not allocate temporary files")


def write_fake_curl(directory: Path) -> None:
    fake_py = directory / "fake_curl.py"
    fake_py.write_text(
        "import json, os, sys\n"
        "args = sys.argv[1:]\n"
        "info = {\"args\": args}\n"
        "if \"-K\" in args:\n"
        "    path = args[args.index(\"-K\") + 1]\n"
        "    try:\n"
        "        with open(path, \"r\", encoding=\"utf-8\") as handle:\n"
        "            info[\"config\"] = handle.read()\n"
        "    except OSError as error:\n"
        "        info[\"config_error\"] = str(error)\n"
        "with open(os.environ[\"PRAXO_FAKE_CURL_LOG\"], \"w\", encoding=\"utf-8\") as handle:\n"
        "    json.dump(info, handle)\n"
        "if os.environ.get(\"PRAXO_FAKE_CURL_EXIT\"):\n"
        "    sys.exit(int(os.environ[\"PRAXO_FAKE_CURL_EXIT\"]))\n"
        "sys.stdout.write(os.environ.get(\"PRAXO_FAKE_CURL_BODY\", \"fake-body\"))\n",
        encoding="utf-8",
    )
    if os.name == "nt":
        launcher = directory / "curl.cmd"
        launcher.write_text(
            f'@echo off\r\n"{sys.executable}" "{fake_py}" %*\r\n',
            encoding="utf-8",
        )
    else:
        launcher = directory / "curl"
        launcher.write_text(
            f'#!/bin/sh\nexec "{sys.executable}" "{fake_py}" "$@"\n',
            encoding="utf-8",
        )
        launcher.chmod(0o755)


def fake_env(fake_dir: Path, log_path: Path, **extra: str) -> dict:
    env = {
        "PATH": str(fake_dir) + os.pathsep + os.environ.get("PATH", ""),
        "PRAXO_FAKE_CURL_LOG": str(log_path),
    }
    env.update(extra)
    return env


def test_real_curl_roundtrip() -> None:
    with loopback_server() as (server, base_url), \
            tempfile.TemporaryDirectory(prefix="praxo-http-") as temp_dir:
        result, elapsed = run_driver(temp_dir, {
            "url": base_url + "/echo",
            "headers": [["X-Test", "value"], ["Authorization", "Bearer fake"]],
            "body": "payload",
            "capture_status": True,
            "connect_timeout": 2,
            "max_time": 2,
        })
        check_common_cleanup(result)
        if not result.get("ok") or result.get("status") != 201:
            raise AssertionError(f"unexpected real curl result: {result}")
        if result.get("body") != "created-response":
            raise AssertionError(f"unexpected response body: {result}")
        check_clean_temp_dir(temp_dir, result)
        request = server.requests[-1]
        if request["method"] != "POST" or request["path"] != "/echo":
            raise AssertionError(f"unexpected request line: {request}")
        if request["body"] != "payload":
            raise AssertionError(f"unexpected request body: {request}")
        if request["headers"].get("x-test") != "value":
            raise AssertionError(f"missing custom header: {request['headers']}")
        if request["headers"].get("authorization") != "Bearer fake":
            raise AssertionError(f"missing auth header: {request['headers']}")
        if elapsed >= OUTER_TIMEOUT_SECONDS:
            raise AssertionError(f"roundtrip exceeded outer bound: {elapsed}")
    print("lua http integration test: real curl loopback roundtrip")


def test_real_curl_failure_cleanup() -> None:
    with loopback_server() as (server, base_url), \
            tempfile.TemporaryDirectory(prefix="praxo-http-") as temp_dir:
        result, _ = run_driver(temp_dir, {
            "url": base_url + "/fail",
            "body": "payload",
            "fail": True,
            "connect_timeout": 2,
            "max_time": 2,
        })
        check_common_cleanup(result)
        if result.get("ok") is not False:
            raise AssertionError(f"HTTP 500 with fail=true succeeded: {result}")
        check_clean_temp_dir(temp_dir, result)
        if len(server.requests) != 1 or not server.requests[0]["path"].startswith("/fail"):
            raise AssertionError(f"fixture did not receive request: {server.requests}")
    print("lua http integration test: real curl failure cleanup")


def test_real_curl_total_timeout() -> None:
    with loopback_server() as (server, base_url), \
            tempfile.TemporaryDirectory(prefix="praxo-http-") as temp_dir:
        result, elapsed = run_driver(temp_dir, {
            "url": base_url + "/slow-body",
            "connect_timeout": 0.3,
            "max_time": 0.3,
        })
        check_common_cleanup(result)
        if result.get("ok") is not False:
            raise AssertionError(f"slow response succeeded: {result}")
        if not isinstance(result.get("body"), str):
            raise AssertionError(f"slow response body not a string: {result}")
        check_clean_temp_dir(temp_dir, result)
        if elapsed >= 3.0:
            raise AssertionError(f"max_time did not bound the request: {elapsed}s")
        if not server.requests:
            raise AssertionError("slow fixture did not receive the request")
    print(f"lua http integration test: real curl max_time bounded ({elapsed:.2f}s)")


def test_real_curl_ignores_curlrc_redirect() -> None:
    with loopback_server() as (server, base_url), \
            tempfile.TemporaryDirectory(prefix="praxo-curlrc-") as curl_home, \
            tempfile.TemporaryDirectory(prefix="praxo-http-") as temp_dir:
        (Path(curl_home) / "_curlrc").write_text(
            "location\n", encoding="utf-8"
        )
        result, elapsed = run_driver(temp_dir, {
            "url": base_url + "/redirect",
            "capture_status": True,
            "connect_timeout": 2,
            "max_time": 2,
        }, env={
            "CURL_HOME": curl_home,
            "HOME": curl_home,
            "USERPROFILE": curl_home,
        })
        check_common_cleanup(result)
        check_clean_temp_dir(temp_dir, result)
        if result.get("status") != 302:
            raise AssertionError(f"unexpected redirect status: {result}")
        if server.target_hits != 0:
            raise AssertionError("curl startup config redirect was followed")
        if elapsed >= OUTER_TIMEOUT_SECONDS:
            raise AssertionError(f"redirect probe exceeded bound: {elapsed}s")
    print("lua http integration test: curl startup config ignored")


def test_injected_fake_curl_flags() -> None:
    with tempfile.TemporaryDirectory(prefix="praxo-fake-curl-") as fake_dir_text, \
            tempfile.TemporaryDirectory(prefix="praxo-http-") as temp_dir:
        fake_dir = Path(fake_dir_text)
        log_path = fake_dir / "args.json"
        write_fake_curl(fake_dir)
        result, _ = run_driver(temp_dir, {
            "url": "http://127.0.0.1:9/fake",
            "body": "payload",
            "stream": True,
            "fail": True,
            "max_bytes": 1234,
            "connect_timeout": 0.5,
            "max_time": 1.25,
        }, env=fake_env(fake_dir, log_path, PRAXO_FAKE_CURL_BODY="fake-body"))
        check_common_cleanup(result)
        if result.get("ok") is not True or result.get("body") != "fake-body":
            raise AssertionError(f"fake curl result mismatch: {result}")
        check_clean_temp_dir(temp_dir, result)
        info = json.loads(log_path.read_text(encoding="utf-8"))
        args = info["args"]
        if not args or args[0] != "-q":
            raise AssertionError(f"curl startup config was not disabled: {args}")
        expected_pairs = [
            ("--connect-timeout", "0.5"),
            ("--max-time", "1.25"),
            ("--max-filesize", "1234"),
        ]
        for flag, value in expected_pairs:
            if flag not in args or args[args.index(flag) + 1] != value:
                raise AssertionError(f"missing curl args {flag} {value}: {args}")
        for flag in ("-N", "-f", "-K"):
            if flag not in args:
                raise AssertionError(f"missing curl flag {flag}: {args}")
        config = info.get("config", "")
        if "url = \"http://127.0.0.1:9/fake\"" not in config:
            raise AssertionError(f"fake curl did not see config: {config!r}")
        if "data-binary = \"@" not in config:
            raise AssertionError(f"fake curl did not see body config: {config!r}")
    print("lua http integration test: injected fake curl receives timeout flags")


def test_injected_fake_curl_failure_cleanup() -> None:
    with tempfile.TemporaryDirectory(prefix="praxo-fake-curl-") as fake_dir_text, \
            tempfile.TemporaryDirectory(prefix="praxo-http-") as temp_dir:
        fake_dir = Path(fake_dir_text)
        log_path = fake_dir / "args.json"
        write_fake_curl(fake_dir)
        result, _ = run_driver(temp_dir, {
            "url": "http://127.0.0.1:9/fake",
            "body": "payload",
            "connect_timeout": 0.5,
            "max_time": 1.25,
        }, env=fake_env(fake_dir, log_path, PRAXO_FAKE_CURL_EXIT="7"))
        check_common_cleanup(result)
        if result.get("ok") is not False or result.get("body") != "":
            raise AssertionError(f"fake curl failure result mismatch: {result}")
        check_clean_temp_dir(temp_dir, result)
        info = json.loads(log_path.read_text(encoding="utf-8"))
        if "--connect-timeout" not in info["args"] or "--max-time" not in info["args"]:
            raise AssertionError(f"fake curl failure missing timeouts: {info['args']}")
    print("lua http integration test: injected fake curl failure cleanup")


def main() -> int:
    print(f"lua http integration lua: {LUA}")
    tests = [
        test_real_curl_roundtrip,
        test_real_curl_failure_cleanup,
        test_real_curl_total_timeout,
        test_real_curl_ignores_curlrc_redirect,
        test_injected_fake_curl_flags,
        test_injected_fake_curl_failure_cleanup,
    ]
    for test in tests:
        test()
    print("lua http integration tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
