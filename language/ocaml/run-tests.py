import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent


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
        "praxo_types", "praxo_json", "praxo_toolcall", "praxo_portable_types", "praxo_portable_pattern", "praxo_schema",
        "praxo_manifest", "praxo_message", "praxo_provider_util",
        "praxo_openai", "praxo_anthropic", "praxo_gemini", "praxo_plugin",
        "praxo_runtime_text", "praxo_runtime", "praxo_middleware", "praxo_agent", "praxo_seams",
    ]
    for module in modules:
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
                    build_path("praxo_candidate.cmi"),
                    "src/praxo_candidate.mli"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_candidate.cmo"),
                    "src/praxo_candidate.ml"], cwd=ROOT, check=True)
    subprocess.run([compiler, "-g", "-c", "-I", str(build), "-o",
                    build_path("praxo_kelivela.cmo"), "src/praxo_kelivela.ml"],
                   cwd=ROOT, check=True)
    archive_modules = ([build_path(module + ".cmo") for module in modules] +
                       [build_path("praxo_core.cmo"),
                        build_path("praxo_candidate_contract.cmo"),
                        build_path("praxo_candidate_support.cmo"),
                        build_path("praxo_candidate.cmo"),
                        build_path("praxo_kelivela.cmo")])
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
    subprocess.run([str(executable), str(ROOT.parents[1] / "spec"), str(plugin)],
                   cwd=ROOT, check=True, timeout=120)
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
    pipe_test = build / ("plugin_pipe.exe" if os.name == "nt" else "plugin_pipe")
    subprocess.run([*link, "-o", str(pipe_test), "unix.cma", "tests/plugin_pipe.ml"],
                   cwd=ROOT, check=True)
    subprocess.run([str(pipe_test)], cwd=ROOT, check=True, timeout=15)


if __name__ == "__main__":
    main()
