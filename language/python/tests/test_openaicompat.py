from __future__ import annotations

import asyncio
import json
import sys
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import praxo.adapters.openaicompat as openaicompat
from praxo.adapters.openaicompat import OpenAIConfig, OpenAICompatibleModel
from praxo.agent import Agent, AgentOptions, Session
from praxo.errors import MaxTokensError, PraxoError
from praxo.model import Message, Request, Response, ToolCall, Usage

NON_STREAM = {
    "choices": [
        {
            "message": {
                "role": "assistant",
                "content": "hello",
                "tool_calls": [
                    {
                        "id": "c1",
                        "function": {
                            "name": "echo",
                            "arguments": '{"text":"hi"}',
                        },
                    }
                ],
            },
            "finish_reason": "stop",
        }
    ],
    "usage": {"prompt_tokens": 3, "completion_tokens": 4},
}

STREAM = [
    {"choices": [{"delta": {"role": "assistant", "content": "he"}}]},
    {"choices": [{"delta": {"content": "llo"}}]},
    {
        "choices": [
            {
                "delta": {
                    "tool_calls": [
                        {
                            "index": 0,
                            "id": "c1",
                            "function": {"name": "echo", "arguments": '{"text":'},
                        }
                    ]
                }
            }
        ]
    },
    {
        "choices": [
            {
                "delta": {
                    "tool_calls": [
                        {"index": 0, "function": {"arguments": '"hi"}'}}
                    ]
                }
            }
        ]
    },
    {"choices": [{"delta": {}, "finish_reason": "stop"}]},
    {"choices": [], "usage": {"prompt_tokens": 3, "completion_tokens": 4}},
]


class Handler(BaseHTTPRequestHandler):
    last_body: dict = {}

    def do_POST(self) -> None:
        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length))
        Handler.last_body = body
        messages = body.get("messages") or []
        prompt = messages[-1].get("content") if messages else None
        stream_options = body.get("stream_options")
        include_usage = (
            isinstance(stream_options, dict)
            and stream_options.get("include_usage") is True
        )
        self.send_response(200)
        if body.get("stream"):
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            if prompt == "truncate":
                self.wfile.write(
                    b'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n'
                )
                return
            if prompt == "half":
                self.wfile.write(b'data: {"choices":[{"delta":')
                return
            if prompt == "overflow":
                first = {
                    "choices": [
                        {
                            "delta": {
                                "tool_calls": [
                                    {
                                        "index": 0,
                                        "id": "c1",
                                        "function": {
                                            "name": "echo",
                                            "arguments": "1234567890",
                                        },
                                    }
                                ]
                            }
                        }
                    ]
                }
                second = {
                    "choices": [
                        {
                            "delta": {
                                "tool_calls": [
                                    {
                                        "index": 0,
                                        "function": {"arguments": "9876543210"},
                                    }
                                ]
                            }
                        }
                    ]
                }
                try:
                    self.wfile.write(f"data: {json.dumps(first)}\n\n".encode())
                    self.wfile.write(f"data: {json.dumps(second)}\n\n".encode())
                    self.wfile.write(
                        b'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
                    )
                    self.wfile.write(b"data: [DONE]\n\n")
                except (BrokenPipeError, ConnectionAbortedError, ConnectionResetError):
                    pass
                return
            if prompt == "finish-only":
                self.wfile.write(
                    b'data: {"choices":[{"delta":{"content":"ok"},'
                    b'"finish_reason":"stop"}]}\n\n'
                )
                return
            for chunk in STREAM:
                if chunk.get("usage") is not None:
                    if not include_usage or prompt == "missing-usage":
                        continue
                    if prompt == "zero-usage":
                        chunk = {
                            "choices": [],
                            "usage": {
                                "prompt_tokens": 0,
                                "completion_tokens": 0,
                            },
                        }
                self.wfile.write(f"data: {json.dumps(chunk)}\n\n".encode())
            self.wfile.write(b"data: [DONE]\n\n")
            return
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        response = dict(NON_STREAM)
        if prompt == "missing-usage":
            response.pop("usage")
        elif prompt == "zero-usage":
            response["usage"] = {"prompt_tokens": 0, "completion_tokens": 0}
        self.wfile.write(json.dumps(response).encode())

    def log_message(self, *args: object) -> None:
        return


class OpenAICompatTest(unittest.IsolatedAsyncioTestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        host, port = cls.server.server_address
        cls.base_url = f"http://{host}:{port}/v1"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join(timeout=2)

    def model(self) -> OpenAICompatibleModel:
        return OpenAICompatibleModel(
            OpenAIConfig(base_url=self.base_url, api_key="k", model="test")
        )

    async def test_payload_uses_openai_tool_wire_names(self) -> None:
        request = Request(
            messages=[
                Message(
                    role="assistant",
                    content="",
                    tool_calls=[
                        ToolCall(id="c1", name="echo", arguments={"text": "hi"})
                    ],
                ),
                Message(role="tool", content="ok", tool_id="c1"),
            ]
        )
        await self.model().generate(request)
        messages = Handler.last_body["messages"]
        assistant, tool = messages
        self.assertNotIn("toolCalls", assistant)
        self.assertNotIn("toolId", tool)
        self.assertEqual(assistant["tool_calls"][0]["id"], "c1")
        self.assertEqual(assistant["tool_calls"][0]["type"], "function")
        self.assertEqual(assistant["tool_calls"][0]["function"]["name"], "echo")
        self.assertEqual(
            json.loads(assistant["tool_calls"][0]["function"]["arguments"]),
            {"text": "hi"},
        )
        self.assertEqual(tool["tool_call_id"], "c1")

    async def test_generate(self) -> None:
        response = await self.model().generate(
            Request(messages=[Message(role="user", content="hi")])
        )
        self.assertEqual(response.message.content, "hello")
        self.assertEqual(response.message.tool_calls[0].name, "echo")
        self.assertEqual(response.message.tool_calls[0].arguments, {"text": "hi"})
        self.assertEqual(response.usage.input_tokens, 3)
        self.assertEqual(response.usage.output_tokens, 4)

    async def test_generate_stream(self) -> None:
        deltas: list[str] = []
        response = await self.model().generate_stream(
            Request(messages=[Message(role="user", content="hi")]),
            deltas.append,
        )
        self.assertEqual(deltas, ["he", "llo"])
        self.assertEqual(response.message.content, "hello")
        self.assertEqual(response.message.tool_calls[0].arguments, {"text": "hi"})
        self.assertEqual(response.usage.output_tokens, 4)
        self.assertTrue(response.usage.measured)
        self.assertEqual(
            Handler.last_body["stream_options"], {"include_usage": True}
        )

    async def test_stream_usage_requires_request(self) -> None:
        model = OpenAICompatibleModel(
            OpenAIConfig(
                base_url=self.base_url,
                api_key="k",
                model="test",
                include_usage=False,
            )
        )
        response = await model.generate_stream(
            Request(messages=[Message(role="user", content="hi")]),
            lambda delta: None,
        )
        self.assertNotIn("stream_options", Handler.last_body)
        self.assertFalse(response.usage.measured)
        self.assertEqual(response.usage.input_tokens, 0)
        self.assertEqual(response.usage.output_tokens, 0)

    async def test_stream_zero_usage_is_measured(self) -> None:
        response = await self.model().generate_stream(
            Request(messages=[Message(role="user", content="zero-usage")]),
            lambda delta: None,
        )
        self.assertTrue(response.usage.measured)
        self.assertEqual(response.usage.input_tokens, 0)
        self.assertEqual(response.usage.output_tokens, 0)

    async def test_stream_missing_usage_is_unknown(self) -> None:
        response = await self.model().generate_stream(
            Request(messages=[Message(role="user", content="missing-usage")]),
            lambda delta: None,
        )
        self.assertEqual(
            Handler.last_body["stream_options"], {"include_usage": True}
        )
        self.assertFalse(response.usage.measured)
        self.assertEqual(response.usage.input_tokens, 0)
        self.assertEqual(response.usage.output_tokens, 0)

    async def test_non_stream_usage_missing_and_zero(self) -> None:
        missing = await self.model().generate(
            Request(messages=[Message(role="user", content="missing-usage")])
        )
        self.assertFalse(missing.usage.measured)
        zero = await self.model().generate(
            Request(messages=[Message(role="user", content="zero-usage")])
        )
        self.assertTrue(zero.usage.measured)
        self.assertEqual(zero.usage.input_tokens, 0)
        self.assertEqual(zero.usage.output_tokens, 0)

    def test_usage_partial_and_invalid_values_are_unknown(self) -> None:
        for raw in (
            {"prompt_tokens": 3},
            {"completion_tokens": 3},
            {"prompt_tokens": -1, "completion_tokens": 2},
            {"prompt_tokens": True, "completion_tokens": 2},
            {"prompt_tokens": "3", "completion_tokens": 2},
            {"prompt_tokens": float("inf"), "completion_tokens": 2},
            {"prompt_tokens": 3.5, "completion_tokens": 2},
        ):
            with self.subTest(raw=raw):
                self.assertFalse(openaicompat._parse_usage(raw).measured)
        self.assertTrue(
            openaicompat._parse_usage(
                {"prompt_tokens": 0, "completion_tokens": 0}
            ).measured
        )

    async def test_stream_tool_metadata_budget_is_cumulative(self) -> None:
        with mock.patch.object(openaicompat, "_MAX_TOOL_BYTES", 16):
            with self.assertRaisesRegex(
                PraxoError, "stream metadata exceeds limit"
            ):
                await self.model().generate_stream(
                    Request(
                        messages=[Message(role="user", content="overflow")]
                    ),
                    lambda delta: None,
                )

    async def test_stream_ends_with_finish_reason_without_done(self) -> None:
        response = await self.model().generate_stream(
            Request(messages=[Message(role="user", content="finish-only")]),
            lambda delta: None,
        )
        self.assertEqual(response.message.content, "ok")
        self.assertEqual(response.finish_reason, "stop")
        self.assertFalse(response.usage.measured)

    async def test_generate_stream_rejects_truncated_stream(self) -> None:
        with self.assertRaisesRegex(
            PraxoError, "stream ended before completion"
        ):
            await self.model().generate_stream(
                Request(messages=[Message(role="user", content="truncate")]),
                lambda delta: None,
            )

    async def test_generate_stream_rejects_half_packet(self) -> None:
        with self.assertRaises(json.JSONDecodeError):
            await self.model().generate_stream(
                Request(messages=[Message(role="user", content="half")]),
                lambda delta: None,
            )

    async def test_stream_bounds_reads_before_line_limit(self) -> None:
        class OversizedSource:
            def __init__(self) -> None:
                self.requests: list[int] = []
                self.remaining = 1 << 20
                self.closed = False

            def read(self, size: int) -> bytes:
                self.requests.append(size)
                if self.closed:
                    return b""
                count = min(size, self.remaining)
                self.remaining -= count
                return b"x" * count

            def close(self) -> None:
                self.closed = True

        source = OversizedSource()
        model = OpenAICompatibleModel(
            OpenAIConfig(base_url="http://127.0.0.1:1/v1", model="test")
        )
        model._opener = BlockingOpener(source)
        with mock.patch.object(openaicompat, "_MAX_STREAM_LINE", 64):
            with self.assertRaisesRegex(PraxoError, "stream line exceeds limit"):
                await model.generate_stream(
                    Request(messages=[Message(role="user", content="hi")]),
                    lambda delta: None,
                )
        self.assertLessEqual((1 << 20) - source.remaining, 65)
        self.assertLessEqual(max(source.requests), 65)
        self.assertTrue(source.closed)

    async def test_agent_budget_fails_closed_on_unknown_usage(self) -> None:
        class Model:
            async def generate(self, request: Request) -> Response:
                return Response(message=Message(role="assistant", content="hi"))

            async def generate_stream(self, request: Request, on_delta) -> Response:
                on_delta("hi")
                return Response(
                    message=Message(role="assistant", content="hi"),
                    usage=Usage(measured=False),
                )

        agent = Agent(
            AgentOptions(
                legacy=True,
                model=Model(),
                on_delta=lambda delta: None,
                max_tokens=10,
            )
        )
        with self.assertRaises(MaxTokensError):
            await agent.run(Session(id="s1"), "hi")


class BlockingStreamResponse:
    def __init__(
        self,
        entered: threading.Event,
        unblock: threading.Event,
        closed: threading.Event,
    ) -> None:
        self.entered = entered
        self.unblock = unblock
        self.closed = closed
        self.is_closed = False
        self._unblock = unblock
        self._buffer = bytearray()
        self._stage = 0

    def __enter__(self) -> "BlockingStreamResponse":
        return self

    def __exit__(self, *args: object) -> None:
        self.close()

    def close(self) -> None:
        self.is_closed = True
        self.closed.set()
        self._unblock.set()

    def _feed(self, data: bytes) -> None:
        self._buffer.extend(data)

    def read(self, size: int) -> bytes:
        if not self._buffer and self._stage == 0:
            self._stage = 1
            self._feed(b'data: {"choices":[{"delta":{"content":"first"}}]}\n\n')
        elif not self._buffer and self._stage == 1 and not self.is_closed:
            self._stage = 2
            self.entered.set()
            self._unblock.wait(5)
            if not self.is_closed:
                self._feed(
                    b'data: {"choices":[{"delta":{"content":"second"}}]}\n\n'
                    b"data: [DONE]\n\n"
                )
        if not self._buffer:
            return b""
        chunk = bytes(self._buffer[:size])
        del self._buffer[:size]
        return chunk


class BlockingOpener:
    def __init__(self, response: object) -> None:
        self.response = response

    def open(self, *args: object, **kwargs: object) -> object:
        return self.response


class BlockingBodyResponse:
    def __init__(
        self,
        entered: threading.Event,
        unblock: threading.Event,
        closed: threading.Event,
    ) -> None:
        self.entered = entered
        self.unblock = unblock
        self.closed = closed
        self.is_closed = False

    def close(self) -> None:
        self.is_closed = True
        self.closed.set()
        self.unblock.set()

    def read(self, size: int) -> bytes:
        self.entered.set()
        self.unblock.wait(5)
        raise OSError("response closed")


class CancellationTest(unittest.IsolatedAsyncioTestCase):
    async def _wait_event(self, event: threading.Event, timeout: float = 2.0) -> None:
        deadline = time.monotonic() + timeout
        while not event.is_set():
            if time.monotonic() > deadline:
                self.fail("timed out waiting for event")
            await asyncio.sleep(0.01)

    async def _wait_no_http_threads(self, baseline: int, timeout: float = 2.0) -> None:
        deadline = time.monotonic() + timeout
        while True:
            active = [
                thread
                for thread in threading.enumerate()
                if thread.name == "praxo-openaicompat-http" and thread.is_alive()
            ]
            if len(active) <= baseline:
                return
            if time.monotonic() > deadline:
                self.fail("openaicompat worker thread did not exit in time")
            await asyncio.sleep(0.01)

    async def test_cancel_stops_deltas_and_releases_response(self) -> None:
        entered = threading.Event()
        unblock = threading.Event()
        closed = threading.Event()
        response = BlockingStreamResponse(entered, unblock, closed)
        model = OpenAICompatibleModel(
            OpenAIConfig(base_url="http://127.0.0.1:1/v1", model="test")
        )
        model._opener = BlockingOpener(response)
        baseline = sum(
            1
            for thread in threading.enumerate()
            if thread.name == "praxo-openaicompat-http" and thread.is_alive()
        )
        deltas: list[str] = []
        task = asyncio.create_task(
            model.generate_stream(
                Request(messages=[Message(role="user", content="hi")]),
                deltas.append,
            )
        )
        try:
            await self._wait_event(entered)
            self.assertEqual(deltas, ["first"])
            task.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await asyncio.wait_for(task, timeout=2)
            self.assertTrue(closed.is_set())
            self.assertEqual(deltas, ["first"])
            await self._wait_no_http_threads(baseline)
        finally:
            if not task.done():
                task.cancel()
                await asyncio.gather(task, return_exceptions=True)
            unblock.set()

    async def test_cancel_generate_closes_blocking_response(self) -> None:
        entered = threading.Event()
        unblock = threading.Event()
        closed = threading.Event()
        response = BlockingBodyResponse(entered, unblock, closed)
        model = OpenAICompatibleModel(
            OpenAIConfig(base_url="http://127.0.0.1:1/v1", model="test")
        )
        model._opener = BlockingOpener(response)
        baseline = sum(
            1
            for thread in threading.enumerate()
            if thread.name == "praxo-openaicompat-http" and thread.is_alive()
        )
        task = asyncio.create_task(
            model.generate(
                Request(messages=[Message(role="user", content="hi")])
            )
        )
        try:
            await self._wait_event(entered)
            task.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await asyncio.wait_for(task, timeout=2)
            self.assertTrue(closed.is_set())
            await self._wait_no_http_threads(baseline)
        finally:
            if not task.done():
                task.cancel()
                await asyncio.gather(task, return_exceptions=True)
            unblock.set()


class StreamingAgentTest(unittest.IsolatedAsyncioTestCase):
    async def test_agent_streams_deltas(self) -> None:
        class Model:
            async def generate(self, request: Request) -> Response:
                return Response(message=Message(role="assistant", content="hello"))

            async def generate_stream(self, request: Request, on_delta) -> Response:
                on_delta("he")
                on_delta("llo")
                return Response(
                    message=Message(role="assistant", content="hello"),
                    usage=Usage(output_tokens=2),
                )

        deltas: list[str] = []
        agent = Agent(
            AgentOptions(legacy=True, model=Model(), on_delta=deltas.append)
        )
        result = await agent.run(Session(id="s1"), "hi")
        self.assertEqual(result.output, "hello")
        self.assertEqual(deltas, ["he", "llo"])

    async def test_stream_callback_failure_aborts_run(self) -> None:
        class Model:
            async def generate(self, request: Request) -> Response:
                return Response(message=Message(role="assistant", content="done"))

            async def generate_stream(self, request: Request, on_delta) -> Response:
                on_delta("he")
                return Response(
                    message=Message(role="assistant", content="done")
                )

        def fail(delta: str) -> None:
            raise RuntimeError("stream down")

        agent = Agent(AgentOptions(legacy=True, model=Model(), on_delta=fail))
        with self.assertRaisesRegex(RuntimeError, "stream down"):
            await agent.run(Session(id="s1"), "hi")


if __name__ == "__main__":
    unittest.main()
