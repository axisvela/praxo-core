import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


HERE = Path(__file__).resolve().parent
SDK = HERE.parents[1]
SRC = SDK / "src"
MODULES = [
    "praxo_types", "praxo_json", "praxo_toolcall", "praxo_portable_types", "praxo_portable_pattern", "praxo_schema",
    "praxo_manifest", "praxo_message", "praxo_provider_util",
    "praxo_openai", "praxo_anthropic", "praxo_gemini", "praxo_plugin",
    "praxo_runtime_text", "praxo_runtime", "praxo_middleware", "praxo_agent", "praxo_seams",
]


def locate(name):
    found = shutil.which(name)
    if found:
        return found
    candidate = Path(sys.executable).with_name(name)
    return str(candidate) if candidate.is_file() else None


def main():
    compiler = locate(os.environ.get("OCAMLC", "ocamlc"))
    if not compiler:
        print("OCaml compiler not found; set OCAMLC", file=sys.stderr)
        return 1
    runtime = locate("ocamlrun")
    if not runtime:
        candidate = Path(compiler).with_name(
            "ocamlrun.exe" if os.name == "nt" else "ocamlrun")
        runtime = str(candidate) if candidate.is_file() else None
    if not runtime:
        print("ocamlrun not found", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory(prefix="praxo-ocaml-consumer-") as temporary:
        root = Path(temporary)
        source = root / "src"
        build = root / "build"
        source.mkdir()
        build.mkdir()
        for path in sorted(SRC.iterdir()):
            if path.is_file() and path.suffix in (".ml", ".mli"):
                shutil.copy2(path, source / path.name)
        shutil.copy2(HERE / "execution_consumer.ml",
                     source / "execution_consumer.ml")

        def build_file(name):
            subprocess.run(
                [compiler, "-g", "-c", "-I", str(build), "-o",
                 str(build / (Path(name).stem + ".cmo")), str(source / name)],
                cwd=root, check=True, stdin=subprocess.DEVNULL, timeout=120)

        subprocess.run(
            [compiler, "-g", "-c", "-o", str(build / "praxo_core.cmi"),
             str(source / "praxo_core.mli")],
            cwd=root, check=True, stdin=subprocess.DEVNULL, timeout=120)
        for module in MODULES:
            build_file(module + ".ml")
        build_file("praxo_core.ml")
        build_file("praxo_candidate_contract.ml")
        subprocess.run(
            [compiler, "-g", "-c", "-I", str(build), "-o",
             str(build / "praxo_candidate.cmi"),
             str(source / "praxo_candidate.mli")],
            cwd=root, check=True, stdin=subprocess.DEVNULL, timeout=120)
        build_file("praxo_candidate.ml")
        build_file("praxo_kelivela.ml")
        build_file("execution_consumer.ml")
        objects = ([str(build / (module + ".cmo")) for module in MODULES] +
                   [str(build / "praxo_core.cmo"),
                    str(build / "praxo_candidate_contract.cmo"),
                    str(build / "praxo_candidate.cmo"),
                    str(build / "praxo_kelivela.cmo"),
                    str(build / "execution_consumer.cmo")])
        executable = build / ("execution_consumer.exe" if os.name == "nt"
                              else "execution_consumer")
        subprocess.run(
            [compiler, "-g", "-o", str(executable), "-I", str(build),
             "unix.cma"] + objects,
            cwd=root, check=True, stdin=subprocess.DEVNULL, timeout=120)
        subprocess.run(
            [runtime, str(executable)],
            cwd=root, check=True, stdin=subprocess.DEVNULL, timeout=120)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
