from __future__ import annotations

import sys
import unittest
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import (
    STREAM_CHECKPOINT,
    STREAM_MESSAGES,
    STREAM_TASKS,
    STREAM_UPDATES,
    STREAM_VALUES,
    classify_error,
)
from praxo.agent import Agent, AgentOptions, Session, ToolScope, ToolScopeMode
from praxo.errors import StreamDeliveryError
from praxo.event import Event
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.stream import StreamPart
from praxo.tool import Registry


class ScriptModel:
    def __init__(self, responses):
        self.responses = list(responses)
        self.requests = []

    async def generate(self, request):
        self.requests.append(request)
        return self.responses.pop(0)


class RecordingTool:
    def __init__(self, name: str, error: BaseException | None = None):
        self.name = name
        self.description = name
        self.error = error
        self.calls: list[dict[str, Any]] = []

    async def invoke(self, arguments):
        self.calls.append(dict(arguments))
        if self.error is not None:
            raise self.error
        return dict(arguments)


class RecordingSink:
    def __init__(self, timeline: list[str] | None = None):
        self.events: list[Event] = []
        self.timeline = timeline

    async def emit(self, event: Event) -> None:
        self.events.append(event)
        if self.timeline is not None:
            self.timeline.append(f"event:{event.type}")


class AllowPolicy:
    async def authorize(self, action):
        return Decision(True)


def content(text: str) -> Response:
    return Response(message=Message(role="assistant", content=text))


def tool_call(name: str, arguments: dict[str, Any] | None = None) -> Response:
    return Response(
        message=Message(
            role="assistant",
            content="",
            tool_calls=[
                ToolCall(
                    id="c1",
                    name=name,
                    arguments=arguments if arguments is not None else {"value": "x"},
                )
            ],
        )
    )


class StreamProjectionTest(unittest.IsolatedAsyncioTestCase):
    async def test_emits_typed_projection_data_and_order(self) -> None:
        tool = RecordingTool("echo")
        tools = Registry()
        tools.register(tool)
        timeline: list[str] = []
        sink = RecordingSink(timeline)
        parts: list[StreamPart] = []

        def on_stream(part: StreamPart) -> None:
            parts.append(part)
            timeline.append(f"stream:{part.kind}")

        agent = Agent(
            AgentOptions(
                legacy=True,
                model=ScriptModel([tool_call("echo"), content("final")]),
                tools=tools,
                events=sink,
                system_prompt="sys",
                on_stream=on_stream,
            )
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "final")
        self.assertEqual(
            [part.kind for part in parts],
            [
                STREAM_VALUES,
                STREAM_MESSAGES,
                STREAM_TASKS,
                STREAM_TASKS,
                STREAM_UPDATES,
                STREAM_MESSAGES,
                STREAM_CHECKPOINT,
            ],
        )
        for part in parts:
            self.assertTrue(part.run_id.startswith("run-"))
            self.assertEqual(part.session_id, "s1")
            self.assertIsNotNone(part.at)
        self.assertEqual(
            parts[0].data, {"prompt": "go", "messages": 2}
        )
        self.assertEqual(parts[0].step, 0)
        self.assertIsInstance(parts[1].data, Message)
        self.assertEqual(parts[1].data.tool_calls[0].name, "echo")
        self.assertEqual(parts[1].step, 1)
        self.assertEqual(
            parts[2].data,
            {"status": "start", "name": "echo", "arguments": {"value": "x"}},
        )
        self.assertEqual(parts[2].step, 1)
        self.assertEqual(
            parts[3].data,
            {"status": "end", "name": "echo", "result": {"value": "x"}},
        )
        self.assertEqual(parts[3].step, 1)
        self.assertEqual(
            parts[4].data, {"messages": 4, "tool": "echo"}
        )
        self.assertEqual(parts[4].step, 1)
        self.assertEqual(parts[5].data.content, "final")
        self.assertEqual(parts[5].step, 2)
        self.assertEqual(parts[6].step, 2)
        self.assertIs(parts[6].data, result)
        self.assertEqual(
            timeline,
            [
                f"stream:{STREAM_VALUES}",
                "event:run.started",
                f"stream:{STREAM_MESSAGES}",
                "event:tool.call",
                f"stream:{STREAM_TASKS}",
                f"stream:{STREAM_TASKS}",
                f"stream:{STREAM_UPDATES}",
                f"stream:{STREAM_MESSAGES}",
                f"stream:{STREAM_CHECKPOINT}",
                "event:run.completed",
            ],
        )
        self.assertEqual(
            [event.type for event in sink.events],
            ["run.started", "tool.call", "run.completed"],
        )

    async def test_failed_tool_emits_error_end_without_checkpoint(self) -> None:
        tools = Registry()
        tools.register(RecordingTool("boom", RuntimeError("tool failed")))
        sink = RecordingSink()
        parts: list[StreamPart] = []
        agent = Agent(
            AgentOptions(
                legacy=True,
                model=ScriptModel([tool_call("boom")]),
                tools=tools,
                events=sink,
                on_stream=parts.append,
            )
        )
        with self.assertRaisesRegex(RuntimeError, "tool failed"):
            await agent.run(Session(id="s1"), "go")
        ends = [
            part
            for part in parts
            if part.kind == STREAM_TASKS and part.data["status"] == "end"
        ]
        self.assertEqual(len(ends), 1)
        self.assertEqual(ends[0].data["name"], "boom")
        self.assertEqual(ends[0].data["error"], "tool failed")
        self.assertIn("result", ends[0].data)
        self.assertFalse(any(part.kind == STREAM_CHECKPOINT for part in parts))
        self.assertFalse(any(part.kind == STREAM_UPDATES for part in parts))
        self.assertEqual(
            [event.type for event in sink.events],
            ["run.started", "tool.call", "run.failed"],
        )

    async def test_legacy_callback_error_aborts_and_propagates(self) -> None:
        sentinel = RuntimeError("stream down")
        model = ScriptModel([content("unused")])
        sink = RecordingSink()
        agent = Agent(
            AgentOptions(
                legacy=True,
                model=model,
                events=sink,
                on_stream=lambda _part: (_ for _ in ()).throw(sentinel),
            )
        )
        with self.assertRaises(RuntimeError) as caught:
            await agent.run(Session(id="s1"), "go")
        self.assertIs(caught.exception, sentinel)
        self.assertEqual(model.requests, [])
        self.assertEqual([event.type for event in sink.events], ["run.failed"])

    async def test_governed_callback_error_classifies_stream_delivery(self) -> None:
        sentinel = RuntimeError("stream down")
        model = ScriptModel([content("ok")])
        sink = RecordingSink()
        agent = Agent(
            AgentOptions(
                model=model,
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NONE),
                events=sink,
                on_stream=lambda _part: (_ for _ in ()).throw(sentinel),
            )
        )
        with self.assertRaises(StreamDeliveryError) as caught:
            await agent.run(Session(id="s1"), "go")
        error = caught.exception
        self.assertEqual(error.code, "STREAM_DELIVERY_FAILED")
        self.assertIs(error.cause, sentinel)
        self.assertIs(error.__cause__, sentinel)
        classification = classify_error(error, "run.execute")
        self.assertEqual(
            (classification.code, classification.category, classification.operation),
            ("STREAM_DELIVERY_FAILED", "transport", "stream.deliver"),
        )
        self.assertEqual(model.requests, [])
        self.assertEqual([event.type for event in sink.events], ["run.failed"])

    async def test_governed_checkpoint_callback_failure_has_no_completed(self) -> None:
        sentinel = RuntimeError("checkpoint down")
        sink = RecordingSink()
        parts: list[StreamPart] = []

        def on_stream(part: StreamPart) -> None:
            parts.append(part)
            if part.kind == STREAM_CHECKPOINT:
                raise sentinel

        agent = Agent(
            AgentOptions(
                model=ScriptModel([content("ok")]),
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NONE),
                events=sink,
                on_stream=on_stream,
            )
        )
        with self.assertRaises(StreamDeliveryError) as caught:
            await agent.run(Session(id="s1"), "go")
        self.assertIs(caught.exception.cause, sentinel)
        self.assertEqual(parts[-1].kind, STREAM_CHECKPOINT)
        self.assertEqual(
            [event.type for event in sink.events],
            ["run.started", "run.failed"],
        )

    async def test_parallel_preserves_earlier_tool_error(self) -> None:
        primary = RuntimeError("boom primary")
        tools = Registry()
        tools.register(RecordingTool("boom", primary))
        tools.register(RecordingTool("ok"))

        def on_stream(part: StreamPart) -> None:
            if (
                part.kind == STREAM_TASKS
                and part.data.get("status") == "end"
                and part.data.get("name") == "ok"
            ):
                raise RuntimeError("stream down")

        model = Response(
            message=Message(
                role="assistant",
                content="",
                tool_calls=[
                    ToolCall(id="c1", name="boom", arguments={}),
                    ToolCall(id="c2", name="ok", arguments={}),
                ],
            )
        )
        agent = Agent(
            AgentOptions(
                legacy=True,
                model=ScriptModel([model]),
                tools=tools,
                max_parallel_tools=2,
                on_stream=on_stream,
            )
        )
        with self.assertRaises(RuntimeError) as caught:
            await agent.run(Session(id="s1"), "go")
        self.assertIs(caught.exception, primary)

    async def test_async_callback_is_awaited(self) -> None:
        parts: list[StreamPart] = []

        async def on_stream(part: StreamPart) -> None:
            parts.append(part)

        agent = Agent(
            AgentOptions(
                legacy=True,
                model=ScriptModel([content("ok")]),
                on_stream=on_stream,
            )
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "ok")
        self.assertEqual(
            [part.kind for part in parts],
            [STREAM_VALUES, STREAM_MESSAGES, STREAM_CHECKPOINT],
        )


if __name__ == "__main__":
    unittest.main()
