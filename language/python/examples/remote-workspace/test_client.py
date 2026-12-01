import json
import unittest
from pathlib import Path

from client import CAPABILITIES, PROTOCOL_VERSION, Client, Config, RemoteError
from fake_server import TOKEN, serve

FIXTURE = (
    Path(__file__).resolve().parents[4]
    / "adapters"
    / "workspace"
    / "remote"
    / "testdata"
    / "protocol.json"
)


class ClientTests(unittest.TestCase):
    def setUp(self):
        self.server = serve()
        host, port = self.server.server_address[:2]
        self.endpoint = f"http://{host}:{port}"
        self.client = Client(self.endpoint, TOKEN)

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def config(self, **overrides):
        values = {"endpoint": self.endpoint}
        values.update(overrides)
        return Config(**values)

    def test_config_validation(self):
        Config(endpoint=self.endpoint, files="read", execute=False).validate()
        with self.assertRaises(RemoteError):
            Config(endpoint="http://192.0.2.1:8080").validate()
        with self.assertRaises(RemoteError):
            Config(endpoint=self.endpoint, session_mode="attach").validate()
        with self.assertRaises(RemoteError):
            Config(endpoint=self.endpoint, cleanup="detach").validate()

    def test_file_round_trip_and_listing(self):
        session = self.client.open(self.config(), "session-1")
        entry = session.write("notes/a.txt", b"hello")
        self.assertEqual(entry.path, "notes/a.txt")
        self.assertEqual(entry.size, 5)
        self.assertTrue(entry.version)
        data, read_entry = session.read("notes/a.txt")
        self.assertEqual(data, b"hello")
        self.assertEqual(read_entry.version, entry.version)
        entries = session.entries("notes")
        self.assertEqual([item.path for item in entries], ["notes/a.txt"])
        session.delete("notes/a.txt")
        with self.assertRaises(RemoteError) as raised:
            session.read("notes/a.txt")
        self.assertEqual(raised.exception.code, "NOT_FOUND")

    def test_command_run(self):
        session = self.client.open(self.config(), "session-1")
        operation = session.run(["echo", "ok"])
        self.assertEqual(operation.state, "succeeded")
        self.assertEqual(operation.stdout, "echo ok")
        self.assertEqual(operation.exit_code, 0)

    def test_idempotent_command(self):
        session = self.client.open(self.config(), "session-1")
        request = {"idempotencyKey": "command-1", "argv": ["echo", "one"]}
        first = self.client.submit_command(session.id, request)
        second = self.client.submit_command(session.id, request)
        self.assertEqual(first.id, second.id)

    def test_attach_and_close(self):
        created = self.client.create_session({"idempotencyKey": "session-1", "ttlMs": 60000})
        attached = self.client.open(
            self.config(session_mode="attach", session_id=created.id, cleanup="detach")
        )
        attached.write("attached.txt", b"ok")
        attached.close("close-1")
        with self.assertRaises(RemoteError) as raised:
            self.client.attach_session(created.id)
        self.assertEqual(raised.exception.code, "CONFLICT")

    def test_authentication_failure(self):
        client = Client(self.endpoint, "wrong-token")
        with self.assertRaises(RemoteError) as raised:
            client.create_session({"idempotencyKey": "session-1", "ttlMs": 60000})
        self.assertEqual(raised.exception.code, "UNAUTHENTICATED")

    def test_protocol_fixture_constants(self):
        if not FIXTURE.exists():
            self.skipTest("protocol fixture is not available")
        candidate = json.loads(FIXTURE.read_text(encoding="utf-8"))["candidate"]
        self.assertEqual(candidate["protocolVersion"], PROTOCOL_VERSION)
        self.assertEqual(set(candidate["capabilities"]), set(CAPABILITIES))
        info = self.client.info()
        self.assertEqual(info["protocolVersion"], PROTOCOL_VERSION)
        self.assertEqual(set(info["capabilities"]), set(CAPABILITIES))


if __name__ == "__main__":
    unittest.main()
