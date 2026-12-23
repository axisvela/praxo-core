from __future__ import annotations

import argparse
import json
import os
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

from fake_mcp_server import _call_tool, _list_tools


def _log(message: dict[str, Any]) -> None:
    path = os.environ.get("PRAXO_FAKE_MCP_LOG")
    if not path:
        return
    with open(path, "a", encoding="utf-8") as handle:
        handle.write(json.dumps(message, separators=(",", ":")) + "\n")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self) -> None:
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length else b"{}"
        message = json.loads(raw.decode("utf-8"))
        _log(
            {
                "transport": "http",
                "method": message.get("method"),
                "id": message.get("id"),
                "params": message.get("params"),
            }
        )
        method = message.get("method")
        request_id = message.get("id")
        if method == "initialize":
            self._json(
                200,
                {
                    "jsonrpc": "2.0",
                    "id": request_id,
                    "result": {
                        "protocolVersion": "2025-03-26",
                        "capabilities": {"tools": {}},
                        "serverInfo": {"name": "fake-mcp-http", "version": "1.0.0"},
                    },
                },
                {"Mcp-Session-Id": "sess-http-1"},
            )
        elif method and method.startswith("notifications/"):
            self.send_response(202)
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif method == "tools/list":
            self._json(
                200,
                {
                    "jsonrpc": "2.0",
                    "id": request_id,
                    "result": _list_tools("contract", message.get("params") or {}),
                },
                self._session_headers(),
            )
        elif method == "tools/call":
            self._json(
                200,
                {
                    "jsonrpc": "2.0",
                    "id": request_id,
                    "result": _call_tool(message.get("params") or {}),
                },
                self._session_headers(),
            )
        elif request_id is not None:
            self._json(
                200,
                {
                    "jsonrpc": "2.0",
                    "id": request_id,
                    "error": {"code": -32601, "message": "method not found"},
                },
                self._session_headers(),
            )
        else:
            self.send_response(202)
            self.send_header("Content-Length", "0")
            self.end_headers()

    def do_DELETE(self) -> None:
        _log({"transport": "http", "method": "DELETE", "path": self.path})
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()
        if self.server.exit_on_delete:  # type: ignore[attr-defined]
            threading.Thread(target=self.server.shutdown, daemon=True).start()

    def do_GET(self) -> None:
        _log({"transport": "http", "method": "GET", "path": self.path})
        self.send_response(405)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def _session_headers(self) -> dict[str, str]:
        return {
            "Mcp-Session-Id": "sess-http-1",
            "MCP-Protocol-Version": "2025-03-26",
        }

    def _json(
        self,
        status: int,
        body: dict[str, Any],
        headers: dict[str, str] | None = None,
    ) -> None:
        payload = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *args: object) -> None:
        pass


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--exit-on-delete", action="store_true")
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    server.exit_on_delete = args.exit_on_delete  # type: ignore[attr-defined]
    url = f"http://127.0.0.1:{server.server_port}/mcp"
    sys.stdout.write(json.dumps({"url": url}, separators=(",", ":")) + "\n")
    sys.stdout.flush()
    server.serve_forever()
    server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
