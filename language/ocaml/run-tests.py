import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent

CONTRACT04_MODULES = [
    "praxo_contract04_json", "praxo_contract04_sha256", "praxo_contract04_diag",
    "praxo_contract04_schema", "praxo_contract04_lifecycle",
    "praxo_contract04_config_schema", "praxo_contract04_config_validate",
    "praxo_contract04_config_types", "praxo_contract04_config_preflight",
    "praxo_contract04_config_assembly", "praxo_contract04_delegation_input",
    "praxo_contract04_delegation_types", "praxo_contract04_delegation",
    "praxo_contract04_delegation_agent", "praxo_contract04",
]
SPEC04_TEST_MODULES = [
    "praxo_spec04_support", "praxo_spec04_governance",
    "praxo_spec04_configuration", "praxo_spec04_lifecycle",
    "praxo_spec04_delegation", "praxo_spec04_delegation_agent",
    "praxo_spec04_run", "praxo_spec04_tests",
]
CORRELATION_MODULES = [
    "praxo_correlation_types", "praxo_correlation_state",
    "praxo_correlation_propagation", "praxo_correlation_mapping",
    "praxo_correlation",
]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=os.environ.get("OCAMLC", "ocamlc"))
    args = parser.parse_args()
    compiler = shutil.which(args.compiler)
    if not compiler:
        parser.error("OCaml compiler not found; set OCAMLC or pass --compiler")
    runtime = shutil.which("ocamlrun")
    if not runtime:
        candidate = Path(compiler).with_name("ocamlrun.exe" if os.name == "nt" else "ocamlrun")
        runtime = str(candidate) if candidate.is_file() else None
    if not runtime:
        parser.error("ocamlrun not found; install the OCaml runtime")
    subprocess.run([sys.executable, str(ROOT / "api-snapshot.py"), "--check"], check=True)
    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    def build_path(name):
        return str(build / name)

    extension = subprocess.check_output(
        [compiler, "-config-var", "ext_obj"], stdin=subprocess.DEVNULL, timeout=30,
        text=True).strip()
    if extension not in {".o", ".obj"}:
        parser.error("unsupported OCaml C object extension")
    stub = build_path("praxo_plugin_io_stubs" + extension)
    subprocess.run([compiler, "-c", "-o", stub, "src/praxo_plugin_io_stubs.c"],
                   cwd=ROOT, check=True)
    link = [compiler, "-custom", stub]
    subprocess.run([compiler, "-g", "-c", "-o", build_path("praxo_core.cmi"),
                    "src/praxo_core.mli"], cwd=ROOT, check=True)
    modules = [
        "praxo_types", "praxo_observation", "praxo_json", "praxo_toolcall", "praxo_portable_types", "praxo_portable_pattern", "praxo_schema",
        "praxo_manifest", "praxo_message", "praxo_provider_util",
        "praxo_openai", "praxo_anthropic", "praxo_gemini", "praxo_plugin",
        "praxo_runtime_text", "praxo_runtime", "praxo_middleware", "praxo_agent", "praxo_seams",
    ]
    for module in modules:
        mli = ROOT / "src" / (module + ".mli")
        if mli.is_file():
            subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                            build_path(module + ".cmi"), str(mli)],
                           cwd=ROOT, check=True)
        subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                        build_path(module + ".cmo"), f"src/{module}.ml"],
                       cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o", build_path("praxo_core.cmo"),
                    "src/praxo_core.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_portable_shared_validation.cmo"),
                    "src/experimental/praxo_portable_shared_validation.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_portable_shared_config.cmo"),
                    "src/experimental/praxo_portable_shared_config.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_portable_config.cmo"),
                    "src/experimental/praxo_portable_config.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_candidate_contract.cmo"),
                    "src/praxo_candidate_contract.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_candidate_support.cmo"),
                    "src/praxo_candidate_support.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_candidate_options.cmo"),
                    "src/praxo_candidate_options.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_candidate.cmi"),
                    "src/praxo_candidate.mli"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_candidate.cmo"),
                    "src/praxo_candidate.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_kelivela.cmo"), "src/praxo_kelivela.ml"],
                   cwd=ROOT, check=True)
    for module in CONTRACT04_MODULES:
        mli = ROOT / "src" / (module + ".mli")
        if mli.is_file():
            subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                            build_path(module + ".cmi"), str(mli)],
                           cwd=ROOT, check=True)
        subprocess.run([compiler, "-g", "-thread", "-c", "-I", str(build), "-o",
                        build_path(module + ".cmo"), f"src/{module}.ml"],
                       cwd=ROOT, check=True)
    for module in CORRELATION_MODULES:
        mli = ROOT / "src" / (module + ".mli")
        if mli.is_file():
            subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                            build_path(module + ".cmi"), str(mli)],
                           cwd=ROOT, check=True)
        subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                        build_path(module + ".cmo"), f"src/{module}.ml"],
                       cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_otlp.cmi"),
                    "src/adapters/praxo_otlp.mli"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_otlp.cmo"),
                    "src/adapters/praxo_otlp.ml"], cwd=ROOT, check=True)
    archive_modules = ([build_path(module + ".cmo") for module in modules] +
                       [build_path("praxo_core.cmo"),
                        build_path("praxo_candidate_contract.cmo"),
                        build_path("praxo_candidate_support.cmo"),
                        build_path("praxo_candidate_options.cmo"),
                        build_path("praxo_candidate.cmo"),
                        build_path("praxo_kelivela.cmo")] +
                       [build_path(module + ".cmo") for module in CORRELATION_MODULES] +
                       [build_path("praxo_otlp.cmo")])
    subprocess.run([*link, "-g", "-a", "-o", build_path("praxo_core.cma"), "-I", str(build)] +
                   archive_modules,
                   cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_adapter_tests.cmo"),
                    "tests/praxo_adapter_tests.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_tests.cmo"),
                    "tests/praxo_tests.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_portable_config_tests.cmo"),
                    "tests/praxo_portable_config_tests.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_portable_shared_tests.cmo"),
                    "tests/praxo_portable_shared_tests.ml"], cwd=ROOT, check=True)
    executable = build / ("praxo_tests.exe" if os.name == "nt" else "praxo_tests")
    plugin = build / ("process_plugin.exe" if os.name == "nt" else "process_plugin")
    subprocess.run([*link, "-g", "-o", str(plugin), "-I", str(build),
                    "unix.cma"] + [build_path(module + ".cmo") for module in modules] +
                   [build_path("praxo_core.cmo"), "tests/process_plugin.ml"],
                   cwd=ROOT, check=True)
    subprocess.run([*link, "-g", "-o", str(executable), "-I", str(build),
                    "unix.cma"] + archive_modules +
                   [build_path("praxo_adapter_tests.cmo"), build_path("praxo_tests.cmo")],
                   cwd=ROOT, check=True)
    spec_dir = ROOT.parents[1] / "spec"
    catalog = json.loads((spec_dir / "contract-versions.json").read_text(encoding="utf-8"))
    active = (spec_dir / "SPEC_VERSION").read_text(encoding="utf-8").strip()
    active_keys = sorted(k for k, v in catalog["versions"].items() if v.get("status") == "active")
    if active_keys != [active]:
        raise SystemExit("contract catalog does not match SPEC_VERSION")
    entry = catalog["versions"].get(active)
    if not entry or entry.get("status") not in ("active", "supported"):
        raise SystemExit("OCaml contract is not active or supported")
    vectors_dir = (spec_dir / entry["vectors"]).resolve()
    if not vectors_dir.is_dir() or not vectors_dir.is_relative_to(spec_dir.resolve()):
        raise SystemExit("invalid OCaml contract vector directory")
    stage_spec = build / "test-spec"
    shutil.rmtree(stage_spec, ignore_errors=True)
    shutil.copytree(vectors_dir, stage_spec / "vectors")
    subprocess.run([str(executable), str(stage_spec), str(plugin)],
                   cwd=ROOT, check=True, timeout=120)
    shutil.rmtree(stage_spec, ignore_errors=True)
    portable = build / ("praxo_portable_config_tests.exe"
                        if os.name == "nt" else "praxo_portable_config_tests")
    subprocess.run([*link, "-g", "-o", str(portable), "-I", str(build),
                    "unix.cma"] + archive_modules +
                   [build_path("praxo_portable_config.cmo"),
                    build_path("praxo_portable_config_tests.cmo")],
                   cwd=ROOT, check=True)
    subprocess.run([str(portable)], cwd=ROOT, check=True, timeout=120)
    shared = build / ("praxo_portable_shared_tests.exe"
                      if os.name == "nt" else "praxo_portable_shared_tests")
    subprocess.run([*link, "-g", "-o", str(shared), "-I", str(build),
                    "unix.cma"] + archive_modules +
                   [build_path("praxo_portable_shared_validation.cmo"),
                    build_path("praxo_portable_shared_config.cmo"),
                    build_path("praxo_portable_shared_tests.cmo")],
                   cwd=ROOT, check=True)
    subprocess.run([str(shared)], cwd=ROOT, check=True, timeout=120)
    for module in SPEC04_TEST_MODULES:
        subprocess.run([compiler, "-g", "-thread", "-c", "-I", str(build), "-o",
                        build_path(module + ".cmo"), f"tests/{module}.ml"],
                       cwd=ROOT, check=True)
    spec04 = build / ("praxo_spec04_tests.exe" if os.name == "nt" else "praxo_spec04_tests")
    subprocess.run([*link, "-thread", "-g", "-o", str(spec04), "-I", str(build),
                    "unix.cma", "threads.cma"] + archive_modules +
                   [build_path("praxo_portable_shared_validation.cmo"),
                    build_path("praxo_portable_shared_config.cmo"),
                    build_path("praxo_portable_config.cmo")] +
                   [build_path(module + ".cmo") for module in CONTRACT04_MODULES] +
                   [build_path(module + ".cmo") for module in SPEC04_TEST_MODULES],
                   cwd=ROOT, check=True)
    subprocess.run([str(spec04)], cwd=ROOT, check=True, timeout=180)
    for module in ("praxo_spec05_support", "praxo_spec05_cor", "praxo_spec05_correlation"):
        subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                        build_path(module + ".cmo"), f"tests/{module}.ml"],
                       cwd=ROOT, check=True)
    spec05 = build / ("praxo_spec05_tests.exe" if os.name == "nt" else "praxo_spec05_tests")
    subprocess.run([*link, "-g", "-o", str(spec05), "-I", str(build),
                    "unix.cma"] + archive_modules +
                   [build_path("praxo_spec05_support.cmo"),
                    build_path("praxo_spec05_cor.cmo"),
                    build_path("praxo_spec05_correlation.cmo")],
                   cwd=ROOT, check=True)
    spec05_env = dict(os.environ)
    spec05_env["PRAXO_SPEC_ROOT"] = str(spec_dir)
    subprocess.run([str(spec05)], cwd=ROOT, env=spec05_env, check=True, timeout=180)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_lifecycle.cmo"),
                    "tests/praxo_lifecycle.ml"], cwd=ROOT, check=True)
    lifecycle_test = build / ("praxo_lifecycle.exe" if os.name == "nt" else "praxo_lifecycle")
    subprocess.run([*link, "-g", "-o", str(lifecycle_test), "-I", str(build),
                    "unix.cma"] + archive_modules +
                   [build_path("praxo_lifecycle.cmo")],
                   cwd=ROOT, check=True)
    subprocess.run([str(lifecycle_test)], cwd=ROOT, check=True, timeout=120)
    pipe_test = build / ("plugin_pipe.exe" if os.name == "nt" else "plugin_pipe")
    subprocess.run([*link, "-o", str(pipe_test), "unix.cma", "tests/plugin_pipe.ml"],
                   cwd=ROOT, check=True)
    subprocess.run([str(pipe_test)], cwd=ROOT, check=True, timeout=15)


if __name__ == "__main__":
    main()
