"""Executed inside an isolated venv by test_python_candidate_artifact.py."""

from __future__ import annotations

import asyncio
import copy
import json
from pathlib import Path
import sys
import types

import praxo
import praxo._delegation_candidate as dc
import praxo._portable_candidate as pc
from praxo._candidate_host import CONSUMER_OWNER, build_host
from praxo.agent import Agent, AgentOptions, Session
from praxo.errors import PolicyDeniedError, PolicyError
from praxo.hitl import INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_REJECT, INTERRUPT_RESPOND, InterruptDecision
from praxo.middleware import Middleware
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.portable_config import Bindings, MCPServerBinding, PortableConfigError, load_with_report
from praxo.tool import Registry

site = Path(praxo.__file__).resolve()
assert str(site).startswith(str(Path(sys.prefix).resolve())), (site, sys.prefix)
assert praxo.SPEC_VERSION == "0.4.0", praxo.SPEC_VERSION
assert CONSUMER_OWNER == "praxo-core"

DELEGATION = json.loads(Path("delegation.json").read_text(encoding="utf-8"))
CONFIG = json.loads(Path("configuration.json").read_text(encoding="utf-8"))
CONFIG_MANIFEST = json.loads(Path("config-manifest.json").read_text(encoding="utf-8"))
GOVERNANCE = json.loads(Path("governance-v1.json").read_text(encoding="utf-8"))


class Tool:
    def __init__(self, name, counter):
        self.name = name
        self.description = name
        self.counter = counter

    async def invoke(self, arguments):
        self.counter["effects"] += 1
        return "ok"


class Model:
    def __init__(self, tool=None):
        self.tool = tool
        self.calls = 0

    async def generate(self, request):
        self.calls += 1
        for message in request.messages:
            if message.role == "tool":
                return Response(message=Message(role="assistant", content="done"))
        if self.tool:
            return Response(message=Message(role="assistant", tool_calls=[ToolCall(id="c1", name=self.tool, arguments={})]))
        return Response(message=Message(role="assistant", content="done"))


class Hook:
    def __init__(self, denied=(), error=False):
        self.denied = set(denied)
        self.error = error

    async def authorize(self, action):
        if self.error:
            raise RuntimeError("policy failure")
        return Decision(action.tool_name not in self.denied)


def _outcome(error):
    if isinstance(error, dc.DelegationCandidateError):
        return error.reason
    if isinstance(error, asyncio.CancelledError):
        return "cancelled"
    if isinstance(error, RuntimeError):
        return "policy-error"
    return str(error)


async def replay_delegation(vector):
    merged = dict(DELEGATION["root"])
    merged.update(vector.get("root") or {})
    limits = dc.parse_limits({
        "childRuns": merged["limits"]["childRuns"],
        "modelCalls": merged["limits"]["modelCalls"],
        "toolCalls": merged["limits"]["toolCalls"],
        "maxDepth": merged["maxDepth"],
    })
    counter = {"effects": 0}
    tools = [Tool(name, counter) for name in merged["tools"]]
    node = dc.new_root(Model(), tools, merged["delegable"], merged["ceiling"], Hook(merged.get("deniedTools", []), merged.get("policyError", False)), limits)
    gate = asyncio.Event()
    manager = dc.CandidateDelegationManager(node, workers=1, capacity=32, before_claim=lambda queued: gate.wait())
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
                    parent = handles.get(step["parent"])
                    if step.get("deniedTools"):
                        prompt, scope = dc.parse_launch(json.dumps(payload))
                        handle = manager.launch(parent, prompt, scope, Hook(step["deniedTools"]))
                    else:
                        handle = manager.launch_json(parent, json.dumps(payload))
                    handles[step["id"]] = handle
                    value = "admitted"
                elif op == "cancel":
                    manager.cancel(handles[step["id"]])
                    value = "cancelled"
                elif op in ("reserve", "call"):
                    target = handles[step["id"]]._node
                    call = target.prepare_model(types.SimpleNamespace(messages=[])) if step["unit"] == "modelCalls" else await target.prepare_tool(step.get("tool"), {})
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
                    raise AssertionError(op)
            except BaseException as error:
                value = _outcome(error)
            outcomes.append(value)
    finally:
        gate.set()
        await manager.close(timeout=2)
    assert outcomes == [step["expect"] for step in vector["steps"]], (vector["id"], outcomes)
    assert counter["effects"] == vector["expect"]["effects"], vector["id"]


class FullInstaller:
    def plan(self, identifier, config):
        from praxo.portable_config import ExtensionPlan
        return ExtensionPlan(identifier, "1.0.0", "sha256:fixture")

    def verify(self, plan):
        return True

    def install(self, plan):
        return plan.id

    def activate(self, installed):
        return None

    def cleanup(self, installed):
        return None


async def check_config_manifest():
    for case in CONFIG_MANIFEST["cases"]:
        raw = (Path("portable-fixtures") / case["file"]).read_bytes().replace(
            b'"contractVersion": "0.3.0"', b'"contractVersion": "0.4.0"'
        )
        try:
            document = json.loads(raw)
        except Exception:
            document = {}
        agent = document.get("agent") or {} if isinstance(document, dict) else {}
        base = Bindings(
            model=lambda a, n: Model(),
            tool=lambda name, binding: Tool(name, {"effects": 0}),
            policy=lambda binding: Hook(),
            capabilities=frozenset(agent.get("requirements") or []),
            extension_installer=FullInstaller(),
        )
        servers = document.get("mcpServers") or [] if isinstance(document, dict) else []
        base.mcp_servers = {s["binding"]: MCPServerBinding(s["id"], s["binding"], frozenset(s.get("capabilities") or [])) for s in servers if isinstance(s, dict) and "id" in s}
        created = report = None
        try:
            created, report = await pc.load_candidate(raw, bindings=pc.CandidateBindings(base), allow_no_policy=case.get("hostAllowNoPolicy", False))
            assert case["valid"], case["file"]
            await report.release()
        except PortableConfigError as error:
            assert not case["valid"], (case["file"], error.diagnostics)
            actual = {(item.stage, item.code) for item in error.diagnostics}
            expected = {(item["stage"], item["code"]) for item in case["expect"]}
            assert expected <= actual, (case["file"], expected, actual)


async def check_configuration_cases():
    decisions = {
        "CONFIG_CONTRACT_UNSUPPORTED": "contract-denied",
        "CONFIG_CAPABILITY_UNSUPPORTED": "capability-denied",
        "CONFIG_BINDING_UNRESOLVED": "binding-denied",
        "CONFIG_SCHEMA_INVALID": "schema-denied",
    }
    for case in CONFIG["cases"]:
        document = copy.deepcopy(CONFIG["document"])
        server = document["mcpServers"][0]
        if "required" in case:
            server["required"] = case["required"]
        if "inlineCommand" in case:
            server["command"] = case["inlineCommand"]
        caps = case["hostCapabilities"] if "hostCapabilities" in case else ["final-tool-reauthorization"]
        base = Bindings(model=lambda a, n: Model(), tool=lambda n, b: None, policy=lambda b: Hook(), capabilities=frozenset(caps))
        instance = copy.deepcopy(CONFIG["binding"])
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
                _, report = await pc.load_candidate(raw, bindings=pc.CandidateBindings(base))
            actual = {"decision": "accepted", "skipped": report.skipped_mcp_servers}
            await report.release()
        except PortableConfigError as error:
            actual = {"decision": decisions[error.diagnostics[0].code], "skipped": []}
        assert actual == case["expect"], (case["id"], actual)


def deep_update(target, patch):
    for key, value in patch.items():
        if isinstance(value, dict) and isinstance(target.get(key), dict):
            deep_update(target[key], value)
        else:
            target[key] = value


class GovModel:
    def __init__(self, steps):
        self.steps = list(steps)

    async def generate(self, request):
        step = self.steps.pop(0)
        return Response(message=Message(
            role="assistant", content=step.get("content", ""),
            tool_calls=[ToolCall(id=c["id"], name=c["name"], arguments=c.get("arguments") or {}) for c in step.get("toolCalls") or []],
        ))


class GovPolicy:
    def __init__(self, spec, error_tool=None):
        self.spec = spec
        self.error_tool = error_tool
        self.actions = []

    async def authorize(self, action):
        self.actions.append(action)
        if action.kind == "model.generate":
            return Decision(True)
        if self.error_tool and action.tool_name == self.error_tool:
            raise PolicyError("policy backend unavailable")
        if action.tool_name in set(self.spec.get("denyTools") or []):
            return Decision(False, "candidate deny")
        values = self.spec.get("allowValues") or []
        if self.spec.get("allowNestedPath"):
            current = action.arguments or {}
            for part in self.spec["allowNestedPath"].split("."):
                current = current.get(part) if isinstance(current, dict) else None
            return Decision(current in values)
        if self.spec.get("allowArgument"):
            return Decision((action.arguments or {}).get(self.spec["allowArgument"]) in values)
        return Decision(True)


class GovTool:
    def __init__(self, name, called, names):
        self.name = name
        self.description = name
        self.called = called
        self.names = names

    async def invoke(self, arguments):
        self.called.append(copy.deepcopy(arguments))
        self.names.append(self.name)
        return arguments


async def check_governance():
    common = [v for v in GOVERNANCE["vectors"] if v["scope"] == "common"]
    assert len(common) == 11, len(common)
    for vector in common:
        called, names = [], []
        registry = Registry()
        for name in vector["tools"]:
            registry.register(GovTool(name, called, names))
        policy = GovPolicy(vector.get("policy") or {}, vector.get("policyErrorOnTool"))
        options = AgentOptions(legacy=True, model=GovModel(vector["script"]), tools=registry, policy=policy, max_steps=vector.get("maxSteps") or 8)
        patch, deep_patch, rename = vector.get("beforeToolPatch"), vector.get("beforeToolDeepPatch"), vector.get("beforeToolRename")
        if patch or deep_patch or rename:
            def before_tool(item):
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
            action = vector["interrupt"]
            cb_patch = vector.get("approvalCallbackPatch")

            def decide(interrupt):
                if cb_patch:
                    interrupt.call.arguments.update(cb_patch)
                if action == "approve":
                    return InterruptDecision(INTERRUPT_APPROVE)
                if action == "edit":
                    return InterruptDecision(INTERRUPT_EDIT, arguments=vector.get("interruptArguments") or {})
                return InterruptDecision(INTERRUPT_REJECT, reason="reject")

            options.on_interrupt_decision = decide
        result = error = None
        try:
            result = await Agent(options).run(Session(id="s1"), "go")
        except BaseException as exc:
            error = exc
        expect = vector["expect"]
        outcomes = expect.get("acceptedOutcomes") or [expect]
        def matches(outcome):
            if outcome.get("error"):
                if error is None or (outcome.get("errorCode") and getattr(error, "code", None) != outcome["errorCode"]):
                    return False
            elif error is not None:
                return False
            if outcome.get("output") is not None and (result is None or result.output != outcome["output"]):
                return False
            if len(called) != outcome.get("toolInvocations", 0):
                return False
            if outcome.get("invokedArguments") is not None and called != outcome["invokedArguments"]:
                return False
            return True
        assert any(matches(o) for o in outcomes), (vector["id"], error, called, names)
        if not expect.get("acceptedOutcomes"):
            if expect.get("invokedToolNames") is not None:
                assert names == expect["invokedToolNames"], vector["id"]
            if "lastAuthorizedToolName" in expect:
                tools = [a.tool_name for a in policy.actions if a.kind == "tool.invoke"]
                assert (tools[-1] if tools else None) == expect["lastAuthorizedToolName"], vector["id"]


async def check_first_party_host():
    config = json.loads(Path("example.catalog-read.json").read_text(encoding="utf-8"))
    config["contractVersion"] = "0.4.0"
    counter = {"effects": 0}
    tool = Tool("catalog.lookup", counter)
    base = Bindings(
        model=lambda a, n: Model("catalog.lookup"), tool=lambda n, b: tool,
        policy=lambda b: Hook(), capabilities=frozenset({"final-tool-reauthorization"}),
    )
    limits = dc.parse_limits({"childRuns": 1, "modelCalls": 8, "toolCalls": 4, "maxDepth": 1})
    host = await build_host(json.dumps(config).encode(), bindings=pc.CandidateBindings(base), limits=limits, delegable=["catalog.lookup"])
    try:
        assert host.consumer_owner == "praxo-core"
        child = await host.launch_child(host.root_handle, json.dumps({"prompt": "lookup", "tools": ["catalog.lookup"]}).encode())
        assert (await host.wait_child(child)) == "done"
        assert counter["effects"] == 1, counter
    finally:
        await host.close(timeout=5)


async def main():
    for vector in DELEGATION["cases"]:
        await replay_delegation(vector)
    await check_configuration_cases()
    await check_config_manifest()
    await check_governance()
    await check_first_party_host()
    print("python-candidate-artifact-ok")


asyncio.run(main())
