import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from conformance import generate_all


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=os.environ.get("COBC", "cobc"))
    args = parser.parse_args()
    compiler = shutil.which(args.compiler)
    if not compiler:
        parser.error("GnuCOBOL compiler not found; set COBC or pass --compiler")
    root = Path(__file__).resolve().parent
    build = root / "build"
    build.mkdir(exist_ok=True)
    subprocess.run([sys.executable, str(root / "api-snapshot.py"), "--check"],
                   check=True)
    subprocess.run([sys.executable, str(root / "api-snapshot.py"), "--check",
                    "--candidate"], check=True)
    subprocess.run([sys.executable, str(root / "tests" / "tooling.py")],
                   check=True)
    env = os.environ.copy()
    toolchain = Path(compiler).resolve().parent.parent
    if os.name == "nt":
        env["PATH"] = str(Path(compiler).parent) + os.pathsep + env["PATH"]
        if (toolchain / "config" / "default.conf").is_file():
            env.setdefault("COB_CONFIG_DIR", str(toolchain / "config"))
            env.setdefault("COB_COPY_DIR", str(toolchain / "copy"))
            for name, flag, directory in (
                ("COB_CFLAGS", "-I", "include"),
                ("COB_LDFLAGS", "-L", "lib"),
            ):
                env[name] = f'{flag}"{toolchain / directory}" ' + env.get(name, "")
    json_sources = [
        "src/json-parse.cob", "src/json-string.cob", "src/json-quote.cob",
        "src/json-generate.cob", "src/utf8.cob",
    ]
    pattern_sources = [
        "src/pattern.cob", "src/internal/pattern-engine.cob",
        "src/internal/pattern-parse.cob",
        "src/internal/pattern-compile.cob",
        "src/internal/pattern-match.cob",
    ]
    group_sources = {
        "agent-loop": ["tests/agent-vector.cob", "src/agent.cob", "src/execution.cob"],
        "checkpoint": ["src/checkpoint.cob", "src/slice.cob", *json_sources],
        "context": ["src/context.cob"],
        "event": ["src/event.cob", "src/middleware.cob"],
        "jsonschema": ["src/schema.cob", "src/schema-visit.cob",
                       "src/schema-scalar.cob", *pattern_sources,
                       "src/slice.cob", *json_sources],
        "memory": ["src/memory.cob"],
        "middleware": ["src/middleware.cob", "src/schema.cob",
                       "src/schema-visit.cob", "src/schema-scalar.cob",
                       *pattern_sources, "src/slice.cob", *json_sources],
        "plugin": ["src/plugin.cob", *json_sources],
        "policy": ["src/policy.cob", "src/path-normalize.cob"],
        "stream": ["src/stream.cob"],
        "toolcall": ["src/toolcall.cob", "src/slice.cob", *json_sources],
    }
    for group, destination, count in generate_all(root, build):
        executable = build / ("fixture_" + group.replace("-", "_") +
                              (".exe" if os.name == "nt" else ""))
        temp = tempfile.mkdtemp(prefix="cob-", dir=build)
        group_env = env.copy()
        group_env["TMP"] = temp
        group_env["TEMP"] = temp
        combined = build / f"combined_{group.replace('-', '_')}.cob"
        parts = [destination.read_text(encoding="utf-8")]
        for source in group_sources[group]:
            parts.append((root / source).read_text(encoding="utf-8"))
        combined.write_text("\n".join(parts), encoding="utf-8")
        subprocess.run(
            [compiler, "-x", "-free", "-debug", "-Wall", "-I", "copy",
             "-I", "tests", "-I", "src/internal",
             "-o", str(executable), str(combined)],
            cwd=root, env=group_env, check=True,
        )
        subprocess.run([str(executable)], cwd=root, env=env, check=True)
    suites = {
        "mcp-tests": ["tests/mcp.cob", "src/mcp.cob", *json_sources],
        "harmovela-tests": ["tests/harmovela.cob", "src/harmovela.cob",
                            *json_sources],
        "kelivela-tests": ["tests/kelivela.cob", "src/kelivela.cob",
                           *json_sources],
        "openai-tests": ["tests/openai.cob", "src/openai.cob", "src/sse.cob",
                          *json_sources],
        "anthropic-tests": ["tests/anthropic.cob", "src/anthropic.cob",
                            "src/anthropic-sse.cob", *json_sources],
        "gemini-tests": ["tests/gemini.cob", "src/gemini.cob",
                         "src/gemini-sse.cob", *json_sources],
        "otel-tests": ["tests/otel.cob", "src/otel.cob",
                       "src/otel-metrics.cob", *json_sources],
        "retriever-tests": ["tests/retriever.cob", "src/retriever.cob"],
        "delegation-tests": ["tests/delegation.cob", "src/delegation.cob"],
        "governance-tests": ["tests/governance.cob", "src/agent.cob",
                             "src/execution.cob"],
        "chain-tests": ["tests/representative-chain.cob",
                        "src/agent.cob", "src/execution.cob", "src/mcp.cob",
                        "src/otel.cob", "src/harmovela.cob",
                        *json_sources],
        "registry-tests": ["tests/registry.cob", "src/registry.cob"],
        "registry-agent-tests": ["tests/registry-agent.cob", "src/agent.cob",
                                 "src/registry.cob", "src/execution.cob"],
        "candidate-tests": ["tests/candidate.cob", "src/candidate-run.cob",
                             "src/candidate-errors.cob",
                             "src/candidate-project.cob",
                             "src/candidate-validate.cob",
                             "src/candidate-model.cob", "src/agent.cob",
                             "src/execution.cob"],
        "execution-tests": ["tests/execution.cob", "src/agent.cob",
                            "src/candidate-run.cob", "src/candidate-errors.cob",
                            "src/candidate-project.cob",
                            "src/candidate-validate.cob",
                            "src/candidate-model.cob", "src/execution.cob"],
        "core-tests": ["tests/run.cob", "src/agent.cob", "src/execution.cob"],
        "behavior-tests": ["tests/behavior.cob", "src/agent.cob",
                           "src/execution.cob"],
        "sse-tests": ["tests/sse.cob", "src/sse.cob", *json_sources],
        "pattern-tests": ["tests/pattern.cob", "src/schema.cob",
                          "src/schema-visit.cob", "src/schema-scalar.cob",
                          *pattern_sources, "src/slice.cob", *json_sources],
        "json-tests": ["tests/json.cob", "src/json-parse.cob",
                       "src/json-string.cob", "src/json-quote.cob", "src/utf8.cob",
                       "src/json-generate.cob"],
        "portable-config-tests": ["tests/portable-config-tests.cob",
                                  "tests/portable-config.cob", *json_sources],
        "contract-tests": ["tests/contracts.cob", "src/checkpoint.cob",
                           "src/context.cob", "src/event.cob", "src/memory.cob",
                           "src/middleware.cob", "src/path-normalize.cob",
                           *pattern_sources, "src/plugin.cob", "src/policy.cob",
                           "src/registry.cob", "src/schema.cob", "src/schema-visit.cob",
                           "src/schema-scalar.cob", "src/slice.cob",
                           "src/stream.cob", "src/toolcall.cob", *json_sources],
    }
    sys.path.insert(0, str(root / "tests"))
    from run_spec04_local_noexe import native_suites
    env["PRAXO_SPEC_ROOT"] = str(root.parent.parent / "spec")
    spec04_suites = {}
    for name, (_main_pid, test_rels, rt_rels) in native_suites().items():
        spec04_suites[name] = list(test_rels) + list(rt_rels)
    for index, (name, sources) in enumerate(spec04_suites.items()):
        executable = build / (name + (".exe" if os.name == "nt" else ""))
        combined = build / f"c04_spec_{index}.cob"
        parts = [(root / source).read_text(encoding="utf-8")
                 for source in sources]
        combined.write_text("\n".join(parts), encoding="utf-8")
        subprocess.run(
            [compiler, "-x", "-free", "-debug", "-Wall", "-I", "copy",
             "-I", "tests", "-I", "src/internal",
             "-o", str(executable), str(combined)],
            cwd=root, env=env, check=True,
        )
        subprocess.run([str(executable)], cwd=root, env=env, check=True)
    for name, sources in suites.items():
        executable = build / (name + (".exe" if os.name == "nt" else ""))
        combined = build / f"combined_{name}.cob"
        parts = [(root / sources[0]).read_text(encoding="utf-8")]
        for source in sources[1:]:
            parts.append((root / source).read_text(encoding="utf-8"))
        combined.write_text("\n".join(parts), encoding="utf-8")
        subprocess.run(
            [compiler, "-x", "-free", "-debug", "-Wall", "-I", "copy",
             "-I", "tests", "-I", "src/internal",
             "-o", str(executable), str(combined)],
            cwd=root, env=env, check=True,
        )
        subprocess.run([str(executable)], cwd=root, env=env, check=True)


if __name__ == "__main__":
    main()
