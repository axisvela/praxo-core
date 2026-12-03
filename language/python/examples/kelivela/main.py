from __future__ import annotations

import asyncio
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(__file__))))
sdk_path = os.environ.get("KELIVELA_OPEN_SDK_PATH")
if sdk_path:
    sys.path.insert(0, sdk_path)

import kelivela
from praxo.adapters import kelivela as adapter


class FakeClient:
    def __init__(self) -> None:
        self.files: dict[str, bytes] = {}
        self.closed = False

    def create_sandbox(self, key, request):
        return kelivela.Sandbox(id="sbx-demo", state="creating")

    def wait_sandbox(self, sandbox_id, timeout, poll_interval=0.05):
        return kelivela.Sandbox(id=sandbox_id, state="ready")

    def attach_sandbox(self, sandbox_id):
        return kelivela.Sandbox(id=sandbox_id, state="ready")

    def read_file(self, sandbox_id, path):
        data = self.files[path]
        return data, kelivela.FileEntry(path=path, name=path, size=len(data))

    def write_file(self, sandbox_id, path, data, expected_version=""):
        self.files[path] = data
        return kelivela.FileEntry(
            path=path, name=path, size=len(data), version="1"
        )

    def list_entries(self, sandbox_id, path=""):
        return [
            kelivela.FileEntry(path=name, name=name, size=len(data))
            for name, data in self.files.items()
            if name.startswith(path)
        ]

    def delete_file(self, sandbox_id, path, recursive=False):
        if recursive:
            for name in list(self.files):
                if name.startswith(path):
                    del self.files[name]
        else:
            del self.files[path]

    def submit_operation(self, sandbox_id, key, request):
        return kelivela.Operation(
            id="op-demo", sandbox_id=sandbox_id, kind="command", state="queued"
        )

    def wait_operation(self, operation_id, timeout, poll_interval=0.05):
        return kelivela.Operation(
            id=operation_id,
            sandbox_id="sbx-demo",
            kind="command",
            state="succeeded",
            exit_code=0,
            stdout="ok\n",
        )

    def close_sandbox(self, sandbox_id, key):
        self.closed = True
        return kelivela.Sandbox(id=sandbox_id, state="closed")

    def wait_sandbox_closed(self, sandbox_id, timeout, poll_interval=0.05):
        return kelivela.Sandbox(id=sandbox_id, state="closed")


async def main() -> None:
    client = FakeClient()
    config = adapter.Config(
        endpoint="https://kelivela.test",
        token="demo-token",
        template_id="python",
        template_version="3.12",
        ttl=60,
        cleanup="destroy",
    )
    session = adapter.open_session(
        config, "open-demo", client=client
    )
    entry = session.write("notes.txt", b"hello from KELIVELA")
    assert entry.size == 19
    assert session.read("notes.txt") == b"hello from KELIVELA"
    operation = session.execute(["sh", "-c", "printf ok"], timeout=3)
    assert operation.stdout == "ok\n"

    tools = {tool.name: tool for tool in session.tools()}
    assert set(tools) == {
        "fs.read",
        "fs.write",
        "fs.list",
        "fs.delete",
        "fs.execute",
    }
    read = await tools["fs.read"].invoke({"path": "notes.txt"})
    assert read["content"] == "hello from KELIVELA"
    listing = await tools["fs.list"].invoke({"path": ""})
    assert listing["entries"][0]["name"] == "notes.txt"

    session.close("close-demo")
    assert client.closed
    print("kelivela example: ok")


if __name__ == "__main__":
    asyncio.run(main())
