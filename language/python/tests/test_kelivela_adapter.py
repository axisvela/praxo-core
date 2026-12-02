import asyncio
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(__file__)))
sdk_path = os.environ.get("KELIVELA_OPEN_SDK_PATH")
if sdk_path:
    sys.path.insert(0, sdk_path)

try:
    import kelivela
    from praxo.adapters import kelivela as adapter
except ImportError:
    kelivela = None
    adapter = None


class FakeClient:
    def __init__(self):
        self.writes = {}
        self.closed = []
        self.operation_state = "succeeded"

    def create_sandbox(self, key, request):
        return kelivela.Sandbox(id="sbx-1", state="creating")

    def wait_sandbox(self, sandbox_id, timeout, poll_interval=0.05):
        return kelivela.Sandbox(id=sandbox_id, state="ready")

    def attach_sandbox(self, sandbox_id):
        return kelivela.Sandbox(id=sandbox_id, state="ready")

    def read_file(self, sandbox_id, path):
        return self.writes[path], kelivela.FileEntry(path=path, name=path)

    def write_file(self, sandbox_id, path, data, expected_version=""):
        self.writes[path] = data
        return kelivela.FileEntry(path=path, name=path, size=len(data), version="1")

    def list_entries(self, sandbox_id, path=""):
        return [
            kelivela.FileEntry(path=name, name=name, size=len(data))
            for name, data in self.writes.items()
            if name.startswith(path)
        ]

    def delete_file(self, sandbox_id, path, recursive=False):
        if recursive:
            for name in list(self.writes):
                if name.startswith(path):
                    del self.writes[name]
        else:
            del self.writes[path]

    def submit_operation(self, sandbox_id, key, request):
        return kelivela.Operation(
            id="op-1", sandbox_id=sandbox_id, kind="command", state="queued"
        )

    def wait_operation(self, operation_id, timeout, poll_interval=0.05):
        error = None
        if self.operation_state == "failed":
            error = kelivela.APIError(0, "UNAVAILABLE", "failed")
        return kelivela.Operation(
            id=operation_id,
            sandbox_id="sbx-1",
            kind="command",
            state=self.operation_state,
            exit_code=0 if self.operation_state == "succeeded" else None,
            stdout="ok" if self.operation_state == "succeeded" else "",
            error=error,
        )

    def close_sandbox(self, sandbox_id, key):
        self.closed.append(sandbox_id)
        return kelivela.Sandbox(id=sandbox_id, state="closed")

    def wait_sandbox_closed(self, sandbox_id, timeout, poll_interval=0.05):
        return kelivela.Sandbox(id=sandbox_id, state="closed")


@unittest.skipUnless(adapter is not None, "kelivela-open Python SDK is not available")
class AdapterTests(unittest.TestCase):
    def config(self, **overrides):
        values = {
            "endpoint": "http://127.0.0.1:18080",
            "token": "token",
            "template_id": "reference",
            "template_version": "1",
            "ttl": 60,
        }
        values.update(overrides)
        return adapter.Config(**values)

    def session(self, **overrides):
        client = FakeClient()
        session = adapter.open_session(self.config(**overrides), "create", client=client)
        return client, session

    def test_open_and_tools(self):
        client, session = self.session()
        self.assertEqual(session.id, "sbx-1")
        tools = {tool.name: tool for tool in session.tools()}
        self.assertEqual(
            set(tools), {"fs.read", "fs.write", "fs.list", "fs.delete", "fs.execute"}
        )
        result = asyncio.run(tools["fs.write"].invoke({"path": "a.txt", "content": "hello"}))
        self.assertEqual(result["size"], 5)
        read = asyncio.run(tools["fs.read"].invoke({"path": "a.txt"}))
        self.assertEqual(read["content"], "hello")
        listed = asyncio.run(tools["fs.list"].invoke({}))
        self.assertEqual(listed["entries"][0]["path"], "a.txt")
        asyncio.run(tools["fs.delete"].invoke({"path": "a.txt"}))
        self.assertNotIn("a.txt", client.writes)

    def test_execute(self):
        _, session = self.session()
        operation = session.execute(["echo", "ok"])
        self.assertEqual(operation.exit_code, 0)
        self.assertEqual(operation.stdout, "ok")

    def test_execute_failure_raises(self):
        client, session = self.session()
        client.operation_state = "failed"
        with self.assertRaises(kelivela.APIError) as raised:
            session.execute(["false"])
        self.assertEqual(raised.exception.code, "UNAVAILABLE")

    def test_close_destroy_and_detach(self):
        client, session = self.session()
        session.close("close")
        self.assertEqual(client.closed, ["sbx-1"])
        client, session = self.session(cleanup="detach")
        session.close()
        self.assertEqual(client.closed, [])

    def test_attach(self):
        client = FakeClient()
        session = adapter.attach_session(self.config(), "sbx-2", client=client)
        self.assertEqual(session.id, "sbx-2")


if __name__ == "__main__":
    unittest.main()
