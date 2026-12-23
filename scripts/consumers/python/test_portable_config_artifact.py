from __future__ import annotations

import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import venv


ROOT = Path(__file__).resolve().parents[3]
CONFIG = ROOT / "spec/proposals/portable-config/example.catalog-read.json"

CONSUMER = r'''\
from pathlib import Path
import asyncio
import sys

from praxo.agent import Session
from praxo.errors import PolicyDeniedError
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.portable_config import Bindings, load, validate


class ScriptModel:
    def __init__(self, responses):
        self.responses = list(responses)

    async def generate(self, request):
        return self.responses.pop(0)


class RecordingTool:
    def __init__(self):
        self.name = "catalog.lookup"
        self.description = "lookup"
        self.calls = []

    async def invoke(self, arguments):
        self.calls.append(arguments)
        return {"ok": True}


class Policy:
    def __init__(self, allow):
        self.allow = allow

    async def authorize(self, action):
        return Decision(self.allow or action.kind != "tool.invoke", "denied")


def content(text):
    return Response(message=Message(role="assistant", content=text))


def tool_call():
    return Response(message=Message(
        role="assistant",
        tool_calls=[ToolCall(id="c1", name="catalog.lookup", arguments={"value": "x"})],
    ))


def bindings(tool, allow):
    return Bindings(
        model=lambda adapter, name: ScriptModel([tool_call(), content("done")]),
        tool=lambda name, binding: tool,
        policy=lambda binding: Policy(allow),
        capabilities=frozenset({"final-tool-reauthorization"}),
    )


async def main(config_path, package_root):
    data = Path(config_path).read_bytes()
    diagnostics = validate(data)
    if diagnostics:
        raise AssertionError(diagnostics)
    tool = RecordingTool()
    agent = load(data, bindings=bindings(tool, True))
    result = await agent.run(Session(id="s"), "go")
    if result.output != "done" or len(tool.calls) != 1:
        raise AssertionError((result.output, tool.calls))
    denied_tool = RecordingTool()
    denied = False
    try:
        await load(data, bindings=bindings(denied_tool, False)).run(
            Session(id="s"), "go"
        )
    except PolicyDeniedError:
        denied = True
    if not denied or denied_tool.calls:
        raise AssertionError(("deny failed", denied, denied_tool.calls))
    if "site-packages" not in str(Path(package_root).resolve()):
        raise AssertionError(package_root)
    print("portable-config artifact consumer passed")


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1], sys.argv[2]))
'''


class PortableConfigArtifactTests(unittest.TestCase):
    def test_isolated_wheel_loader_allow_and_deny(self):
        env = {
            key: value
            for key, value in os.environ.items()
            if key not in {"PYTHONPATH", "PYTHONHOME"} and not key.startswith("PIP_")
        }
        env["PIP_CONFIG_FILE"] = os.devnull
        with tempfile.TemporaryDirectory(prefix="praxo-python-portable-") as directory:
            app = Path(directory)
            wheel_dir = app / "wheelhouse"
            wheel_dir.mkdir()
            build = subprocess.run(
                [sys.executable, "-m", "pip", "wheel", "--no-deps",
                 "--no-build-isolation", str(ROOT / "language/python"),
                 "-w", str(wheel_dir)],
                cwd=app, env=env, capture_output=True, text=True, timeout=300,
            )
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            wheels = list(wheel_dir.glob("praxo_core-*.whl"))
            self.assertEqual(len(wheels), 1, wheels)
            environment = app / ".venv"
            venv.create(environment, with_pip=True)
            python = environment / ("Scripts/python.exe" if sys.platform == "win32" else "bin/python")
            install = subprocess.run(
                [str(python), "-I", "-m", "pip", "install",
                 "--disable-pip-version-check", "--no-deps", str(wheels[0])],
                cwd=app, env=env, capture_output=True, text=True, timeout=300,
            )
            self.assertEqual(install.returncode, 0, install.stdout + install.stderr)
            shutil.copy2(CONFIG, app / "config.json")
            (app / "consumer.py").write_text(CONSUMER, encoding="utf-8")
            probe = subprocess.run(
                [str(python), "-I", "-c", "import praxo, pathlib; print(pathlib.Path(praxo.__file__).resolve().parent)"],
                cwd=app, env=env, capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(probe.returncode, 0, probe.stdout + probe.stderr)
            package_root = probe.stdout.strip()
            run = subprocess.run(
                [str(python), "-I", str(app / "consumer.py"), str(app / "config.json"), package_root],
                cwd=app, env=env, capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn("portable-config artifact consumer passed", run.stdout)
            print("wheel sha256:", hashlib.sha256(wheels[0].read_bytes()).hexdigest())


if __name__ == "__main__":
    unittest.main()
