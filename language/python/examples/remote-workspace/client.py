from __future__ import annotations

import base64
import ipaddress
import json
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from dataclasses import dataclass
from typing import Optional

PROTOCOL_VERSION = "0.1.0"

CAPABILITIES = (
    "session.create",
    "session.attach",
    "session.close",
    "operations.get",
    "operations.cancel",
    "files.read",
    "files.write",
    "commands.execute",
)

TERMINAL_STATES = frozenset({"succeeded", "failed", "canceled", "outcome_unknown"})


class RemoteError(Exception):
    def __init__(self, code: str, message: str, *, operation_id: str = "") -> None:
        super().__init__(f"remote workspace: {code}: {message}")
        self.code = code
        self.message = message
        self.operation_id = operation_id


@dataclass(frozen=True)
class Config:
    endpoint: str
    session_mode: str = "create"
    session_id: str = ""
    template: str = ""
    ttl: float = 60.0
    cleanup: str = "destroy"
    files: str = "read-write"
    execute: bool = True
    network: str = "deny"
    command_timeout: float = 30.0
    max_output_bytes: int = 1 << 20

    def validate(self) -> None:
        parts = urllib.parse.urlsplit(self.endpoint)
        if parts.scheme not in ("https", "http"):
            raise RemoteError("INVALID_ARGUMENT", f"unsupported endpoint scheme {parts.scheme!r}")
        if not parts.hostname:
            raise RemoteError("INVALID_ARGUMENT", "endpoint host is required")
        if parts.username or parts.password:
            raise RemoteError("INVALID_ARGUMENT", "endpoint must not embed credentials")
        if parts.query or parts.fragment:
            raise RemoteError("INVALID_ARGUMENT", "endpoint must not include query or fragment")
        if parts.scheme == "http" and not _is_loopback(parts.hostname):
            raise RemoteError("INVALID_ARGUMENT", "plain http is limited to loopback")
        if self.session_mode not in ("create", "attach"):
            raise RemoteError("INVALID_ARGUMENT", f"unsupported session mode {self.session_mode!r}")
        if self.session_mode == "create" and self.session_id:
            raise RemoteError("INVALID_ARGUMENT", "create mode must not set a session id")
        if self.session_mode == "attach" and not self.session_id:
            raise RemoteError("INVALID_ARGUMENT", "attach mode requires a session id")
        if not 0 < self.ttl <= 86400:
            raise RemoteError("INVALID_ARGUMENT", "ttl must be within (0, 86400]")
        if self.cleanup not in ("destroy", "detach"):
            raise RemoteError("INVALID_ARGUMENT", f"unsupported cleanup {self.cleanup!r}")
        if self.session_mode == "create" and self.cleanup != "destroy":
            raise RemoteError("INVALID_ARGUMENT", "created sessions must be destroyed")
        if self.files not in ("read", "read-write"):
            raise RemoteError("INVALID_ARGUMENT", f"unsupported files mode {self.files!r}")
        if self.network != "deny":
            raise RemoteError("INVALID_ARGUMENT", "only network deny is supported")
        if not 0 < self.command_timeout <= 3600:
            raise RemoteError("INVALID_ARGUMENT", "command timeout must be within (0, 3600]")
        if not 0 < self.max_output_bytes <= 16 << 20:
            raise RemoteError("INVALID_ARGUMENT", "max output bytes is out of range")


@dataclass(frozen=True)
class Session:
    id: str
    state: str
    capabilities: tuple[str, ...]


@dataclass(frozen=True)
class FileEntry:
    path: str
    name: str
    size: int
    is_dir: bool
    version: str


@dataclass(frozen=True)
class Operation:
    id: str
    session_id: str
    state: str
    revision: int
    exit_code: Optional[int]
    stdout: str
    stderr: str
    error_code: Optional[str]


class _RefuseRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Client:
    def __init__(self, endpoint: str, token: str, timeout: float = 10.0) -> None:
        if not token:
            raise ValueError("token is required")
        self._base = endpoint.rstrip("/")
        self._token = token
        self._timeout = timeout
        self._opener = urllib.request.build_opener(_RefuseRedirect)

    def info(self) -> dict:
        return self._request("GET", "/info")

    def create_session(self, request: dict) -> Session:
        key = request.get("idempotencyKey", "")
        if not key:
            raise RemoteError("INVALID_ARGUMENT", "idempotency key is required")
        return _session(self._request("POST", "/sessions", body=request, key=key))

    def attach_session(self, session_id: str) -> Session:
        return _session(self._request("POST", f"/sessions/{_quote(session_id)}/attach"))

    def get_session(self, session_id: str) -> Session:
        return _session(self._request("GET", f"/sessions/{_quote(session_id)}"))

    def close_session(self, session_id: str, idempotency_key: str) -> Session:
        if not idempotency_key:
            raise RemoteError("INVALID_ARGUMENT", "idempotency key is required")
        return _session(self._request(
            "POST", f"/sessions/{_quote(session_id)}/close", key=idempotency_key
        ))

    def submit_command(self, session_id: str, request: dict) -> Operation:
        key = request.get("idempotencyKey", "")
        if not key:
            raise RemoteError("INVALID_ARGUMENT", "idempotency key is required")
        return _operation(self._request(
            "POST", f"/sessions/{_quote(session_id)}/operations", body=request, key=key
        ))

    def get_operation(self, operation_id: str) -> Operation:
        return _operation(self._request("GET", f"/operations/{_quote(operation_id)}"))

    def cancel(self, operation_id: str, idempotency_key: str) -> Operation:
        if not idempotency_key:
            raise RemoteError("INVALID_ARGUMENT", "idempotency key is required")
        return _operation(self._request(
            "POST", f"/operations/{_quote(operation_id)}/cancel", key=idempotency_key
        ))

    def read_file(self, session_id: str, path: str) -> tuple[bytes, FileEntry]:
        payload = self._request(
            "GET", f"/sessions/{_quote(session_id)}/files", query={"path": path}
        )
        data = base64.b64decode(payload.get("contentBase64", ""))
        return data, _file_entry(payload)

    def write_file(
        self, session_id: str, path: str, data: bytes, expected_version: str = ""
    ) -> FileEntry:
        body = {"contentBase64": base64.b64encode(data).decode("ascii")}
        if expected_version:
            body["expectedVersion"] = expected_version
        payload = self._request(
            "PUT", f"/sessions/{_quote(session_id)}/files", query={"path": path}, body=body
        )
        return _file_entry(payload)

    def delete_file(self, session_id: str, path: str, recursive: bool = False) -> None:
        query = {"path": path}
        if recursive:
            query["recursive"] = "true"
        self._request("DELETE", f"/sessions/{_quote(session_id)}/files", query=query)

    def list_entries(self, session_id: str, path: str = "") -> list[FileEntry]:
        payload = self._request(
            "GET", f"/sessions/{_quote(session_id)}/entries", query={"path": path}
        )
        return [_file_entry(item) for item in payload.get("entries", [])]

    def open(self, config: Config, idempotency_key: str = "") -> "RemoteSession":
        config.validate()
        if config.session_mode == "attach":
            return RemoteSession(self, self.attach_session(config.session_id).id)
        if not idempotency_key:
            raise RemoteError("INVALID_ARGUMENT", "idempotency key is required for create mode")
        capabilities = ["files.read"]
        if config.files == "read-write":
            capabilities.append("files.write")
        if config.execute:
            capabilities.append("commands.execute")
        request = {
            "idempotencyKey": idempotency_key,
            "ttlMs": int(config.ttl * 1000),
            "capabilities": capabilities,
        }
        if config.template:
            request["template"] = config.template
        return RemoteSession(self, self.create_session(request).id)

    def _request(
        self,
        method: str,
        path: str,
        *,
        query: Optional[dict] = None,
        body: Optional[dict] = None,
        key: str = "",
    ) -> dict:
        url = self._base + "/workspace/v1" + path
        if query:
            url += "?" + urllib.parse.urlencode(query)
        data = None if body is None else json.dumps(body).encode("utf-8")
        request = urllib.request.Request(url, data=data, method=method)
        request.add_header("Authorization", "Bearer " + self._token)
        if key:
            request.add_header("Idempotency-Key", key)
        if data is not None:
            request.add_header("Content-Type", "application/json")
        try:
            with self._opener.open(request, timeout=self._timeout) as response:
                payload = response.read()
        except urllib.error.HTTPError as error:
            raise _http_error(error) from None
        except OSError as error:
            raise RemoteError("UNAVAILABLE", str(error)) from None
        if not payload:
            return {}
        return json.loads(payload.decode("utf-8"))


class RemoteSession:
    def __init__(self, client: Client, session_id: str) -> None:
        self._client = client
        self.id = session_id

    def read(self, path: str) -> tuple[bytes, FileEntry]:
        return self._client.read_file(self.id, path)

    def write(self, path: str, data: bytes, expected_version: str = "") -> FileEntry:
        return self._client.write_file(self.id, path, data, expected_version)

    def entries(self, path: str = "") -> list[FileEntry]:
        return self._client.list_entries(self.id, path)

    def delete(self, path: str, recursive: bool = False) -> None:
        self._client.delete_file(self.id, path, recursive)

    def run(
        self,
        argv: list[str],
        cwd: str = "",
        timeout: float = 30.0,
        max_output_bytes: int = 1 << 20,
        poll: float = 0.01,
    ) -> Operation:
        if not argv:
            raise RemoteError("INVALID_ARGUMENT", "argv is required")
        request = {
            "idempotencyKey": uuid.uuid4().hex,
            "argv": list(argv),
            "timeoutMs": int(timeout * 1000),
            "maxOutputBytes": max_output_bytes,
        }
        if cwd:
            request["dir"] = cwd
        operation = self._client.submit_command(self.id, request)
        deadline = time.monotonic() + timeout + 5.0
        while operation.state not in TERMINAL_STATES:
            if time.monotonic() > deadline:
                try:
                    self._client.cancel(operation.id, uuid.uuid4().hex)
                except RemoteError:
                    pass
                raise RemoteError(
                    "OUTCOME_UNKNOWN",
                    "command did not reach a terminal state",
                    operation_id=operation.id,
                )
            time.sleep(poll)
            operation = self._client.get_operation(operation.id)
        if operation.state != "succeeded":
            raise RemoteError(
                operation.error_code or "UNAVAILABLE",
                f"operation ended {operation.state}",
                operation_id=operation.id,
            )
        return operation

    def close(self, idempotency_key: str) -> Session:
        return self._client.close_session(self.id, idempotency_key)


def _is_loopback(host: str) -> bool:
    if host.lower() == "localhost":
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def _quote(value: str) -> str:
    return urllib.parse.quote(value, safe="")


def _session(payload: dict) -> Session:
    return Session(
        id=str(payload.get("id", "")),
        state=payload.get("state", ""),
        capabilities=tuple(payload.get("capabilities") or ()),
    )


def _operation(payload: dict) -> Operation:
    error = payload.get("error") or {}
    return Operation(
        id=str(payload.get("id", "")),
        session_id=payload.get("sessionId", ""),
        state=payload.get("state", ""),
        revision=int(payload.get("revision", 0)),
        exit_code=payload.get("exitCode"),
        stdout=payload.get("stdout", ""),
        stderr=payload.get("stderr", ""),
        error_code=error.get("code"),
    )


def _file_entry(payload: dict) -> FileEntry:
    return FileEntry(
        path=payload.get("path", ""),
        name=payload.get("name", ""),
        size=int(payload.get("size", 0)),
        is_dir=bool(payload.get("isDir", False)),
        version=payload.get("version", ""),
    )


_HTTP_CODES = {
    400: "INVALID_ARGUMENT",
    401: "UNAUTHENTICATED",
    403: "PERMISSION_DENIED",
    404: "NOT_FOUND",
    409: "CONFLICT",
    422: "CAPABILITY_UNSUPPORTED",
    429: "RESOURCE_EXHAUSTED",
    503: "UNAVAILABLE",
    504: "DEADLINE_EXCEEDED",
}


def _http_error(error: urllib.error.HTTPError) -> RemoteError:
    try:
        payload = json.loads(error.read().decode("utf-8"))
    except (OSError, ValueError):
        payload = None
    finally:
        error.close()
    if isinstance(payload, dict) and isinstance(payload.get("error"), dict):
        detail = payload["error"]
        return RemoteError(
            detail.get("code") or _HTTP_CODES.get(error.code, "UNAVAILABLE"),
            detail.get("message", ""),
            operation_id=detail.get("operationId", ""),
        )
    return RemoteError(
        _HTTP_CODES.get(error.code, "UNAVAILABLE"), f"unexpected status {error.code}"
    )
