import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]
GROUPS = (
    "agent-loop", "checkpoint", "context", "event", "jsonschema",
    "memory", "middleware", "plugin", "policy", "stream", "toolcall",
)


def validate_vectors():
    from contract import declared_version, vectors

    version = declared_version()
    vector_dir = vectors()
    available = {path.stem for path in vector_dir.glob("*.json")}
    if available != set(GROUPS):
        raise SystemExit(f"vector group inventory changed: {sorted(available ^ set(GROUPS))}")
    for group in GROUPS:
        data = json.loads((vector_dir / f"{group}.json").read_text(encoding="utf-8"))
        if data.get("specVersion") != version or data.get("group") != group:
            raise SystemExit(f"invalid vector metadata: {group}")
        if not data.get("vectors"):
            raise SystemExit(f"empty vector group: {group}")


def main():
    validate_vectors()
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=os.environ.get("FPC", "fpc"))
    args = parser.parse_args()
    compiler = shutil.which(args.compiler)
    if not compiler:
        parser.error("Free Pascal compiler not found; set FPC or pass --compiler")
    subprocess.run([sys.executable, str(ROOT / "api-snapshot.py"), "--check"], check=True)
    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    flags = ["-Mobjfpc", "-Scghi", "-O2", "-Fusrc", "-Fusrc/adapters"]
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_pattern.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_core.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_openai.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_anthropic.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_gemini.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_harmovela.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_kelivela.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_mcp.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_otel.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_retriever.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_delegation.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_plugin_process.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/plugin_process_tests.pas"],
                   cwd=ROOT, check=True)
    plugin_executable = build / ("plugin_process_tests.exe" if os.name == "nt" else "plugin_process_tests")
    subprocess.run([str(plugin_executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/praxo_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("praxo_tests.exe" if os.name == "nt" else "praxo_tests")
    if not executable.is_file():
        executable = build / "praxo_tests"
    subprocess.run([str(executable), str(ROOT.parents[1] / "spec")], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/agent_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("agent_tests.exe" if os.name == "nt" else "agent_tests")
    subprocess.run([str(executable), str(ROOT.parents[1] / "spec")], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/hitl_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("hitl_tests.exe" if os.name == "nt" else "hitl_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, f"-FE{build}", "examples/hitl/hitl.pas"],
                   cwd=ROOT, check=True)
    executable = build / ("hitl.exe" if os.name == "nt" else "hitl")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, f"-FE{build}", "examples/session-checkpoint/session_checkpoint.pas"],
                   cwd=ROOT, check=True)
    executable = build / ("session_checkpoint.exe" if os.name == "nt" else "session_checkpoint")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/core_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("core_tests.exe" if os.name == "nt" else "core_tests")
    subprocess.run([str(executable), str(ROOT.parents[1] / "spec")], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/openai_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("openai_tests.exe" if os.name == "nt" else "openai_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/provider_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("provider_tests.exe" if os.name == "nt" else "provider_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/mcp_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("mcp_tests.exe" if os.name == "nt" else "mcp_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/adapter_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("adapter_tests.exe" if os.name == "nt" else "adapter_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/kelivela_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("kelivela_tests.exe" if os.name == "nt" else "kelivela_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_agent.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_candidate_types.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_candidate_errors.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_candidate_controls.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_candidate_model.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_candidate_context.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_candidate_runtime.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_execution.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/praxo_candidate.pas"], cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/candidate_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("candidate_tests.exe" if os.name == "nt" else "candidate_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/execution_test_support.pas"],
                   cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/execution_behavior_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("execution_behavior_tests.exe" if os.name == "nt" else "execution_behavior_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/execution_outcome_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("execution_outcome_tests.exe" if os.name == "nt" else "execution_outcome_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/execution_deadline_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("execution_deadline_tests.exe" if os.name == "nt" else "execution_deadline_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/portable_config.pas"],
                   cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/portable_config_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("portable_config_tests.exe" if os.name == "nt" else "portable_config_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/portable_shared_validation.pas"],
                   cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, f"-FE{build}", "src/portable_shared_config.pas"],
                   cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/portable_shared_test_support.pas"],
                   cwd=ROOT, check=True)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/portable_shared_config_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("portable_shared_config_tests.exe" if os.name == "nt" else "portable_shared_config_tests")
    subprocess.run([str(executable), str(ROOT.parents[1] / "spec")], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/spec04_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("spec04_tests.exe" if os.name == "nt" else "spec04_tests")
    subprocess.run([str(executable), str(ROOT.parents[1] / "spec")], cwd=ROOT, check=True, timeout=180)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/lifecycle_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("lifecycle_tests.exe" if os.name == "nt" else "lifecycle_tests")
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=120)
    subprocess.run([compiler, *flags, "-Futests", f"-FE{build}", "tests/correlation_tests.lpr"],
                   cwd=ROOT, check=True)
    executable = build / ("correlation_tests.exe" if os.name == "nt" else "correlation_tests")
    subprocess.run([str(executable), str(ROOT.parents[1] / "spec")], cwd=ROOT, check=True, timeout=180)


if __name__ == "__main__":
    main()
