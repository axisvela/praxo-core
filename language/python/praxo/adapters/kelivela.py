from __future__ import annotations

import ipaddress
import urllib.parse
import uuid
from dataclasses import dataclass
from typing import Any, Optional

try:
    from kelivela import (
        APIError,
        Client,
        Controls,
        CreateSandboxRequest,
        FileEntry,
        Operation,
        Sandbox,
        SubmitOperationRequest,
    )
except ImportError as exc:
    raise ImportError(
        "praxo.adapters.kelivela requires the kelivela-open Python SDK"
    ) from exc


@dataclass(frozen=True)
class Config:
    endpoint: str
    token: str
    template_id: str
    template_version: str
    ttl: float = 60.0
    capabilities: tuple[str, ...] = (
        "files.read",
        "files.write",
        "commands.execute",
    )
    requirements: Controls = Controls()
    cleanup: str = "destroy"
    timeout: float = 10.0
    poll_interval: float = 0.05

    def validate(self) -> None:
        parts = urllib.parse.urlsplit(self.endpoint)
        if parts.scheme not in ("https", "http"):
            raise ValueError("endpoint must use https or loopback http")
        if not parts.hostname:
            raise ValueError("endpoint host is required")
        if parts.username or parts.password:
            raise ValueError("endpoint must not embed credentials")
        if parts.query or parts.fragment:
            raise ValueError("endpoint must not include query or fragment")
        if parts.scheme == "http" and not _is_loopback(parts.hostname):
            raise ValueError("plain http is limited to loopback")
        if not self.token:
            raise ValueError("token is required")
        if not self.template_id or not self.template_version:
            raise ValueError("template id and version are required")
        if not 0 < self.ttl <= 86400:
            raise ValueError("ttl must be within (0, 86400]")
        if self.cleanup not in ("destroy", "detach"):
            raise ValueError("cleanup must be destroy or detach")
        if not self.capabilities:
            raise ValueError("at least one capability is required")

    def client(self) -> Client:
        return Client(self.endpoint, self.token, self.timeout)


class Session:
    def __init__(
        self,
        client: Client,
        sandbox: Sandbox,
        *,
        cleanup: str,
        poll_interval: float = 0.05,
    ) -> None:
        self.client = client
        self.sandbox = sandbox
        self.cleanup = cleanup
        self.poll_interval = poll_interval

    @property
    def id(self) -> str:
        return self.sandbox.id

    def read(self, path: str) -> bytes:
        data, _ = self.client.read_file(self.id, path)
        return data

    def write(self, path: str, data: bytes, expected_version: str = "") -> FileEntry:
        return self.client.write_file(self.id, path, data, expected_version)

    def list(self, path: str = "") -> list[FileEntry]:
        return self.client.list_entries(self.id, path)

    def delete(self, path: str, recursive: bool = False) -> None:
        self.client.delete_file(self.id, path, recursive)

    def execute(
        self,
        argv: list[str],
        cwd: str = "",
        timeout: float = 30.0,
        max_output_bytes: int = 1 << 20,
    ) -> Operation:
        if not argv:
            raise ValueError("argv is required")
        operation = self.client.submit_operation(
            self.id,
            uuid.uuid4().hex,
            SubmitOperationRequest(
                kind="command",
                argv=tuple(argv),
                dir=cwd,
                timeout_ms=int(timeout * 1000),
                max_output_bytes=max_output_bytes,
            ),
        )
        operation = self.client.wait_operation(
            operation.id, timeout + 5.0, self.poll_interval
        )
        if operation.state != "succeeded":
            code = operation.error.code if operation.error else "UNAVAILABLE"
            raise APIError(
                0,
                code,
                f"operation ended {operation.state}",
                operation_id=operation.id,
            )
        return operation

    def close(self, idempotency_key: str = "") -> Sandbox:
        if self.cleanup == "detach":
            return self.sandbox
        key = idempotency_key or uuid.uuid4().hex
        sandbox = self.client.close_sandbox(self.id, key)
        return self.client.wait_sandbox_closed(
            self.id, 30.0, self.poll_interval
        )

    def tools(self) -> list["RemoteTool"]:
        return [
            ReadTool(self),
            WriteTool(self),
            ListTool(self),
            DeleteTool(self),
            ExecuteTool(self),
        ]


def open_session(
    config: Config,
    idempotency_key: str,
    *,
    client: Optional[Client] = None,
) -> Session:
    config.validate()
    if not idempotency_key:
        raise ValueError("idempotency_key is required")
    if client is None:
        client = config.client()
    sandbox = client.create_sandbox(
        idempotency_key,
        CreateSandboxRequest(
            template_id=config.template_id,
            template_version=config.template_version,
            ttl_seconds=int(config.ttl),
            capabilities=config.capabilities,
            requirements=config.requirements,
        ),
    )
    sandbox = client.wait_sandbox(sandbox.id, 30.0, config.poll_interval)
    if sandbox.state != "ready":
        raise APIError(0, "UNAVAILABLE", f"sandbox is {sandbox.state}")
    return Session(
        client,
        sandbox,
        cleanup=config.cleanup,
        poll_interval=config.poll_interval,
    )


def attach_session(
    config: Config,
    sandbox_id: str,
    *,
    client: Optional[Client] = None,
) -> Session:
    config.validate()
    if client is None:
        client = config.client()
    sandbox = client.attach_sandbox(sandbox_id)
    return Session(
        client,
        sandbox,
        cleanup=config.cleanup,
        poll_interval=config.poll_interval,
    )


class RemoteTool:
    name = ""
    description = ""
    parameters: dict[str, Any] = {}

    def __init__(self, session: Session) -> None:
        self.session = session

    async def invoke(self, args: dict[str, Any]) -> Any:
        raise NotImplementedError

    def spec(self):
        from praxo.model import ToolSpec

        return ToolSpec(
            name=self.name,
            description=self.description,
            parameters=self.parameters,
            risk=getattr(self, "risk", None),
        )


class ReadTool(RemoteTool):
    name = "fs.read"
    description = "Read a UTF-8 file from the remote sandbox."
    parameters = {
        "type": "object",
        "required": ["path"],
        "properties": {"path": {"type": "string"}},
    }

    async def invoke(self, args):
        data = self.session.read(args["path"])
        return {
            "path": args["path"],
            "content": data.decode("utf-8", errors="replace"),
            "bytes": len(data),
        }


class WriteTool(RemoteTool):
    name = "fs.write"
    description = "Write a UTF-8 file in the remote sandbox."
    parameters = {
        "type": "object",
        "required": ["path", "content"],
        "properties": {
            "path": {"type": "string"},
            "content": {"type": "string"},
        },
    }
    risk = "write"

    async def invoke(self, args):
        entry = self.session.write(
            args["path"], args["content"].encode("utf-8")
        )
        return {"path": entry.path, "size": entry.size, "version": entry.version}


class ListTool(RemoteTool):
    name = "fs.list"
    description = "List files in a remote sandbox directory."
    parameters = {
        "type": "object",
        "properties": {"path": {"type": "string"}},
    }

    async def invoke(self, args):
        entries = self.session.list(args.get("path", ""))
        return {
            "entries": [
                {
                    "path": entry.path,
                    "name": entry.name,
                    "size": entry.size,
                    "isDir": entry.is_dir,
                }
                for entry in entries
            ]
        }


class DeleteTool(RemoteTool):
    name = "fs.delete"
    description = "Delete a file or directory in the remote sandbox."
    parameters = {
        "type": "object",
        "required": ["path"],
        "properties": {
            "path": {"type": "string"},
            "recursive": {"type": "boolean"},
        },
    }
    risk = "write"

    async def invoke(self, args):
        self.session.delete(args["path"], bool(args.get("recursive", False)))
        return {"path": args["path"], "status": "deleted"}


class ExecuteTool(RemoteTool):
    name = "fs.execute"
    description = "Execute a command in the remote sandbox."
    parameters = {
        "type": "object",
        "required": ["command"],
        "properties": {
            "command": {"type": "array", "items": {"type": "string"}},
            "cwd": {"type": "string"},
            "timeoutMs": {"type": "integer"},
        },
    }
    risk = "execute"

    async def invoke(self, args):
        operation = self.session.execute(
            list(args["command"]),
            str(args.get("cwd", "")),
            float(args.get("timeoutMs", 30000)) / 1000,
        )
        return {
            "exitCode": operation.exit_code,
            "stdout": operation.stdout,
            "stderr": operation.stderr,
        }


def _is_loopback(host: str) -> bool:
    if host.lower() == "localhost":
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


__all__ = [
    "APIError",
    "Config",
    "Session",
    "attach_session",
    "open_session",
]
