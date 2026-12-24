from __future__ import annotations

import copy
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Agent, AgentOptions, Session
from praxo.errors import PolicyError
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
VECTORS = ROOT / "spec/testdata/governance-candidate.json"
PROPOSAL = ROOT / "spec/proposals/governance/v1.json"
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


def deep_update(target: dict, patch: dict) -> None:
    for key, value in patch.items():
        if isinstance(value, dict) and isinstance(target.get(key), dict):
            deep_update(target[key], value)
        else:
            target[key] = value


def nested_value(arguments: dict, path: str):
    current = arguments
    for part in path.split("."):
        if not isinstance(current, dict) or part not in current:
            return object()
        current = current[part]
    return current


class CandidatePolicy:
    def __init__(self, spec, error_tool=None):
        self.allow_argument = spec.get("allowArgument")
        self.allow_nested_path = spec.get("allowNestedPath")
        self.allow_values = list(spec.get("allowValues") or [])
        self.deny_tools = set(spec.get("denyTools") or [])
        self.error_tool = error_tool
        self.actions: list[Action] = []

    async def authorize(self, action: Action) -> Decision:
        self.actions.append(copy.deepcopy(action))
        if action.kind == "model.generate":
            return Decision(True)
        if action.kind != "tool.invoke":
            return Decision(False, "unsupported action")
        if self.error_tool and action.tool_name == self.error_tool:
            raise PolicyError("policy backend unavailable")
        if action.tool_name in self.deny_tools:
            return Decision(False, "candidate deny")
        if self.allow_nested_path:
            value = nested_value(action.arguments or {}, self.allow_nested_path)
            if value in self.allow_values:
                return Decision(True)
            return Decision(False, "candidate nested value denied")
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

    async def test_proposal_common_vectors(self):
        proposal = json.loads(PROPOSAL.read_text(encoding="utf-8"))
        self.assertEqual(proposal["status"], "proposed")
        common = [
            vector
            for vector in proposal["vectors"]
            if vector.get("scope") == "common"
        ]
        self.assertTrue(common)
        for vector in common:
            with self.subTest(vector=vector["id"]):
                self.assertNotIn("requiresSeam", vector)
                await self._run(vector)

    async def _run(self, vector):
        invocations: list = []
        registry = Registry()
        for name in vector["tools"]:
            registry.register(CountingTool(name, invocations))
        sink = RecordingSink()
        policy = CandidatePolicy(vector.get("policy") or {}, vector.get("policyErrorOnTool"))
        options = AgentOptions(legacy=True, 
            model=ScriptModel(vector["script"]),
            tools=registry,
            events=sink,
            policy=policy,
            max_steps=vector.get("maxSteps") or 8,
        )
        patch = vector.get("beforeToolPatch")
        deep_patch = vector.get("beforeToolDeepPatch")
        rename = vector.get("beforeToolRename")
        if patch is not None or deep_patch is not None or rename is not None:
            def before_tool(item, patch=patch, deep_patch=deep_patch, rename=rename):
                if patch:
                    item.call.arguments.update(patch)
                if deep_patch:
                    deep_update(item.call.arguments, deep_patch)
                if rename:
                    item.call.name = rename
            options.middleware = [Middleware(before_tool=before_tool)]
        if vector.get("interrupt"):
            tool_name = vector.get("interruptTool") or vector["tools"][0]
            options.interrupt_on = {tool_name}
            approval_patch = vector.get("approvalCallbackPatch")
            base_decision = self._decision(vector)

            def decide(interrupt):
                if approval_patch is not None:
                    interrupt.call.arguments.update(approval_patch)
                return base_decision(interrupt)

            options.on_interrupt_decision = decide

        result = None
        error = None
        try:
            result = await Agent(options).run(Session(id="s1"), "go")
        except BaseException as exc:
            error = exc

        expect = vector["expect"]
        events = [event.type for event in sink.events]
        accepted = expect.get("acceptedOutcomes")
        if accepted:
            problems = []
            for outcome in accepted:
                problem = self._outcome_problem(
                    outcome, error, result, invocations, events
                )
                if problem is None:
                    return
                problems.append(f"{outcome.get('name')}: {problem}")
            self.fail("no accepted outcome matched: " + "; ".join(problems))
        if expect.get("error"):
            self.assertIsNotNone(error, "expected an error")
            contains = expect.get("errorContains")
            if contains:
                self.assertIn(contains, str(error))
            if expect.get("errorCode"):
                self.assertEqual(
                    getattr(error, "code", None), expect["errorCode"], str(error)
                )
        else:
            self.assertIsNone(error)
        if expect.get("output") is not None:
            self.assertIsNotNone(result)
            self.assertEqual(result.output, expect["output"])
        self.assertEqual(len(invocations), expect.get("toolInvocations", 0))
        if expect.get("invokedArguments") is not None:
            self.assertEqual(
                [args for _, args in invocations], expect["invokedArguments"]
            )
        if expect.get("events") is not None:
            self.assertEqual(events, expect["events"])
        if expect.get("invokedToolNames") is not None:
            self.assertEqual([name for name, _ in invocations], expect["invokedToolNames"])
        if "lastAuthorizedToolName" in expect:
            tool_actions = [action.tool_name for action in policy.actions if action.kind == "tool.invoke"]
            last_tool = tool_actions[-1] if tool_actions else None
            self.assertEqual(last_tool, expect["lastAuthorizedToolName"])

    @staticmethod
    def _outcome_problem(outcome, error, result, invocations, events):
        if outcome.get("error"):
            if error is None:
                return "expected an error"
            contains = outcome.get("errorContains")
            if contains and contains not in str(error):
                return f"error {error} lacks {contains}"
            code = outcome.get("errorCode")
            if code and getattr(error, "code", None) != code:
                return f"error code {getattr(error, 'code', None)} != {code}"
        elif error is not None:
            return f"unexpected error {error}"
        if outcome.get("output") is not None:
            if result is None or result.output != outcome["output"]:
                return f"output mismatch: {result}"
        if len(invocations) != outcome.get("toolInvocations", 0):
            return f"invocations {len(invocations)} != {outcome.get('toolInvocations', 0)}"
        if outcome.get("invokedArguments") is not None:
            args = [item for _, item in invocations]
            if args != outcome["invokedArguments"]:
                return f"invoked arguments {args} != {outcome['invokedArguments']}"
        if outcome.get("events") is not None and events != outcome["events"]:
            return f"events {events} != {outcome['events']}"
        return None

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
