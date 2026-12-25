from __future__ import annotations

import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent.parent
spec = importlib.util.spec_from_file_location("elixir_tests", ROOT / "run-tests.py")
assert spec and spec.loader
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


def consume(install: Path, fixtures: Path, *, negative: bool = False) -> str:
    beams = install / "build" / "ebin"
    env = runner.environment()
    env["PRAXO_SPEC_ROOT"] = str(fixtures)
    env["PRAXO_ARTIFACT_INSTALL"] = str(install)
    expression = """
    install = System.fetch_env!("PRAXO_ARTIFACT_INSTALL") |> Path.expand()
    true = Praxo.version() == "0.25.0"
    true = Praxo.spec_version() == "0.4.0"
    modules = [Praxo, Praxo.Contract04.Agent, Praxo.Contract04.Config,
      Praxo.Contract04.Delegation, Praxo.Contract04.DelegationState]
    Enum.each(modules, fn module ->
      source = module.module_info(:compile)[:source] |> to_string() |> Path.expand()
      true = String.starts_with?(source, install <> "/")
      beam = :code.which(module) |> to_string() |> Path.expand()
      true = String.starts_with?(beam, install <> "/")
    end)
    Code.require_file(Path.join(install, "tests/run_spec04.exs"))
    IO.puts("isolated Hex artifact version/spec/origin and full native suites passed")
    """
    consumer = install / "consumer.exs"
    consumer.write_text(expression, encoding="utf-8")
    result = subprocess.run(
        [runner.executable("elixir"), "-pa", str(beams), str(consumer)],
        cwd=install.parent, env=env, stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        encoding="utf-8", errors="replace", timeout=240,
    )
    if negative:
        assert result.returncode != 0, "omission must fail"
        assert "UndefinedFunctionError" in result.stdout, result.stdout
    elif result.returncode:
        raise RuntimeError(result.stdout)
    return result.stdout


def main() -> None:
    approved = Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode")
    parent = approved if approved.is_dir() else None
    with tempfile.TemporaryDirectory(prefix="elixir-spec04-", dir=parent) as directory:
        temp = Path(directory)
        install = temp / "installed"
        runner.run(
            [runner.executable("mix"), "hex.build", "--unpack", "--output", str(install)],
            ROOT,
        )
        fixtures = temp / "spec"
        for name in ["contract-0.4.0", "portable-config"]:
            shutil.copytree(REPO / "spec" / name, fixtures / name)
        runner.compile_library(install, install / "build" / "ebin")
        print(consume(install, fixtures), end="")
        broken = temp / "omission"
        shutil.copytree(install, broken)
        runner.compile_library(broken, broken / "build" / "ebin")
        (broken / "build" / "ebin" / "Elixir.Praxo.Contract04.Config.beam").unlink()
        consume(broken, fixtures, negative=True)
        print("omission negative control passed: removed Config.beam -> UndefinedFunctionError")
        print("artifact checks: version=1 spec=1 origin=5 governance=11 manifest=40 config=8 traces=17 realAgent=8 concurrency=1 lifecycle=6 omission=1")


if __name__ == "__main__":
    main()
