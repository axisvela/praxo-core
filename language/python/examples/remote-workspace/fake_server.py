from __future__ import annotations

import base64
import json
import posixpath
import threading
import urllib.parse
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from client import CAPABILITIES, PROTOCOL_VERSION

TOKEN = "test-token"


def _now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


class Workspace:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.sessions: dict[str, dict] = {}
        self.files: dict[str, dict[str, dict]] = {}
        self.operations: dict[str, dict] = {}
        self.session_keys: dict[str, str] = {}
        self.operation_keys: dict[str, str] = {}
        self.session_seq = 0
        self.operation_seq = 0


class _BadRequest(Exception):
    pass


class Handler(BaseHTTPRequestHandler):
    server_version = "FakeWorkspace/0.1"

    def log_message(self, format, *args):
        return

    @property
    def workspace(self) -> Workspace:
        return self.server.workspace

    def do_GET(self):
        self._dispatch("GET")

    def do_POST(self):
        self._dispatch("POST")

    def do_PUT(self):
        self._dispatch("PUT")

    def do_DELETE(self):
        self._dispatch("DELETE")

    def _dispatch(self, method: str) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        parts = parsed.path.strip("/").split("/")
        query = urllib.parse.parse_qs(parsed.query)
        if parts[:2] != ["workspace", "v1"]:
            self._error(404, "NOT_FOUND", "unknown route")
            return
        if method == "GET" and parts == ["workspace", "v1", "info"]:
            self._send(200, {"protocolVersion": PROTOCOL_VERSION, "capabilities": list(CAPABILITIES)})
            return
        if not self._authorized():
            return
        try:
            self._route(method, parts, query)
        except _BadRequest as error:
            self._error(400, "INVALID_ARGUMENT", str(error))
        except ValueError:
            self._error(400, "INVALID_ARGUMENT", "invalid request body")

    def _route(self, method: str, parts: list[str], query: dict) -> None:
        if method == "POST" and parts == ["workspace", "v1", "sessions"]:
            return self._create_session()
        if len(parts) >= 4 and parts[2] == "sessions":
            session_id = parts[3]
            if len(parts) == 4 and method == "GET":
                return self._get_session(session_id)
            if len(parts) == 5:
                action = parts[4]
                if method == "POST" and action == "attach":
                    return self._attach_session(session_id)
                if method == "POST" and action == "close":
                    return self._close_session(session_id)
                if method == "POST" and action == "operations":
                    return self._submit_command(session_id)
                if action == "files":
                    return self._files(method, session_id, query)
                if action == "entries" and method == "GET":
                    return self._entries(session_id, query)
        if len(parts) >= 4 and parts[2] == "operations":
            operation_id = parts[3]
            if len(parts) == 4 and method == "GET":
                return self._get_operation(operation_id)
            if len(parts) == 5 and parts[4] == "cancel" and method == "POST":
                return self._cancel(operation_id)
        self._error(404, "NOT_FOUND", "unknown route")

    def _create_session(self) -> None:
        body = self._json()
        key = self._key(body)
        if not key:
            self._error(400, "INVALID_ARGUMENT", "idempotency key is required")
            return
        with self.workspace.lock:
            existing = self.workspace.session_keys.get(key)
            if existing:
                self._send(201, self.workspace.sessions[existing])
                return
            self.workspace.session_seq += 1
            session_id = f"ws-{self.workspace.session_seq}"
            session = {
                "id": session_id,
                "state": "ready",
                "createdAt": _now(),
                "expiresAt": _now(),
                "capabilities": body.get("capabilities") or ["files.read", "files.write", "commands.execute"],
                "limits": {"maxFileBytes": 4 << 20, "maxOutputBytes": 1 << 20, "commandTimeoutMs": 30000},
            }
            self.workspace.sessions[session_id] = session
            self.workspace.files[session_id] = {}
            self.workspace.session_keys[key] = session_id
            self._send(201, session)

    def _get_session(self, session_id: str) -> None:
        session = self.workspace.sessions.get(session_id)
        if not session:
            self._error(404, "NOT_FOUND", "session not found")
            return
        self._send(200, session)

    def _attach_session(self, session_id: str) -> None:
        session = self.workspace.sessions.get(session_id)
        if not session:
            self._error(404, "NOT_FOUND", "session not found")
            return
        if session["state"] != "ready":
            self._error(409, "CONFLICT", f"session is {session['state']}")
            return
        self._send(200, session)

    def _close_session(self, session_id: str) -> None:
        body = self._json()
        if not self._key(body):
            self._error(400, "INVALID_ARGUMENT", "idempotency key is required")
            return
        session = self.workspace.sessions.get(session_id)
        if not session:
            self._error(404, "NOT_FOUND", "session not found")
            return
        session["state"] = "closed"
        self.workspace.files.pop(session_id, None)
        self._send(200, session)

    def _submit_command(self, session_id: str) -> None:
        body = self._json()
        session = self.workspace.sessions.get(session_id)
        if not session:
            self._error(404, "NOT_FOUND", "session not found")
            return
        if session["state"] != "ready":
            self._error(409, "CONFLICT", f"session is {session['state']}")
            return
        if "commands.execute" not in session["capabilities"]:
            self._error(403, "PERMISSION_DENIED", "session lacks commands.execute")
            return
        argv = body.get("argv")
        if not isinstance(argv, list) or not argv or not all(isinstance(item, str) for item in argv):
            self._error(400, "INVALID_ARGUMENT", "argv is required")
            return
        key = self._key(body)
        if not key:
            self._error(400, "INVALID_ARGUMENT", "idempotency key is required")
            return
        with self.workspace.lock:
            existing = self.workspace.operation_keys.get(key)
            if existing:
                self._send(202, self.workspace.operations[existing])
                return
            self.workspace.operation_seq += 1
            operation_id = f"op-{self.workspace.operation_seq}"
            operation = {
                "id": operation_id,
                "sessionId": session_id,
                "kind": "command",
                "state": "succeeded",
                "revision": 2,
                "exitCode": 0,
                "stdout": " ".join(argv),
                "stderr": "",
                "createdAt": _now(),
                "updatedAt": _now(),
            }
            self.workspace.operations[operation_id] = operation
            self.workspace.operation_keys[key] = operation_id
            self._send(202, operation)

    def _get_operation(self, operation_id: str) -> None:
        operation = self.workspace.operations.get(operation_id)
        if not operation:
            self._error(404, "NOT_FOUND", "operation not found")
            return
        self._send(200, operation)

    def _cancel(self, operation_id: str) -> None:
        body = self._json()
        if not self._key(body):
            self._error(400, "INVALID_ARGUMENT", "idempotency key is required")
            return
        operation = self.workspace.operations.get(operation_id)
        if not operation:
            self._error(404, "NOT_FOUND", "operation not found")
            return
        if operation["state"] not in ("succeeded", "failed", "canceled", "outcome_unknown"):
            operation["state"] = "canceled"
            operation["revision"] += 1
        self._send(200, operation)

    def _files(self, method: str, session_id: str, query: dict) -> None:
        session = self.workspace.sessions.get(session_id)
        if not session:
            self._error(404, "NOT_FOUND", "session not found")
            return
        files = self.workspace.files.get(session_id)
        if files is None:
            self._error(409, "CONFLICT", f"session is {session['state']}")
            return
        raw_path = (query.get("path") or [""])[0]
        if method == "GET":
            path = _clean_path(raw_path, allow_root=False)
            item = files.get(path)
            if not item:
                self._error(404, "NOT_FOUND", "file not found")
                return
            self._send(200, _file_payload(path, item))
            return
        if method == "PUT":
            path = _clean_path(raw_path, allow_root=False)
            body = self._json()
            try:
                data = base64.b64decode(body.get("contentBase64", ""), validate=True)
            except ValueError:
                self._error(400, "INVALID_ARGUMENT", "contentBase64 is invalid")
                return
            current = files.get(path)
            expected = body.get("expectedVersion", "")
            if expected and (not current or str(current["version"]) != expected):
                self._error(409, "CONFLICT", "file version conflict")
                return
            version = (current["version"] if current else 0) + 1
            item = {"data": data, "version": version}
            files[path] = item
            self._send(200, _file_payload(path, item))
            return
        if method == "DELETE":
            path = _clean_path(raw_path, allow_root=False)
            recursive = (query.get("recursive") or ["false"])[0] == "true"
            if path in files:
                del files[path]
            else:
                prefix = path + "/"
                children = [name for name in files if name.startswith(prefix)]
                if not children:
                    self._error(404, "NOT_FOUND", "path not found")
                    return
                if not recursive:
                    self._error(409, "CONFLICT", "directory is not empty")
                    return
                for name in children:
                    del files[name]
            self._send(204)
            return
        self._error(405, "INVALID_ARGUMENT", "method not allowed")

    def _entries(self, session_id: str, query: dict) -> None:
        session = self.workspace.sessions.get(session_id)
        if not session:
            self._error(404, "NOT_FOUND", "session not found")
            return
        files = self.workspace.files.get(session_id)
        if files is None:
            self._error(409, "CONFLICT", f"session is {session['state']}")
            return
        root = _clean_path((query.get("path") or [""])[0], allow_root=True)
        prefix = root + "/" if root else ""
        seen: dict[str, dict] = {}
        for name, item in files.items():
            if root and not name.startswith(prefix):
                continue
            rest = name[len(prefix):] if root else name
            if not rest:
                continue
            parts = rest.split("/", 1)
            child = f"{root}/{parts[0]}" if root else parts[0]
            if len(parts) == 1:
                seen[child] = {
                    "path": child,
                    "name": parts[0],
                    "isDir": False,
                    "size": len(item["data"]),
                    "version": str(item["version"]),
                }
            else:
                seen[child] = {"path": child, "name": parts[0], "isDir": True, "size": 0}
        if root and not seen:
            self._error(404, "NOT_FOUND", "directory not found")
            return
        self._send(200, {"entries": sorted(seen.values(), key=lambda entry: entry["path"])})

    def _authorized(self) -> bool:
        if self.headers.get("Authorization") != "Bearer " + TOKEN:
            self._error(401, "UNAUTHENTICATED", "authentication failed")
            return False
        return True

    def _key(self, body: dict) -> str:
        return self.headers.get("Idempotency-Key") or body.get("idempotencyKey", "")

    def _json(self) -> dict:
        length = int(self.headers.get("Content-Length") or 0)
        if length == 0:
            return {}
        raw = self.rfile.read(length)
        try:
            value = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, ValueError) as error:
            raise ValueError("invalid json") from error
        if not isinstance(value, dict):
            raise _BadRequest("body must be a JSON object")
        return value

    def _send(self, status: int, payload: dict | None = None) -> None:
        body = b"" if payload is None else json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _error(self, status: int, code: str, message: str, operation_id: str = "") -> None:
        detail = {"code": code, "message": message}
        if operation_id:
            detail["operationId"] = operation_id
        self._send(status, {"error": detail})


def _clean_path(path: str, *, allow_root: bool) -> str:
    if not path:
        if allow_root:
            return ""
        raise _BadRequest("path is required")
    if path.startswith("/") or "\\" in path or "\x00" in path:
        raise _BadRequest("path must be relative POSIX")
    clean = posixpath.normpath(path)
    if clean == ".":
        if allow_root:
            return ""
        raise _BadRequest("path is required")
    if clean == ".." or clean.startswith("../"):
        raise _BadRequest("path escapes the session root")
    return clean


def _file_payload(path: str, item: dict) -> dict:
    data = item["data"]
    return {
        "path": path,
        "name": posixpath.basename(path),
        "size": len(data),
        "version": str(item["version"]),
        "contentBase64": base64.b64encode(data).decode("ascii"),
    }


def serve() -> ThreadingHTTPServer:
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.workspace = Workspace()
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    server.thread = thread
    return server
