import base64
import json
import unittest
from pathlib import Path

from client import Client, Config, RemoteError
from fake_server import TOKEN, serve

SCENARIOS = (
    Path(__file__).resolve().parents[4]
    / "adapters"
    / "workspace"
    / "remote"
    / "testdata"
    / "client-scenarios.json"
)


class ScenarioTests(unittest.TestCase):
    def setUp(self):
        self.server = serve()
        host, port = self.server.server_address[:2]
        self.endpoint = f"http://{host}:{port}"
        self.client = Client(self.endpoint, TOKEN)
        self.session = self.client.open(Config(
            endpoint=self.endpoint,
            session_mode="create",
            ttl=60,
            cleanup="destroy",
            files="read-write",
            execute=True,
            network="deny",
            command_timeout=30,
            max_output_bytes=1 << 20,
        ), "scenario-session")

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def test_client_scenarios(self):
        if not SCENARIOS.exists():
            self.skipTest("client scenario fixture is not available")
        scenarios = json.loads(SCENARIOS.read_text(encoding="utf-8"))["scenarios"]
        for scenario in scenarios:
            with self.subTest(scenario=scenario["id"]):
                for step in scenario["steps"]:
                    self.run_step(scenario["id"], step)

    def run_step(self, scenario_id, step):
        operation = step["op"]
        if operation == "write":
            self.expect_error(
                lambda: self.session.write(
                    step["path"],
                    base64.b64decode(step["contentBase64"]),
                ),
                step,
            )
            return
        if operation == "read":
            if "errorCode" in step:
                self.expect_error(lambda: self.session.read(step["path"]), step)
                return
            data, _ = self.session.read(step["path"])
            self.assertEqual(data, base64.b64decode(step["contentBase64"]))
            return
        if operation == "list":
            entries = self.session.entries(step.get("path", ""))
            self.assertEqual([entry.path for entry in entries], step.get("paths", []))
            return
        if operation == "delete":
            self.session.delete(step["path"])
            return
        if operation == "run":
            result = self.session.run(step["argv"])
            self.assertEqual(result.state, step.get("state", "succeeded"))
            self.assertEqual(result.exit_code, step.get("exitCode", 0))
            self.assertEqual(result.stdout, step.get("stdout", ""))
            return
        if operation == "idempotent":
            request = {
                "idempotencyKey": f"{scenario_id}-key",
                "argv": step["argv"],
            }
            first = self.client.submit_command(self.session.id, request)
            second = self.client.submit_command(self.session.id, request)
            self.assertEqual(first.id, second.id)
            return
        raise AssertionError(f"unknown scenario operation {operation!r}")

    def expect_error(self, call, step):
        if "errorCode" not in step:
            call()
            return
        with self.assertRaises(RemoteError) as raised:
            call()
        self.assertEqual(raised.exception.code, step["errorCode"])


if __name__ == "__main__":
    unittest.main()
