from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Agent, AgentOptions, Session
from praxo.event import Event
from praxo.hitl import (
    INTERRUPT_APPROVE,
    INTERRUPT_EDIT,
    INTERRUPT_REJECT,
    INTERRUPT_RESPOND,
    InterruptDecision,
)
from praxo.middleware import Middleware
from praxo.model import Message, Response, ToolCall
from praxo.policy import Action, Decision
from praxo.tool import Registry


ROOT = Path(__file__).resolve().parents[3]
VECTORS = ROOT / "internal/spec/testdata/governance-candidate.json"
SUPPORTED_SEAMS: set[str] = set()
SEAM_REASON = {
    "on-tool-call": "python has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization",
}


class ScriptModel:
    def __init__(self, steps):
        self.steps = list(steps)

    async def generate(self, request):
        if not self.steps:
            raise RuntimeError("governance candidate: script exhausted")
        step = self.steps.pop(0)
        calls = [
            ToolCall(
                id=call["id"],
                name=call["name"],
                arguments=call.get("arguments") or {},
            )
            for call in step.get("toolCalls") or []
        ]
        return Response(
            message=Message(
                role="assistant",
                content=step.get("content", ""),
                tool_calls=calls,
            )
        )


class CandidatePolicy:
    def __init__(self, spec):
        self.allow_argument = spec.get("allowArgument")
        self.allow_values = list(spec.get("allowValues") or [])
        self.deny_tools = set(spec.get("denyTools") or [])
        self.actions: list[Action] = []

    async def authorize(self, action: Action) -> Decision:
        self.actions.append(action)
        if action.kind == "model.generate":
            return Decision(True)
        if action.kind != "tool.invoke":
            return Decision(False, "unsupported action")
        if action.tool_name in self.deny_tools:
            return Decision(False, "candidate deny")
        if self.allow_argument:
            value = (action.arguments or {}).get(self.allow_argument)
            if value in self.allow_values:
                return Decision(True)
            return Decision(False, "candidate value denied")
        return Decision(True)


class CountingTool:
    def __init__(self, name: str, invocations: list):
        self.name = name
        self.description = name
        self.invocations = invocations

    async def invoke(self, arguments):
        self.invocations.append((self.name, dict(arguments)))
        return arguments


class RecordingSink:
    def __init__(self):
        self.events: list[Event] = []

    async def emit(self, event: Event) -> None:
        self.events.append(event)


class GovernanceCandidateTest(unittest.IsolatedAsyncioTestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture = json.loads(VECTORS.read_text(encoding="utf-8"))

    def test_unsupported_seams_are_explicit(self):
        declared = set(self.fixture.get("seams", {}))
        required = {vector["requiresSeam"] for vector in self.fixture["vectors"] if vector.get("requiresSeam")}
        self.assertTrue(required <= declared)
        for seam in required - SUPPORTED_SEAMS:
            self.assertIn(seam, SEAM_REASON)

    async def test_vectors(self):
        for vector in self.fixture["vectors"]:
            with self.subTest(vector=vector["id"]):
                seam = vector.get("requiresSeam")
                if seam and seam not in SUPPORTED_SEAMS:
                    self.skipTest(SEAM_REASON[seam])
                await self._run(vector)

    async def _run(self, vector):
        invocations: list = []
        registry = Registry()
        for name in vector["tools"]:
            registry.register(CountingTool(name, invocations))
        sink = RecordingSink()
        policy = CandidatePolicy(vector.get("policy") or {})
        options = AgentOptions(legacy=True, 
            model=ScriptModel(vector["script"]),
            tools=registry,
            events=sink,
            policy=policy,
            max_steps=vector.get("maxSteps") or 8,
        )
        patch = vector.get("beforeToolPatch")
        if patch is not None:
            options.middleware = [
                Middleware(before_tool=lambda item, patch=patch: item.call.arguments.update(patch))
            ]
        if vector.get("interrupt"):
            tool_name = vector.get("interruptTool") or vector["tools"][0]
            options.interrupt_on = {tool_name}
            options.on_interrupt_decision = self._decision(vector)

        result = None
        error = None
        try:
            result = await Agent(options).run(Session(id="s1"), "go")
        except BaseException as exc:
            error = exc

        expect = vector["expect"]
        if expect.get("error"):
            self.assertIsNotNone(error, "expected an error")
            contains = expect.get("errorContains")
            if contains:
                self.assertIn(contains, str(error))
        else:
            self.assertIsNone(error)
        if expect.get("output") is not None:
            self.assertIsNotNone(result)
            self.assertEqual(result.output, expect["output"])
        self.assertEqual(len(invocations), expect.get("toolInvocations", 0))
        if expect.get("events") is not None:
            self.assertEqual([event.type for event in sink.events], expect["events"])

    @staticmethod
    def _decision(vector):
        def handler(interrupt):
            action = vector["interrupt"]
            if action == "approve":
                return InterruptDecision(INTERRUPT_APPROVE)
            if action == "edit":
                return InterruptDecision(
                    INTERRUPT_EDIT, arguments=vector.get("interruptArguments") or {}
                )
            if action == "reject":
                return InterruptDecision(INTERRUPT_REJECT, reason="candidate reject")
            if action == "respond":
                return InterruptDecision(INTERRUPT_RESPOND, response="human answer")
            raise ValueError(f"unknown interrupt {action!r}")

        return handler


if __name__ == "__main__":
    unittest.main()
