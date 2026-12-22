from __future__ import annotations

import http.server
import json
from pathlib import Path
import socketserver
import sys
import threading
import time


PORT_FILE = Path(sys.argv[1])
LOG_FILE = Path(sys.argv[2])
LOG_LOCK = threading.Lock()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, _format, *_args):
        return

    def do_GET(self):
        self._dispatch()

    def do_POST(self):
        self._dispatch()

    def do_DELETE(self):
        self._dispatch()

    def _dispatch(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length else b""
        with LOG_LOCK:
            with LOG_FILE.open("a", encoding="utf-8") as handle:
                handle.write(json.dumps({"method": self.command, "path": self.path}) + "\n")
        path = self.path.split("?", 1)[0]
        if path.startswith("/redirect"):
            self._send(302, b"", "application/json", {"Location": "/target"})
            return
        if path.startswith("/target"):
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/fail"):
            self._send(500, b"x" * 70000, "application/json")
            return
        if path.startswith("/stall"):
            time.sleep(2.0)
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/accepted"):
            self._send(201, b"{}", "application/json")
            return
        if path.endswith("/chat/completions"):
            payload = json.dumps({
                "choices": [{
                    "message": {"role": "assistant", "content": "hello"},
                    "finish_reason": "stop",
                }],
                "usage": {"prompt_tokens": 2, "completion_tokens": 3},
            }).encode("utf-8")
            self._send(200, payload, "application/json")
            return
        self._send(200, b"{}", "application/json")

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


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = str(host)
        self.server_port = port


server = Server(("127.0.0.1", 0), Handler)
PORT_FILE.write_text(str(server.server_address[1]), encoding="utf-8")
try:
    server.serve_forever()
finally:
    server.server_close()
