import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
SPEC04 = ROOT / "spec" / "proposals" / "0.4.0"

POSITIVE_SCRIPT = r'''
import asyncio
import json
from pathlib import Path
import sys
import types

import praxo
import praxo._delegation_candidate as dc
import praxo._portable_candidate as pc
from praxo.agent import Session
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.portable_config import Bindings, MCPServerBinding, PortableConfigError

site = Path(praxo.__file__).resolve()
assert str(site).startswith(str(Path(sys.prefix).resolve())), (site, sys.prefix)
assert praxo.SPEC_VERSION == "0.3.0", praxo.SPEC_VERSION

fixture = json.loads(Path("delegation.json").read_text(encoding="utf-8"))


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


def outcome(value=None, error=None):
    if error is None:
        return value
    if isinstance(error, dc.DelegationCandidateError):
        return error.reason
    if isinstance(error, asyncio.CancelledError):
        return "cancelled"
    if isinstance(error, RuntimeError):
        return "policy-error"
    return str(error)


async def replay(vector):
    merged = dict(fixture["root"])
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
                value = outcome(error=error)
            outcomes.append(value)
    finally:
        gate.set()
        await manager.close(timeout=2)
    assert outcomes == [step["expect"] for step in vector["steps"]], (vector["id"], outcomes)
    assert counter["effects"] == vector["expect"]["effects"], vector["id"]
    return outcomes, node.usage()


async def main():
    for vector in fixture["cases"]:
        await replay(vector)

    cfg_fixture = json.loads(Path("configuration.json").read_text(encoding="utf-8"))
    decisions = {
        "CONFIG_CONTRACT_UNSUPPORTED": "contract-denied",
        "CONFIG_CAPABILITY_UNSUPPORTED": "capability-denied",
        "CONFIG_BINDING_UNRESOLVED": "binding-denied",
        "CONFIG_SCHEMA_INVALID": "schema-denied",
    }
    for case in cfg_fixture["cases"]:
        document = json.loads(json.dumps(cfg_fixture["document"]))
        server = document["mcpServers"][0]
        if "required" in case:
            server["required"] = case["required"]
        if "inlineCommand" in case:
            server["command"] = case["inlineCommand"]
        caps = case["hostCapabilities"] if "hostCapabilities" in case else ["final-tool-reauthorization"]
        def no_tool(name, binding):
            raise ValueError("no tool bound")

        base = Bindings(model=lambda adapter, name: Model(), tool=no_tool,
                        policy=lambda binding: Hook(), capabilities=frozenset(caps))
        instance = json.loads(json.dumps(cfg_fixture["binding"]))
        if case["bindings"] == "mismatched":
            instance["id"] = "wrong.server.v1"
        elif case["bindings"] == "missing-capability":
            instance["capabilities"] = ["tools.list"]
        if case["bindings"] != "absent":
            base.mcp_servers = {instance["binding"]: MCPServerBinding(instance["id"], instance["binding"], frozenset(instance["capabilities"]))}
        try:
            from praxo.portable_config import load_with_report
            raw = json.dumps(document).encode()
            if case.get("installedContract") == "0.3.0":
                _, report = load_with_report(raw, bindings=base)
            else:
                _, report = await pc.load_candidate(raw, bindings=pc.CandidateBindings(base))
            actual = {"decision": "accepted", "skipped": report.skipped_mcp_servers}
            await report.release()
        except PortableConfigError as error:
            actual = {"decision": decisions[error.diagnostics[0].code], "skipped": []}
        assert actual == case["expect"], (case["id"], actual, case["expect"])

    from praxo.errors import PolicyDeniedError
    doc = json.loads((SPEC04_DOC).read_text(encoding="utf-8"))
    doc["contractVersion"] = "0.4.0"
    raw = json.dumps(doc).encode()
    allowed_source = Model("catalog.lookup")
    allowed_tool = Tool("catalog.lookup", {"effects": 0})
    base = Bindings(model=lambda a, n: allowed_source, tool=lambda n, b: allowed_tool,
                    policy=lambda b: Hook(), capabilities=frozenset({"final-tool-reauthorization"}))
    created, report = await pc.load_candidate(raw, bindings=pc.CandidateBindings(base))
    assert (await created.run(Session("allow"), "lookup")).output == "done"
    assert allowed_tool.counter["effects"] == 1

    denied_source = Model("catalog.lookup")
    denied_counter = {"effects": 0}
    denied_tool = Tool("catalog.lookup", denied_counter)
    base = Bindings(model=lambda a, n: denied_source, tool=lambda n, b: denied_tool,
                    policy=lambda b: Hook(denied=["catalog.lookup"]), capabilities=frozenset({"final-tool-reauthorization"}))
    created, report = await pc.load_candidate(raw, bindings=pc.CandidateBindings(base))
    try:
        await created.run(Session("deny"), "lookup")
        raise AssertionError("policy denial was not enforced")
    except PolicyDeniedError:
        pass
    assert denied_counter["effects"] == 0
    await report.release()
    print("python-candidate-artifact-ok")


SPEC04_DOC = Path("example.catalog-read.json")
asyncio.run(main())
'''


def _clean_env(venv_python: Path) -> dict:
    env = {
        "PATH": os.pathsep.join([str(venv_python.parent), r"C:\Windows\System32"] if os.name == "nt" else [str(venv_python.parent), "/usr/bin", "/bin"]),
        "TEMP": str(venv_python.parent.parent),
        "TMP": str(venv_python.parent.parent),
    }
    if os.name == "nt":
        env["SystemRoot"] = os.environ.get("SystemRoot", r"C:\Windows")
    return env


class PythonCandidateArtifactTests(unittest.TestCase):
    def test_wheel_installs_isolated_and_fails_closed_when_candidate_files_omitted(self):
        temp_root = r"D:\Users\hanhw1\AppData\Local\Temp\opencode" if os.name == "nt" and Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode").is_dir() else None
        with tempfile.TemporaryDirectory(prefix="praxo-py-candidate-artifact-", dir=temp_root) as directory:
            work = Path(directory)
            pkg_src = work / "pkg-src"
            pkg_src.mkdir()
            source_pkg = ROOT / "language" / "python"
            shutil.copytree(source_pkg / "praxo", pkg_src / "praxo", ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
            shutil.copy2(source_pkg / "pyproject.toml", pkg_src / "pyproject.toml")
            shutil.copy2(source_pkg / "README.md", pkg_src / "README.md")
            if (source_pkg / "LICENSE").is_file():
                shutil.copy2(source_pkg / "LICENSE", pkg_src / "LICENSE")

            wheel_dir = work / "dist"
            build = subprocess.run(
                [sys.executable, "-m", "pip", "wheel", "--no-deps", "--no-build-isolation",
                 "--disable-pip-version-check", "--wheel-dir", str(wheel_dir), str(pkg_src)],
                cwd=str(work), capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL,
            )
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            wheels = list(wheel_dir.glob("*.whl"))
            self.assertEqual(len(wheels), 1, wheels)

            def install(name):
                venv = work / name
                subprocess.run([sys.executable, "-m", "venv", str(venv)], check=True, timeout=120, stdin=subprocess.DEVNULL)
                python = venv / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
                subprocess.run([str(python), "-m", "pip", "install", "--no-index", "--no-deps",
                                "--disable-pip-version-check", str(wheels[0])],
                               check=True, capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
                return venv, python

            venv, python = install("venv-good")
            consumer = work / "consumer"
            consumer.mkdir()
            for name in ("delegation.json", "configuration.json"):
                shutil.copy2(SPEC04 / name, consumer / name)
            shutil.copy2(ROOT / "spec/proposals/portable-config/example.catalog-read.json", consumer / "example.catalog-read.json")
            script = consumer / "accept.py"
            script.write_text(POSITIVE_SCRIPT, encoding="utf-8")
            positive = subprocess.run([str(python), str(script)], cwd=str(consumer), env=_clean_env(python),
                                      capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
            self.assertEqual(positive.returncode, 0, positive.stdout + positive.stderr)
            self.assertIn("python-candidate-artifact-ok", positive.stdout)

            venv_missing_delegation, python_md = install("venv-missing-delegation")
            candidates = list(venv_missing_delegation.rglob("_delegation_candidate.py"))
            self.assertEqual(len(candidates), 1, candidates)
            target_file = candidates[0]
            target_file.unlink()
            for pyc in target_file.parent.glob("__pycache__/_delegation_candidate*.pyc"):
                pyc.unlink()
            result = subprocess.run(
                [str(python_md), "-c",
                 "import praxo._delegation_candidate"],
                cwd=str(consumer), env=_clean_env(python_md), capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL,
            )
            self.assertNotEqual(result.returncode, 0, "candidate delegation import unexpectedly succeeded without its file")
            self.assertIn("ModuleNotFoundError", result.stderr)

            venv_missing_res, python_mr = install("venv-missing-resources")
            res_files = list(venv_missing_res.rglob("_candidate_resources.py"))
            self.assertEqual(len(res_files), 1)
            res_files[0].unlink()
            for pyc in res_files[0].parent.glob("__pycache__/_candidate_resources*.pyc"):
                pyc.unlink()
            fallback_script = (
                "import json, sys; "
                "from praxo.portable_config import load, load_with_report, Bindings, PortableConfigError; "
                "doc = json.loads(open('example.catalog-read.json', encoding='utf-8').read()); "
                "doc['contractVersion'] = '0.4.0'; "
                "rejected = False\n"
                "try:\n"
                "    load_with_report(json.dumps(doc), bindings=Bindings(model=lambda a, n: None, tool=lambda n, b: None))\n"
                "except PortableConfigError:\n"
                "    rejected = True\n"
                "assert rejected, 'legacy loader accepted 0.4.0'\n"
                "try:\n"
                "    import praxo._portable_candidate\n"
                "except ModuleNotFoundError:\n"
                "    print('omission-fail-closed-ok')\n"
                "    sys.exit(0)\n"
                "sys.exit(2)\n"
            )
            missing_res = subprocess.run(
                [str(python_mr), "-c", fallback_script],
                cwd=str(consumer), env=_clean_env(python_mr), capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL,
            )
            self.assertEqual(missing_res.returncode, 0, missing_res.stdout + missing_res.stderr)
            self.assertIn("omission-fail-closed-ok", missing_res.stdout)


if __name__ == "__main__":
    unittest.main()
