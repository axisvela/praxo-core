from __future__ import annotations

import asyncio
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3]))

from praxo._delegation_candidate import (
    CandidateDelegationManager, DelegationCandidateError, DelegationInputError, DelegationPolicyDeniedError,
    DelegationResetError, new_root, parse_launch, parse_limits,
)
from praxo.delegation import SubagentStatus
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from scripts.validation.spec04_delegation import evaluate as evaluate_model
from tests.candidate_support import SPEC04

ROOT_DOC = json.loads((SPEC04 / "delegation.json").read_text(encoding="utf-8"))


class PolicyError(RuntimeError):
    pass


class Hook:
    def __init__(self, denied=(), error=False):
        self.denied = set(denied)
        self.error = error

    async def authorize(self, action):
        if self.error:
            raise PolicyError("fixture policy error")
        return Decision(action.tool_name not in self.denied)


class TraceTool:
    def __init__(self, name, counter):
        self.name = name
        self.description = name
        self.counter = counter

    async def invoke(self, arguments):
        self.counter["effects"] += 1
        return "done"


class QuietModel:
    async def generate(self, request):
        return Response(message=Message(role="assistant", content="done"))


def outcome_of(fn_result=None, error=None):
    if error is None:
        return fn_result
    if isinstance(error, DelegationCandidateError):
        return error.reason
    if isinstance(error, asyncio.CancelledError):
        return "cancelled"
    if isinstance(error, PolicyError):
        return "policy-error"
    return str(error)


class TraceHarness:
    def __init__(self, fixture_root, vector_root):
        merged = dict(fixture_root)
        merged.update(vector_root or {})
        limits = parse_limits({
            "childRuns": merged["limits"]["childRuns"],
            "modelCalls": merged["limits"]["modelCalls"],
            "toolCalls": merged["limits"]["toolCalls"],
            "maxDepth": merged["maxDepth"],
        })
        self.counter = {"effects": 0}
        tools = [TraceTool(name, self.counter) for name in merged["tools"]]
        self.root_node = new_root(QuietModel(), tools, merged["delegable"], merged["ceiling"], Hook(merged.get("deniedTools", []), merged.get("policyError", False)), limits)
        self.gate = asyncio.Event()
        self.handles = {}
        self.reservations = {}

    async def run_case(self, steps):
        outcomes = []
        self.manager = CandidateDelegationManager(
            self.root_node, workers=1, capacity=32,
            before_claim=lambda queued: self.gate.wait(),
        )
        self.handles["root"] = self.manager.root
        try:
            for step in steps:
                op = step["op"]
                try:
                    if op == "launch":
                        payload = {"prompt": "fixture", "tools": step.get("tools", [])}
                        for key in ("depth", "limits", "allowNoPolicy"):
                            if key in step:
                                payload[key] = step[key]
                        raw = json.dumps(payload)
                        parent = self.handles.get(step["parent"])
                        if "deniedTools" in step:
                            prompt, scope = parse_launch(raw)
                            handle = self.manager.launch(parent, prompt, scope, Hook(step["deniedTools"]))
                        else:
                            handle = self.manager.launch_json(parent, raw)
                        self.handles[step["id"]] = handle
                        value = "admitted"
                    elif op == "cancel":
                        self.manager.cancel(self.handles[step["id"]])
                        value = "cancelled"
                    elif op in ("reserve", "call"):
                        node = self.handles[step["id"]]._node
                        if step["unit"] == "modelCalls":
                            call = node.prepare_model(object())
                        elif step["unit"] == "toolCalls":
                            call = await node.prepare_tool(step.get("tool"), {})
                        else:
                            raise AssertionError(f"unknown unit {step['unit']}")
                        if op == "reserve":
                            self.reservations[step["reservation"]] = call
                            value = "reserved"
                        else:
                            await call.dispatch()
                            value = "dispatched"
                    elif op == "dispatch":
                        await self.reservations[step["reservation"]].dispatch()
                        value = "dispatched"
                    elif op == "release":
                        self.reservations[step["reservation"]].reservation.release()
                        value = "released"
                    else:
                        raise AssertionError(f"unknown operation {op}")
                except BaseException as error:
                    value = outcome_of(error=error)
                outcomes.append(value)
        finally:
            self.gate.set()
            await self.manager.close(timeout=2)
        return outcomes


class DelegationCandidateVectorTests(unittest.IsolatedAsyncioTestCase):
    async def test_seventeen_traces_match_both_spec_model_and_native_boundaries(self):
        self.assertEqual(len(ROOT_DOC["cases"]), 17)
        for case in ROOT_DOC["cases"]:
            with self.subTest(case=case["id"]):
                model_result = evaluate_model(ROOT_DOC["root"], case)
                self.assertEqual(model_result["outcomes"], [step["expect"] for step in case["steps"]])
                harness = TraceHarness(ROOT_DOC["root"], case.get("root"))
                outcomes = await harness.run_case(case["steps"])
                self.assertEqual(outcomes, model_result["outcomes"], case["id"])
                used = harness.root_node.usage()
                expected = case["expect"]["consumed"]
                self.assertEqual(used, (expected["childRuns"], expected["modelCalls"], expected["toolCalls"]))
                self.assertEqual(harness.counter["effects"], case["expect"]["effects"])

    async def test_strict_serialized_limits_and_launch_envelopes(self):
        valid = {"childRuns": 0, "modelCalls": 1, "toolCalls": 2, "maxDepth": 3}
        self.assertEqual(parse_limits(json.dumps(valid)), parse_limits(valid))
        for key in ("childRuns", "modelCalls", "toolCalls", "maxDepth"):
            for bad in (True, False, -1, 1.5, 1.0, 2147483648, "1", None, [], {}):
                doc = dict(valid, **{key: bad})
                with self.assertRaises(DelegationInputError, msg=f"{key}={bad!r}"):
                    parse_limits(json.dumps(doc))
            missing = {k: v for k, v in valid.items() if k != key}
            with self.assertRaises(DelegationInputError):
                parse_limits(missing)
        for raw in ('{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}', '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3} {}', '{"childRuns":0,"modelCalls":1e0,"toolCalls":2,"maxDepth":3}'):
            with self.assertRaises(DelegationInputError):
                parse_limits(raw)
        for key in ("depth", "maxDepth", "limits", "allowNoPolicy", "parent"):
            with self.assertRaises(DelegationResetError):
                parse_launch(json.dumps({"prompt": "x", "tools": [], key: 0}))
        self.assertEqual(parse_launch('{"prompt":"read","tools":[]}'), ("read", []))


if __name__ == "__main__":
    unittest.main()
