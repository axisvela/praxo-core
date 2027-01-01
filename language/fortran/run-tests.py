import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

from conformance import generate


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=os.environ.get("FC", "gfortran"))
    parser.add_argument("--cxx", default=os.environ.get("CXX"))
    parser.add_argument("--re2-only", action="store_true")
    args = parser.parse_args()
    compiler = shutil.which(args.compiler)
    if not compiler:
        parser.error("Fortran compiler not found; set FC or pass --compiler")
    root = Path(__file__).resolve().parent
    build = root / "build"
    build.mkdir(exist_ok=True)
    subprocess.run([sys.executable, str(root / "api-snapshot.py"), "--check"], check=True)
    subprocess.run([sys.executable, str(root / "api-snapshot.py"), "--check", "--candidate"], check=True)
    subprocess.run([sys.executable, str(root / "tests" / "tooling.py")], check=True)
    env = os.environ.copy()
    env["PATH"] = str(Path(compiler).resolve().parent) + os.pathsep + env["PATH"]
    sibling = Path(compiler).resolve().parent / ("g++.exe" if os.name == "nt" else "g++")
    cxx = args.cxx or (str(sibling) if sibling.is_file() else "c++")
    cxx = shutil.which(cxx)
    if not cxx:
        parser.error("C++17 compiler not found; set CXX or pass --cxx")
    for program in ("cmake", "ctest", "ninja", "git"):
        if not shutil.which(program):
            parser.error(f"{program} is required to build the pinned RE2 bridge")
    native = build / "re2"
    prefix = build / "re2-install"
    subprocess.run(
        ["cmake", "-S", str(root / "native"), "-B", str(native), "-G", "Ninja",
         "-DCMAKE_BUILD_TYPE=Release", f"-DCMAKE_CXX_COMPILER={cxx}"],
        env=env, check=True, timeout=900,
    )
    subprocess.run(["cmake", "--build", str(native), "--parallel", "4"],
                   env=env, check=True, timeout=900)
    subprocess.run(["ctest", "--test-dir", str(native), "--output-on-failure", "--timeout", "30"],
                   env=env, check=True, timeout=60)
    subprocess.run(["cmake", "--install", str(native), "--prefix", str(prefix)],
                   env=env, check=True, timeout=60)
    for dependency in ("re2", "abseil"):
        if not (prefix / "share/licenses/praxo-fortran-re2" / dependency / "LICENSE").is_file():
            raise RuntimeError(f"missing installed {dependency} license")
    if args.re2_only:
        return
    env["PATH"] = str(prefix / "bin") + os.pathsep + env["PATH"]
    link = ["-L", str(prefix / "lib"), "-lpraxo_re2"]
    if os.name != "nt":
        origin = "@loader_path" if sys.platform == "darwin" else "$ORIGIN"
        link.append(f"-Wl,-rpath,{origin}/re2-install/lib")
    sources = [root / "src" / f"praxo_{name}.f90"
               for name in ("types", "lifecycle", "unicode", "interfaces", "json", "openai", "anthropic", "gemini", "pattern", "schema", "context", "stream",
                            "middleware", "agent_types", "agent_hooks", "agent", "candidate_errors", "candidate", "execution", "execution_helpers", "execution_batch", "execution_run", "runtime", "checkpoint", "toolcall", "policy", "sse", "plugin",
                            "harmovela", "kelivela_types", "kelivela_ops", "kelivela",
                            "mcp", "otel", "retriever",
                            "delegation")]
    sources += [root / "src" / f"{name}.f90" for name in (
        "praxo_contract04_sha256", "praxo_contract04_diag", "praxo_contract04_json_parse",
        "praxo_contract04_json", "praxo_contract04_schema_util", "praxo_contract04_schema",
        "praxo_contract04_validate", "praxo_contract04_config_types",
        "praxo_contract04_config_lifecycle", "praxo_contract04_config_support",
        "praxo_contract04_config_preflight", "praxo_contract04_config",
        "praxo_contract04_delegation_types", "praxo_contract04_delegation_util",
        "praxo_contract04_delegation_state", "praxo_contract04_delegation",
        "praxo_contract04_delegation_agent")]
    for name in (
        "praxo_correlation_types", "praxo_correlation_json",
        "praxo_correlation_snapshot_util", "praxo_correlation_profile",
        "praxo_correlation_refs", "praxo_correlation_context",
        "praxo_correlation_transitions", "praxo_correlation_observation",
        "praxo_correlation_envelope",
        "praxo_correlation_mapping_util", "praxo_correlation_mapping_products",
        "praxo_correlation_mapping_records", "praxo_correlation_mapping_world",
    ):
        sources.append(root / "src" / "correlation" / f"{name}.f90")
    sources += [root / "src" / "adapters" / f"{name}.f90" for name in (
        "praxo_otel_w3c", "praxo_otel_lifecycle_payload", "praxo_otel_lifecycle")]
    sources.append(root / "tests" / "doubles.f90")
    sources.append(root / "tests" / "portable_config.f90")
    for name in (
        "correlation_vectors", "correlation_cor_util",
        "correlation_cor_scenarios_a", "correlation_cor_scenarios_b",
        "correlation_cor_scenarios_c", "correlation_cor_runner",
    ):
        sources.append(root / "tests" / f"{name}.f90")
    fixtures = build / "fixtures.f90"
    generate(root, fixtures)
    suites = {"core-tests": root / "tests" / "run.f90", "json-tests": root / "tests" / "json.f90",
              "contract-tests": root / "tests" / "contracts.f90", "fixture-tests": fixtures,
              "pattern-tests": root / "tests" / "pattern.f90",
              "provider-tests": root / "tests" / "providers.f90",
              "harmovela-tests": root / "tests" / "harmovela.f90",
              "kelivela-tests": root / "tests" / "kelivela.f90",
              "mcp-tests": root / "tests" / "mcp.f90",
              "otel-tests": root / "tests" / "otel.f90",
              "retriever-tests": root / "tests" / "retriever.f90",
              "delegation-tests": root / "tests" / "delegation.f90",
              "governance-tests": root / "tests" / "governance.f90",
              "selection-tests": root / "tests" / "selection.f90",
              "candidate-tests": root / "tests" / "candidate.f90",
              "execution-tests": root / "tests" / "execution.f90",
              "portable-config-tests": root / "tests" / "portable_config_tests.f90",
              "representative-chain-tests": root / "tests" / "representative_chain.f90",
              "spec04-tests": root / "tests" / "spec04.f90",
              "correlation-tests": root / "tests" / "correlation.f90",
              "lifecycle-tests": root / "tests" / "lifecycle.f90"}
    compile_flags = ["-std=f2008", "-Wall", "-Wextra", "-Werror", "-fcheck=all",
                     "-ffree-line-length-none", "-fbacktrace", "-g",
                     "-J", str(build), "-I", str(build)]
    obj_dir = build / "obj"
    obj_dir.mkdir(exist_ok=True)
    objects = []
    for source in sources:
        target = obj_dir / (source.stem + ".o")
        subprocess.run([compiler, *compile_flags, "-c", str(source), "-o", str(target)],
                       cwd=build, env=env, check=True, timeout=180)
        objects.append(str(target))
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(root.parent.parent / "spec")
    for name, main_source in suites.items():
        executable = build / (name + (".exe" if os.name == "nt" else ""))
        subprocess.run(
            [compiler, *compile_flags, "-o", str(executable),
             str(main_source), *objects, *link],
            cwd=build, env=run_env, check=True, timeout=180,
        )
        subprocess.run([str(executable)], cwd=root, env=run_env, check=True, timeout=120)


if __name__ == "__main__":
    main()
