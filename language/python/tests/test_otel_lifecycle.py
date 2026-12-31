from __future__ import annotations

import asyncio
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import (
    LIFECYCLE_END,
    LIFECYCLE_MODEL_ACTION,
    LIFECYCLE_MODEL_ATTEMPT,
    LIFECYCLE_POLICY,
    LIFECYCLE_PRIVACY_EXCLUDED,
    LIFECYCLE_RUN,
    LIFECYCLE_START,
    LIFECYCLE_TOOL_ACTION,
    LIFECYCLE_TOOL_ATTEMPT,
    Agent,
    AgentOptions,
    Decision,
    FuncHook,
    Session,
    ToolScope,
    ToolScopeMode,
    TraceContext,
    current_trace_context,
    use_trace_context,
)
from praxo.adapters.otel import (
    InvalidTraceParentError,
    Lifecycle,
    LifecycleOptions,
    W3CPropagator,
)
from praxo.errors import PolicyDeniedError, PraxoError
from praxo.model import Message, Response, ToolCall
from praxo.tool import Registry


class Capture:
    def __init__(self, status: int = 200, body: bytes = b"") -> None:
        self.status = status
        self.body = body
        self.calls: list[tuple[str, dict[str, str], bytes]] = []

    def __call__(self, url, headers, body):
        self.calls.append((url, headers, body))
        return self.status, self.body


class ScriptModel:
    def __init__(self, tool_call: bool = True, error: BaseException | None = None):
        self.tool_call = tool_call
        self.error = error
        self.calls = 0

    async def generate(self, request):
        self.calls += 1
        await asyncio.sleep(0.001)
        if self.error is not None:
            raise self.error
        if self.tool_call and self.calls == 1:
            return Response(
                message=Message(
                    role="assistant",
                    tool_calls=[
                        ToolCall(id="c1", name="echo", arguments={"value": "x"})
                    ],
                )
            )
        return Response(message=Message(role="assistant", content="done"))


class EchoTool:
    name = "echo"
    description = "echo"

    async def invoke(self, arguments):
        await asyncio.sleep(0.001)
        return "ok"


class RecordingObserver:
    def __init__(self) -> None:
        self.events = []

    def observe_lifecycle(self, event) -> None:
        self.events.append(event)


def make_agent(observer=None, model=None, tools=None, policy=None, **kwargs):
    registry = Registry() if tools is None else tools
    if len(registry) == 0:
        registry.register(EchoTool())
    return Agent(
        AgentOptions(
            model=model or ScriptModel(),
            tools=registry,
            policy=policy or FuncHook(lambda action: Decision(True)),
            scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
            lifecycle=observer,
            **kwargs,
        )
    )


def span_attrs(span):
    return {
        item["key"]: item["value"]["stringValue"] for item in span["attributes"]
    }


def by_name(spans):
    grouped: dict[str, list[dict]] = {}
    for span in spans:
        grouped.setdefault(span["name"], []).append(span)
    return grouped


class CoreLifecycleObserverTest(unittest.IsolatedAsyncioTestCase):
    async def test_observer_records_governed_execution(self) -> None:
        observer = RecordingObserver()
        tools = Registry()
        tools.register(EchoTool())
        agent = make_agent(observer=observer, tools=tools)
        await agent.run(Session(id="session-1"), "run")
        counts: dict[str, int] = {}
        for event in observer.events:
            key = f"{event.kind}:{event.phase}:{event.outcome}"
            counts[key] = counts.get(key, 0) + 1
            self.assertTrue(event.run_id and event.root_run_id)
            self.assertEqual(event.session_id, "session-1")
        for key in (
            "run:start:",
            "run:end:completed",
            "modelAction:start:",
            "modelAction:end:completed",
            "modelAttempt:start:",
            "modelAttempt:end:completed",
            "toolAction:start:",
            "toolAction:end:completed",
            "toolAttempt:start:",
            "toolAttempt:end:completed",
            "policy:start:",
            "policy:end:completed",
        ):
            self.assertGreater(counts.get(key, 0), 0, key)
        policy_action = ""
        model_action = ""
        tool_action = ""
        for event in observer.events:
            if event.kind == LIFECYCLE_POLICY and event.action_id:
                policy_action = event.action_id
            if event.kind == LIFECYCLE_MODEL_ACTION and event.action_id:
                model_action = event.action_id
            if event.kind == LIFECYCLE_TOOL_ACTION and event.action_id:
                tool_action = event.action_id
        self.assertTrue(policy_action and model_action and tool_action)
        self.assertIn(policy_action, (model_action, tool_action))
        run_start = next(
            e for e in observer.events
            if e.kind == LIFECYCLE_RUN and e.phase == LIFECYCLE_START
        )
        run_end = next(
            e for e in observer.events
            if e.kind == LIFECYCLE_RUN and e.phase == LIFECYCLE_END
        )
        self.assertEqual(run_start.run_id, run_end.run_id)
        self.assertEqual(run_end.attempt_id, "")

    async def test_policy_denial_outcome_and_error_class(self) -> None:
        observer = RecordingObserver()
        agent = make_agent(
            observer=observer,
            policy=FuncHook(lambda action: Decision(False, "blocked")),
        )
        with self.assertRaises(PolicyDeniedError):
            await agent.run(Session(id="session-1"), "run")
        denied = [
            event for event in observer.events
            if event.outcome == "policy-denied" and event.error is not None
        ]
        self.assertTrue(any(event.kind == LIFECYCLE_RUN for event in denied))
        self.assertTrue(any(event.kind == LIFECYCLE_POLICY for event in denied))
        self.assertTrue(
            all(
                event.error.code == "AGENT_POLICY_DENIED"
                and event.error.category == "governance"
                for event in denied
            )
        )

    async def test_startup_failure_emits_no_run_events(self) -> None:
        observer = RecordingObserver()

        class FailingModel:
            async def generate(self, request):
                raise AssertionError("must not run")

        agent = Agent(
            AgentOptions(
                legacy=True,
                model=FailingModel(),
                lifecycle=observer,
            )
        )
        original_before = agent._before_run

        async def fail_before(state, entered):
            raise RuntimeError("startup failed")

        agent._before_run = fail_before
        with self.assertRaises(RuntimeError):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(observer.events, [])


class OtelLifecycleTest(unittest.IsolatedAsyncioTestCase):
    async def test_records_topology_durations_metrics_and_privacy(self) -> None:
        capture = Capture()
        observer = Lifecycle(transport=capture)
        tools = Registry()
        tools.register(EchoTool())
        agent = make_agent(observer=observer, tools=tools)
        remote = TraceContext(
            trace_id="0123456789abcdef0123456789abcdef",
            span_id="0123456789abcdef",
            flags="01",
            tracestate="vendor=value",
        )
        with use_trace_context(remote):
            await agent.run(Session(id="session-1"), "go")
        spans = by_name(observer.spans)
        for name in (
            "agent.run",
            "policy.evaluate",
            "model.generate",
            "model.attempt",
            "tool.invoke",
            "tool.attempt",
        ):
            self.assertIn(name, spans)
        run = spans["agent.run"][0]
        self.assertEqual(run["traceId"], remote.trace_id)
        self.assertEqual(run["parentSpanId"], remote.span_id)
        self.assertEqual(run.get("traceState"), "vendor=value")
        self.assertEqual(
            spans["model.generate"][0]["parentSpanId"], run["spanId"]
        )
        self.assertEqual(
            spans["model.attempt"][0]["parentSpanId"],
            spans["model.generate"][0]["spanId"],
        )
        tool_action = spans["tool.invoke"][0]
        self.assertEqual(tool_action["parentSpanId"], run["spanId"])
        self.assertEqual(
            spans["tool.attempt"][0]["parentSpanId"], tool_action["spanId"]
        )
        for span in observer.spans:
            self.assertGreaterEqual(
                int(span["endTimeUnixNano"]), int(span["startTimeUnixNano"])
            )
            attrs = span_attrs(span)
            for key in (
                "praxo.session.id",
                "praxo.run.id",
                "praxo.root_run.id",
                "praxo.parent_run.id",
                "praxo.action.id",
                "praxo.attempt.id",
            ):
                self.assertNotIn(key, attrs)
            for excluded in LIFECYCLE_PRIVACY_EXCLUDED:
                self.assertNotIn(excluded, attrs)
                self.assertNotIn("praxo." + excluded, attrs)
        run_attrs = span_attrs(run)
        self.assertEqual(run_attrs["praxo.outcome"], "completed")
        self.assertEqual(run_attrs["praxo.lifecycle.mode"], "lifecycle-v1")
        self.assertEqual(run["status"]["code"], 1)
        metric_names = [point["name"] for point in observer.metrics]
        for name in (
            "praxo.execution.runs",
            "praxo.execution.run.duration",
            "praxo.execution.attempts",
        ):
            self.assertIn(name, metric_names)
        self.assertNotIn("praxo.execution.failures", metric_names)
        for point in observer.metrics:
            self.assertLessEqual(
                set(point["labels"]),
                {"outcome", "code", "category", "operation", "kind"},
            )
            self.assertNotIn("run", point["labels"])
            self.assertNotIn("session", point["labels"])
        self.assertEqual(observer.active_count, 0)
        await observer.flush()
        self.assertEqual([call[0] for call in capture.calls], [
            "http://127.0.0.1:4318/v1/traces",
            "http://127.0.0.1:4318/v1/metrics",
        ])
        traces = json.loads(capture.calls[0][2])
        exported = traces["resourceSpans"][0]["scopeSpans"][0]["spans"]
        self.assertEqual(len(exported), len(observer.spans))
        metrics = json.loads(capture.calls[1][2])
        names = [
            metric["name"]
            for metric in metrics["resourceMetrics"][0]["scopeMetrics"][0][
                "metrics"
            ]
        ]
        self.assertNotIn("praxo.execution.failures", names)
        self.assertNotIn("praxo.run.id", capture.calls[0][2].decode())
        self.assertNotIn(b"prompt", capture.calls[0][2])

    async def test_correlation_opt_in_and_policy_denied_status(self) -> None:
        observer = Lifecycle(include_correlation_ids=True)
        agent = make_agent(
            observer=observer,
            policy=FuncHook(lambda action: Decision(False, "blocked")),
        )
        with self.assertRaises(PolicyDeniedError):
            await agent.run(Session(id="session-1"), "go")
        spans = by_name(observer.spans)
        run = spans["agent.run"][0]
        attrs = span_attrs(run)
        self.assertEqual(attrs["praxo.outcome"], "policy-denied")
        self.assertEqual(attrs["praxo.session.id"], "session-1")
        self.assertTrue(attrs["praxo.run.id"])
        self.assertEqual(run["status"]["code"], 0)
        policy = spans["policy.evaluate"][0]
        policy_attrs = span_attrs(policy)
        self.assertEqual(policy_attrs["praxo.outcome"], "policy-denied")
        self.assertEqual(policy_attrs["praxo.error.code"], "AGENT_POLICY_DENIED")
        self.assertEqual(policy_attrs["praxo.error.category"], "governance")
        self.assertEqual(policy["status"]["code"], 0)

    async def test_failure_status_and_attempt_metric_labels(self) -> None:
        observer = Lifecycle()
        agent = make_agent(
            observer=observer,
            model=ScriptModel(tool_call=False, error=RuntimeError("secret body")),
        )
        with self.assertRaises(RuntimeError):
            await agent.run(Session(id="session-1"), "go")
        spans = by_name(observer.spans)
        self.assertEqual(spans["agent.run"][0]["status"]["code"], 2)
        self.assertNotIn("secret body", json.dumps(observer.spans))
        attempt = spans["model.attempt"][0]
        attrs = span_attrs(attempt)
        self.assertEqual(attrs["praxo.outcome"], "failed")
        self.assertTrue(attrs["praxo.error.code"])
        self.assertEqual(attempt["status"]["code"], 2)
        self.assertTrue(
            any(
                point["name"] == "praxo.execution.attempts"
                and point["labels"]["kind"] == LIFECYCLE_MODEL_ATTEMPT
                and point["labels"]["outcome"] == "failed"
                for point in observer.metrics
            )
        )

    async def test_links_propagation_and_invalid_headers_fail_closed(self) -> None:
        link = TraceContext(
            trace_id="11111111111111111111111111111111",
            span_id="1111111111111111",
            flags="01",
        )
        observer = Lifecycle(links=lambda event: [link] if event.kind == LIFECYCLE_RUN else [])
        agent = make_agent(observer=observer, model=ScriptModel(tool_call=False))
        await agent.run(Session(id="session-1"), "go")
        run_span = by_name(observer.spans)["agent.run"][0]
        self.assertEqual(run_span["links"][0]["traceId"], link.trace_id)
        propagator = W3CPropagator()
        remote = TraceContext(
            trace_id="0123456789abcdef0123456789abcdef",
            span_id="0123456789abcdef",
            flags="01",
            tracestate="vendor=value,other=two",
        )
        headers = propagator.inject(remote)
        self.assertEqual(
            headers["traceparent"],
            "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        )
        self.assertEqual(headers["tracestate"], "vendor=value,other=two")
        self.assertNotIn("baggage", headers)
        extracted = propagator.extract(
            {**headers, "baggage": "tenant=secret"}
        )
        self.assertIsNotNone(extracted)
        self.assertEqual(extracted.trace_id, remote.trace_id)
        self.assertEqual(extracted.span_id, remote.span_id)
        self.assertEqual(extracted.tracestate, "vendor=value,other=two")
        self.assertEqual(propagator.inject(), {})
        with propagator.use(headers) as active:
            self.assertEqual(current_trace_context(), active)
        self.assertIsNone(current_trace_context())
        for bad in (
            {"traceparent": "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01"},
            {"traceparent": "00-" + "0" * 32 + "-0123456789abcdef-01"},
            {"traceparent": "00-" + "0" * 31 + "1-" + "0" * 16 + "-01"},
            {"traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01", "tracestate": "vendor=one,vendor=two"},
            {"traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01\n"},
        ):
            with self.assertRaises(InvalidTraceParentError):
                propagator.extract(bad)

    async def test_legacy_event_projection_dedup(self) -> None:
        capture = Capture()
        observer = Lifecycle(transport=capture)
        tools = Registry()
        tools.register(EchoTool())
        agent = make_agent(observer=observer, tools=tools)
        agent._execution_options.events = observer
        await agent.run(Session(id="session-1"), "go")
        await observer.flush()
        trace_bodies = [
            body for url, _, body in capture.calls if url.endswith("/v1/traces")
        ]
        self.assertEqual(len(trace_bodies), 1)
        exported = json.loads(trace_bodies[0])["resourceSpans"][0][
            "scopeSpans"
        ][0]["spans"]
        names = {span["name"] for span in exported}
        self.assertNotIn("praxo.run.started", names)
        self.assertNotIn("praxo.run.completed", names)
        self.assertNotIn("praxo.tool.call", names)
        self.assertIn("agent.run", names)
        metric_bodies = [
            body for url, _, body in capture.calls if url.endswith("/v1/metrics")
        ]
        metrics = json.loads(metric_bodies[0])["resourceMetrics"][0][
            "scopeMetrics"
        ][0]["metrics"]
        metric_names = {metric["name"] for metric in metrics}
        self.assertNotIn("praxo.execution.failures", metric_names)
        self.assertEqual(observer.metrics and {p["name"] for p in observer.metrics}, {
            "praxo.execution.runs",
            "praxo.execution.run.duration",
            "praxo.execution.attempts",
        })

    async def test_mode_validation_and_failed_flush(self) -> None:
        with self.assertRaises(PraxoError):
            Lifecycle(LifecycleOptions(mode="legacy"))
        observer = Lifecycle(transport=Capture(status=503, body=b"down"))
        agent = make_agent(observer=observer, model=ScriptModel(tool_call=False))
        await agent.run(Session(id="session-1"), "go")
        with self.assertRaises(PraxoError):
            await observer.flush()


if __name__ == "__main__":
    unittest.main()
