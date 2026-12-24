"""Python native 0.4.0 delegation/config replay used by cross-implementation comparison."""

from __future__ import annotations

import asyncio
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "language" / "python"))

from praxo._delegation_candidate import (  # noqa: E402
    CandidateDelegationManager, DelegationCandidateError, new_root, parse_launch, parse_limits,
)
from praxo._portable_candidate import CandidateBindings, load_candidate  # noqa: E402
from praxo.model import Message, Response  # noqa: E402
from praxo.policy import Decision  # noqa: E402
from praxo.portable_config import MCPServerBinding, PortableConfigError, load_with_report  # noqa: E402

SPEC04 = ROOT / "spec/proposals/0.4.0"


class _Tool:
    def __init__(self, name, counter):
        self.name = name
        self.description = name
        self.counter = counter

    async def invoke(self, arguments):
        self.counter["effects"] += 1
        return "done"


class _Model:
    async def generate(self, request):
        return Response(message=Message(role="assistant", content="done"))


class _Policy:
    def __init__(self, denied=(), error=False):
        self.denied = set(denied)
        self.error = error

    async def authorize(self, action):
        if self.error:
            raise RuntimeError("fixture policy error")
        return Decision(action.tool_name not in self.denied)


def _outcome(value=None, error=None):
    if error is None:
        return value
    if isinstance(error, DelegationCandidateError):
        return error.reason
    if isinstance(error, asyncio.CancelledError):
        return "cancelled"
    if isinstance(error, RuntimeError):
        return "policy-error"
    return str(error)


async def replay_case(root, vector):
    merged = dict(root)
    merged.update(vector.get("root") or {})
    limits = parse_limits({
        "childRuns": merged["limits"]["childRuns"],
        "modelCalls": merged["limits"]["modelCalls"],
        "toolCalls": merged["limits"]["toolCalls"],
        "maxDepth": merged["maxDepth"],
    })
    counter = {"effects": 0}
    tools = [_Tool(name, counter) for name in merged["tools"]]
    node = new_root(_Model(), tools, merged["delegable"], merged["ceiling"], _Policy(merged.get("deniedTools", []), merged.get("policyError", False)), limits)
    gate = asyncio.Event()
    manager = CandidateDelegationManager(node, workers=1, capacity=32, before_claim=lambda queued: gate.wait())
    handles = {"root": manager.root}
    reservations = {}
    outcomes = []
    try:
        for step in vector["steps"]:
            op = step["op"]
            try:
                if op == "launch":
                    payload = {"prompt": "fixture", "tools": step.get("tools", [])}
                    for key in ("depth", "limits", "allowNoPolicy"):
                        if key in step:
                            payload[key] = step[key]
                    raw = json.dumps(payload)
                    parent = handles.get(step["parent"])
                    if step.get("deniedTools"):
                        prompt, scope = parse_launch(raw)
                        handle = manager.launch(parent, prompt, scope, _Policy(step["deniedTools"]))
                    else:
                        handle = manager.launch_json(parent, raw)
                    handles[step["id"]] = handle
                    value = "admitted"
                elif op == "cancel":
                    manager.cancel(handles[step["id"]])
                    value = "cancelled"
                elif op in ("reserve", "call"):
                    target = handles[step["id"]]._node
                    if step["unit"] == "modelCalls":
                        call = target.prepare_model(object())
                    elif step["unit"] == "toolCalls":
                        call = await target.prepare_tool(step.get("tool"), {})
                    else:
                        raise ValueError(step["unit"])
                    if op == "reserve":
                        reservations[step["reservation"]] = call
                        value = "reserved"
                    else:
                        await call.dispatch()
                        value = "dispatched"
                elif op == "dispatch":
                    await reservations[step["reservation"]].dispatch()
                    value = "dispatched"
                elif op == "release":
                    reservations[step["reservation"]].reservation.release()
                    value = "released"
                else:
                    raise ValueError(op)
            except BaseException as error:
                value = _outcome(error=error)
            outcomes.append(value)
    finally:
        gate.set()
        await manager.close(timeout=2)
    return {"id": vector["id"], "outcomes": outcomes, "consumed": list(node.usage()), "effects": counter["effects"]}


async def config_results():
    fixture = json.loads((SPEC04 / "configuration.json").read_text(encoding="utf-8"))
    decisions = {
        "CONFIG_CONTRACT_UNSUPPORTED": "contract-denied",
        "CONFIG_CAPABILITY_UNSUPPORTED": "capability-denied",
        "CONFIG_BINDING_UNRESOLVED": "binding-denied",
        "CONFIG_SCHEMA_INVALID": "schema-denied",
    }
    out = []
    for case in fixture["cases"]:
        document = json.loads(json.dumps(fixture["document"]))
        server = document["mcpServers"][0]
        if "required" in case:
            server["required"] = case["required"]
        if "inlineCommand" in case:
            server["command"] = case["inlineCommand"]
        base = BindingsForCase(case).build()
        instance = json.loads(json.dumps(fixture["binding"]))
        if case["bindings"] == "mismatched":
            instance["id"] = "wrong.server.v1"
        elif case["bindings"] == "missing-capability":
            instance["capabilities"] = ["tools.list"]
        if case["bindings"] != "absent":
            base.mcp_servers = {instance["binding"]: MCPServerBinding(instance["id"], instance["binding"], frozenset(instance["capabilities"]))}
        try:
            raw = json.dumps(document).encode()
            if case.get("installedContract") == "0.3.0":
                _, report = load_with_report(raw, bindings=base)
            else:
                _, report = await load_candidate(raw, bindings=CandidateBindings(base))
            result = {"decision": "accepted", "skipped": report.skipped_mcp_servers}
            await report.release()
        except PortableConfigError as error:
            result = {"decision": decisions[error.diagnostics[0].code], "skipped": []}
        out.append({"id": case["id"], "result": result})
    return out


class BindingsForCase:
    def __init__(self, case):
        self.case = case

    def build(self):
        from praxo.portable_config import Bindings

        def no_tool(name, binding):
            raise ValueError("no tool bound")

        return Bindings(
            model=lambda adapter, name: _Model(),
            tool=no_tool,
            policy=lambda binding: _Policy(),
            capabilities=frozenset(self.case["hostCapabilities"] if "hostCapabilities" in self.case else ["final-tool-reauthorization"]),
        )


def main():
    fixture = json.loads((SPEC04 / "delegation.json").read_text(encoding="utf-8"))
    traces = asyncio.run(_all_traces(fixture))
    configs = asyncio.run(config_results())
    json.dump({"delegation": traces, "configuration": configs}, sys.stdout, sort_keys=True)


async def _all_traces(fixture):
    return [await replay_case(fixture["root"], vector) for vector in fixture["cases"]]


if __name__ == "__main__":
    main()
