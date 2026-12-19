from __future__ import annotations

import sys
import unittest
from pathlib import Path

import praxo

FIXTURE = Path(__file__).parent / "fixtures" / "process_plugin.py"


class ProcessHostTests(unittest.TestCase):
    def config(self, **overrides: object) -> praxo.ProcessConfig:
        values = {
            "plugin_id": "com.example.echo",
            "path": sys.executable,
            "args": [str(FIXTURE)],
            "start_timeout": 5.0,
            "invoke_timeout": 2.0,
            "grace_period": 2.0,
        }
        values.update(overrides)
        return praxo.ProcessConfig(**values)

    def test_health_and_invoke(self) -> None:
        with praxo.ProcessHost(self.config()) as host:
            self.assertTrue(host.active)
            self.assertEqual(
                host.invoke("tool.provider", "echo", b'{"text":"hi"}'),
                b'{"text":"hi"}',
            )

    def test_environment_is_isolated_by_default_and_explicit(self) -> None:
        import os

        previous = os.environ.get("PRAXO_TEST_PARENT_ONLY")
        os.environ["PRAXO_TEST_PARENT_ONLY"] = "parent"
        try:
            with praxo.ProcessHost(self.config()) as host:
                self.assertEqual(
                    host.invoke("tool.provider", "env", b"PRAXO_TEST_PARENT_ONLY"),
                    b"",
                )
                self.assertTrue(
                    host.invoke("tool.provider", "env", b"PRAXOVELA_PLUGIN_TOKEN")
                )
            with praxo.ProcessHost(
                self.config(env={"PRAXO_TEST_ENV": "replaced"})
            ) as host:
                self.assertEqual(
                    host.invoke("tool.provider", "env", b"PRAXO_TEST_ENV"),
                    b"replaced",
                )
                self.assertEqual(
                    host.invoke("tool.provider", "env", b"PRAXO_TEST_PARENT_ONLY"),
                    b"",
                )
        finally:
            if previous is None:
                os.environ.pop("PRAXO_TEST_PARENT_ONLY", None)
            else:
                os.environ["PRAXO_TEST_PARENT_ONLY"] = previous

    def test_unknown_method_and_denied(self) -> None:
        with praxo.ProcessHost(self.config()) as host:
            with self.assertRaises(praxo.PluginCallError) as denied:
                host.invoke("tool.provider", "denied")
            self.assertEqual(denied.exception.error_code, "CAPABILITY_DENIED")
            with self.assertRaises(praxo.PluginCallError) as missing:
                host.invoke("tool.provider", "missing")
            self.assertEqual(missing.exception.error_code, "NOT_FOUND")

    def test_invoke_before_start_fails(self) -> None:
        host = praxo.ProcessHost(self.config())
        with self.assertRaises(praxo.PluginCallError) as error:
            host.invoke("tool.provider", "echo", b"x")
        self.assertEqual(error.exception.error_code, "NOT_ACTIVE")

    def test_timeout_terminates_child(self) -> None:
        host = praxo.ProcessHost(self.config(invoke_timeout=0.2))
        host.start()
        try:
            with self.assertRaises(praxo.PluginCallError) as error:
                host.invoke("tool.provider", "block")
            self.assertEqual(error.exception.error_code, "TIMEOUT")
        finally:
            host.stop()
        self.assertFalse(host.active)

    def test_timeout_is_terminal(self) -> None:
        host = praxo.ProcessHost(self.config(invoke_timeout=0.2))
        host.start()
        try:
            with self.assertRaises(praxo.PluginCallError) as first:
                host.invoke("tool.provider", "block")
            self.assertEqual(first.exception.error_code, "TIMEOUT")
            self.assertFalse(host.active)
            # A late reply from the timed-out call must not be attributed to a
            # later invocation; the host is terminated instead.
            with self.assertRaises(praxo.PluginCallError) as second:
                host.invoke("tool.provider", "echo", b'{"text":"hi"}')
            self.assertEqual(second.exception.error_code, "NOT_ACTIVE")
        finally:
            host.stop()

    def test_concurrent_invokes_keep_responses_matched(self) -> None:
        import threading

        host = praxo.ProcessHost(self.config(invoke_timeout=5.0))
        host.start()
        results: dict[int, bytes | BaseException] = {}

        def call(index: int) -> None:
            payload = f'{{"text":"worker-{index}"}}'.encode()
            try:
                results[index] = host.invoke("tool.provider", "echo", payload)
            except BaseException as exc:
                results[index] = exc

        try:
            threads = [threading.Thread(target=call, args=(i,)) for i in range(6)]
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join(timeout=10)
            for index in range(6):
                self.assertEqual(
                    results[index], f'{{"text":"worker-{index}"}}'.encode()
                )
            self.assertTrue(host.active)
        finally:
            host.stop()

    def test_reader_queue_overflow_terminates_host(self) -> None:
        import io
        import time
        from unittest import mock

        host = praxo.ProcessHost(self.config())
        host._process = type(
            "FakeProcess",
            (),
            {
                "stdin": None,
                "stdout": io.BytesIO(b"noise\n" * 100),
                "stderr": io.BytesIO(b""),
                "wait": lambda self, timeout=None: 0,
            },
        )()  # type: ignore[assignment]
        with mock.patch.object(host, "_terminate", wraps=host._terminate) as terminate:
            host._read_stdout()
            self.assertTrue(terminate.called)
        self.assertFalse(host.active)


if __name__ == "__main__":
    unittest.main()
