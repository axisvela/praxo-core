from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Agent, AgentOptions, Session
from praxo.middleware import Middleware
from praxo.model import Message, Response


class PrimaryError(Exception):
    pass


class CleanupError(Exception):
    pass


class ScriptModel:
    def __init__(self, responses=None, error=None):
        self.responses = list(responses or [])
        self.error = error

    async def generate(self, request):
        if self.error is not None:
            raise self.error
        return self.responses.pop(0)


class RecordingSink:
    def __init__(self, fail_terminal=False):
        self.types = []
        self.fail_terminal = fail_terminal

    async def emit(self, event):
        self.types.append(event.type)
        if self.fail_terminal and event.type == "run.completed":
            raise RuntimeError("sink unavailable")


def content(text):
    return Response(message=Message(role="assistant", content=text))


class LifecycleContractTest(unittest.IsolatedAsyncioTestCase):
    async def test_completion_delivery_failure_has_single_terminal_event(self):
        sink = RecordingSink(fail_terminal=True)
        calls = []

        def after_run(result, error):
            calls.append((result, error))

        agent = Agent(
            AgentOptions(
                model=ScriptModel([content("done")]),
                events=sink,
                middleware=[Middleware(after_run=after_run)],
                legacy=True,
            )
        )
        with self.assertRaises(RuntimeError):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(sink.types, ["run.started", "run.completed"])
        self.assertEqual(len(calls), 1)
        self.assertIsNotNone(calls[0][0])
        self.assertIsNone(calls[0][1])

    async def test_primary_error_survives_cleanup_failure(self):
        primary = PrimaryError("primary failed")
        sink = RecordingSink()

        def after_run(result, error):
            raise CleanupError("cleanup failed")

        agent = Agent(
            AgentOptions(
                model=ScriptModel(error=primary),
                events=sink,
                middleware=[Middleware(after_run=after_run)],
                legacy=True,
            )
        )
        with self.assertRaises(PrimaryError) as caught:
            await agent.run(Session(id="s1"), "go")
        self.assertIs(caught.exception, primary)
        self.assertEqual(sink.types, ["run.started", "run.failed"])


if __name__ == "__main__":
    unittest.main()
