from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Agent, AgentOptions, Session
from praxo.middleware import Middleware
from praxo.model import Message, Response, ToolCall
from praxo.tool import Registry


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


class RecordingTool:
    def __init__(self, name, error=None):
        self.name = name
        self.description = name
        self.error = error
        self.calls = []

    async def invoke(self, arguments):
        self.calls.append(arguments)
        if self.error is not None:
            raise self.error
        return arguments


class MultiToolModel:
    def __init__(self, calls):
        self.calls = calls
        self.step = 0

    async def generate(self, request):
        self.step += 1
        if self.step == 1:
            return Response(
                message=Message(
                    role="assistant",
                    tool_calls=[
                        ToolCall(id=f"c-{name}", name=name, arguments={"value": name})
                        for name in self.calls
                    ],
                )
            )
        return content("final")


class BatchObservationTest(unittest.IsolatedAsyncioTestCase):
    async def test_later_results_observed_after_earlier_failure(self):
        failing = RecordingTool("boom", RuntimeError("tool failed"))
        healthy = RecordingTool("ok")
        tools = Registry()
        tools.register(failing)
        tools.register(healthy)
        after_tool = []

        def record_after_tool(call, result):
            after_tool.append((call.call.name, result.error))

        agent = Agent(
            AgentOptions(
                model=MultiToolModel(["boom", "ok"]),
                tools=tools,
                middleware=[Middleware(after_tool=record_after_tool)],
                max_parallel_tools=2,
                legacy=True,
            )
        )
        with self.assertRaises(RuntimeError):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(len(failing.calls), 1)
        self.assertEqual(len(healthy.calls), 1)
        self.assertEqual([name for name, _ in after_tool], ["boom", "ok"])

    async def test_primary_tool_error_survives_observer_failure(self):
        primary = RuntimeError("tool failed")
        tool = RecordingTool("boom", primary)
        tools = Registry()
        tools.register(tool)
        observed = []

        def observer(call, result):
            observed.append(call.call.name)
            raise ValueError("observer failed")

        agent = Agent(
            AgentOptions(
                model=MultiToolModel(["boom"]),
                tools=tools,
                middleware=[Middleware(after_tool=observer)],
                legacy=True,
            )
        )
        with self.assertRaises(RuntimeError) as caught:
            await agent.run(Session(id="s1"), "go")
        self.assertIs(caught.exception, primary)
        self.assertEqual(observed, ["boom"])
        notes = getattr(caught.exception, "__notes__", [])
        self.assertTrue(any("observer failed" in note for note in notes))

    async def test_observer_intentional_conversion_is_respected(self):
        tool = RecordingTool("boom", RuntimeError("tool failed"))
        tools = Registry()
        tools.register(tool)
        observed = []

        def observer(call, result):
            observed.append(call.call.name)
            result.error = None
            result.value = {"converted": True}

        agent = Agent(
            AgentOptions(
                model=MultiToolModel(["boom"]),
                tools=tools,
                middleware=[Middleware(after_tool=observer)],
                legacy=True,
            )
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "final")
        self.assertEqual(observed, ["boom"])

    async def test_observer_can_intentionally_convert_success_to_error(self):
        tool = RecordingTool("ok")
        tools = Registry()
        tools.register(tool)
        observed = []

        def observer(call, result):
            observed.append(call.call.name)
            result.error = ValueError("converted by observer")

        agent = Agent(
            AgentOptions(
                model=MultiToolModel(["ok"]),
                tools=tools,
                middleware=[Middleware(after_tool=observer)],
                legacy=True,
            )
        )
        with self.assertRaisesRegex(ValueError, "converted by observer"):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(observed, ["ok"])


class HistoryModel:
    def __init__(self):
        self.step = 0
        self.observed = None

    async def generate(self, request):
        self.step += 1
        if self.step == 1:
            return Response(
                message=Message(
                    role="assistant",
                    tool_calls=[
                        ToolCall(id="c1", name="echo", arguments={"value": "original"})
                    ],
                )
            )
        for message in reversed(request.messages):
            if message.role == "assistant" and message.tool_calls:
                self.observed = message.tool_calls[0].arguments
                break
        return content("final")


class EffectiveHistoryTest(unittest.IsolatedAsyncioTestCase):
    async def test_history_records_final_effective_arguments(self):
        tool = RecordingTool("echo")
        tools = Registry()
        tools.register(tool)
        model = HistoryModel()

        def patch(item):
            item.call.arguments = {"value": "edited"}

        agent = Agent(
            AgentOptions(
                model=model,
                tools=tools,
                middleware=[Middleware(before_tool=patch)],
                legacy=True,
            )
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "final")
        self.assertEqual(tool.calls, [{"value": "edited"}])
        self.assertEqual(model.observed, {"value": "edited"})


class DualModel:
    def __init__(self):
        self.calls = []

    async def generate(self, request):
        self.calls.append("generate")
        return content("ok")

    async def generate_stream(self, request, on_delta):
        self.calls.append("stream")
        return content("ok")


def recording_model_middleware(name, order):
    def middleware(next_handler):
        async def handler(request):
            order.append(f"{name}:before")
            response = await next_handler(request)
            order.append(f"{name}:after")
            return response

        return handler

    return middleware


class StreamingMiddlewareOrderTest(unittest.IsolatedAsyncioTestCase):
    async def test_streaming_and_non_streaming_share_middleware_order(self):
        async def run_once(streaming):
            order = []
            model = DualModel()
            options = AgentOptions(
                model=model,
                model_middleware=[
                    recording_model_middleware("outer", order),
                    recording_model_middleware("inner", order),
                ],
                legacy=True,
            )
            if streaming:
                options.on_delta = lambda delta: None
            agent = Agent(options)
            result = await agent.run(Session(id="s1"), "go")
            self.assertEqual(result.output, "ok")
            return order, model.calls

        non_stream_order, non_stream_calls = await run_once(False)
        stream_order, stream_calls = await run_once(True)
        expected = ["outer:before", "inner:before", "inner:after", "outer:after"]
        self.assertEqual(non_stream_order, expected)
        self.assertEqual(stream_order, expected)
        self.assertEqual(non_stream_calls, ["generate"])
        self.assertEqual(stream_calls, ["stream"])


if __name__ == "__main__":
    unittest.main()
