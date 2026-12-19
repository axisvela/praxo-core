from __future__ import annotations

import asyncio
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import (
    STREAM_VALUES,
    Agent,
    AgentOptions,
    DeadlineExceededError,
    MemoryOutcomeLedger,
    Session,
    ToolScope,
    ToolScopeMode,
    classify_error,
    deadline_expired,
    deadline_owned,
    remaining_time,
    secondary_errors,
    attach_secondary,
)
from praxo.agent import Result
from praxo.event import Event
from praxo.middleware import Middleware
from praxo.model import Message, Response
from praxo.policy import Decision


class AllowPolicy:
    async def authorize(self, action):
        return Decision(True)


class RecordingSink:
    def __init__(self):
        self.events = []

    async def emit(self, event: Event) -> None:
        self.events.append(event)


class ContentModel:
    def __init__(self, content="ok", delay=0.0):
        self.content = content
        self.delay = delay
        self.seen_remaining = None
        self.seen_owned = None

    async def generate(self, request):
        self.seen_remaining = remaining_time()
        self.seen_owned = deadline_owned()
        if self.delay:
            await asyncio.sleep(self.delay)
        return Response(message=Message(role="assistant", content=self.content))


class FailingModel:
    def __init__(self, error):
        self.error = error

    async def generate(self, request):
        raise self.error


class RuntimeDeadlineAndLedgerTests(unittest.IsolatedAsyncioTestCase):
    async def test_deadline_propagates_and_records_success(self):
        model = ContentModel("done")
        ledger = MemoryOutcomeLedger()
        agent = Agent(
            AgentOptions(
                model=model,
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NONE),
                deadline=1.0,
                outcome_ledger=ledger,
            )
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "done")
        self.assertIsNotNone(model.seen_remaining)
        self.assertGreater(model.seen_remaining, 0.0)
        self.assertTrue(model.seen_owned)
        records = ledger.all_records()
        self.assertEqual(len(records), 1)
        self.assertEqual(
            (records[0].state, records[0].reason, records[0].effect_certainty),
            ("succeeded", "OK", "unknown"),
        )

    async def test_deadline_expiry_maps_to_owned_deadline(self):
        model = ContentModel("late", delay=0.2)
        ledger = MemoryOutcomeLedger()
        agent = Agent(
            AgentOptions(
                model=model,
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NONE),
                deadline=0.02,
                outcome_ledger=ledger,
            )
        )
        with self.assertRaises(DeadlineExceededError) as caught:
            await agent.run(Session(id="s1"), "go")
        error = caught.exception
        self.assertEqual(error.code, "AGENT_DEADLINE_EXCEEDED")
        classified = classify_error(error, "run.execute")
        self.assertEqual(
            (classified.code, classified.category, classified.operation),
            ("AGENT_DEADLINE_EXCEEDED", "lifecycle", "run.execute"),
        )
        self.assertFalse(deadline_expired())
        record = ledger.all_records()[0]
        self.assertEqual((record.state, record.reason), ("failed", "AGENT_DEADLINE_EXCEEDED"))

    async def test_cancellation_emits_typed_status_and_ledger(self):
        started = asyncio.Event()

        class BlockingModel:
            async def generate(self, request):
                started.set()
                await asyncio.sleep(10)
                return Response(message=Message(role="assistant", content="late"))

        parts = []
        ledger = MemoryOutcomeLedger()
        agent = Agent(
            AgentOptions(
                model=BlockingModel(),
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NONE),
                on_stream=parts.append,
                outcome_ledger=ledger,
            )
        )
        task = asyncio.create_task(agent.run(Session(id="s1"), "go"))
        await started.wait()
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        statuses = [
            part.data
            for part in parts
            if part.kind == STREAM_VALUES
            and isinstance(part.data, dict)
            and part.data.get("status") == "cancelled"
        ]
        self.assertEqual(statuses, [{"status": "cancelled", "reason": "AGENT_CANCELLED"}])
        record = ledger.all_records()[0]
        self.assertEqual((record.state, record.reason), ("cancelled", "AGENT_CANCELLED"))

    async def test_secondary_cleanup_error_is_retained_locally(self):
        primary = RuntimeError("model failed")
        cleanup = RuntimeError("cleanup failed")
        ledger = MemoryOutcomeLedger()
        agent = Agent(
            AgentOptions(
                model=FailingModel(primary),
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NONE),
                middleware=[
                    Middleware(
                        after_run=lambda result, error: (_ for _ in ()).throw(cleanup)
                    )
                ],
                outcome_ledger=ledger,
            )
        )
        with self.assertRaises(RuntimeError) as caught:
            await agent.run(Session(id="s1"), "go")
        self.assertIs(caught.exception, primary)
        self.assertIn(cleanup, secondary_errors(caught.exception))
        record = ledger.all_records()[0]
        self.assertEqual(record.state, "failed")

    def test_attach_secondary_handles_builtin_errors(self):
        primary = ValueError("primary")
        secondary = TypeError("secondary")
        self.assertIs(attach_secondary(primary, secondary), primary)
        self.assertEqual(secondary_errors(primary), [secondary])


class OutcomeFallbackMiddleware(Middleware):
    pass


if __name__ == "__main__":
    unittest.main()
