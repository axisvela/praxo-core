import os
import shutil
import subprocess
import sys

from scripts.languages.ocaml import build_ocaml_package as package


class OcamlPackageRuntimeChecks:
    def test_offline_full_payload_with_ocaml_compiler(self):
        compiler = shutil.which(os.environ.get("OCAMLC", "ocamlc"))
        runtime = shutil.which("ocamlrun")
        if not compiler or not runtime:
            self.skipTest("OCaml compiler/runtime not on PATH")
        self.stage()
        env = dict(os.environ, PYTHON=sys.executable)

        def run(args, cwd=self.output):
            result = subprocess.run(args, cwd=cwd, env=env, capture_output=True,
                                    stdin=subprocess.DEVNULL, timeout=120)
            self.assertEqual(result.returncode, 0, result.stdout.decode(errors="replace") + result.stderr.decode(errors="replace"))
            return result.stdout

        extension = run([compiler, "-config-var", "ext_obj"]).decode().strip()
        self.assertIn(extension, {".o", ".obj"})
        stub = "praxo_plugin_io_stubs" + extension
        run([compiler, "-c", "-o", stub, "src/praxo_plugin_io_stubs.c"])
        link = [compiler, "-custom", stub]
        run([*link, "-o", "pipe-tests.exe", "unix.cma", "tests/plugin_pipe.ml"])
        pipe_output = run([str(self.output / "pipe-tests.exe")])
        if os.name == "nt":
            self.assertIn(b"Windows pipe I/O tests passed", pipe_output)
        run([compiler, "-g", "-I", "src", "-I", "tests", "-c", "src/praxo_core.mli"])
        compile_modules = package.SRC_MODULES + package.OPTIONAL_MODULES + package.EXPERIMENTAL_MODULES
        for module in compile_modules:
            if module != "praxo_core" and (self.output / f"src/{module}.mli").is_file():
                run([compiler, "-g", "-I", "src", "-c", f"src/{module}.mli"])
            run([compiler, "-g", "-I", "src", "-I", "tests", "-c", f"src/{module}.ml"])
        for source in ("tests/praxo_adapter_tests.ml", "tests/praxo_tests.ml",
                       "tests/praxo_portable_shared_tests.ml"):
            run([compiler, "-g", "-I", "src", "-I", "tests", "-c", source])
        executable = self.output / "offline-tests.exe"
        portable = self.output / "offline-portable-tests.exe"
        plugin = self.output / "tests" / "build" / "process_plugin.exe"
        plugin.parent.mkdir(parents=True, exist_ok=True)
        core_modules = [f"src/{module}.cmo" for module in package.SRC_MODULES + package.OPTIONAL_MODULES]
        experimental_modules = [f"src/{module}.cmo" for module in package.EXPERIMENTAL_MODULES]
        run([*link, "-g", "-I", "src", "-I", "tests", "-o", str(plugin), "unix.cma",
             *[f"src/{module}.cmo" for module in package.SRC_MODULES],
             "tests/process_plugin.ml"])
        run([*link, "-g", "-I", "src", "-I", "tests", "-o", str(executable), "unix.cma",
             *core_modules, "tests/praxo_adapter_tests.cmo", "tests/praxo_tests.cmo"])
        output = run([str(executable), "spec", str(plugin)], self.output / "tests")
        self.assertIn(b"OCaml Core tests passed", output)
        run([*link, "-g", "-I", "src", "-I", "tests", "-o", str(portable), "unix.cma",
             *core_modules, *experimental_modules, "tests/praxo_portable_shared_tests.cmo"])
        output = run([str(portable), "spec/proposals/portable-config"], self.output / "tests")
        self.assertIn(b"OCaml portable shared config tests passed", output)
        run([*link, "-a", "-o", "praxo_core.cma", *core_modules])
        consumer = self.root / "consumer"
        consumer.mkdir()
        for module in ("praxo_core", "praxo_candidate", *package.OPTIONAL_MODULES):
            shutil.copyfile(self.output / f"src/{module}.cmi", consumer / f"{module}.cmi")
        shutil.copyfile(self.output / "praxo_core.cma", consumer / "praxo_core.cma")
        shutil.copyfile(self.output / stub, consumer / stub)
        shutil.copyfile(package.ROOT / "language/ocaml/tests/package-consumer/main.ml", consumer / "main.ml")
        run([compiler, "-I", ".", "-o", "consumer.exe", "unix.cma", "praxo_core.cma", "main.ml"], consumer)
        self.assertIn(b"governed allow/deny consumer passed", run([str(consumer / "consumer.exe")], consumer))

    def test_dune_build_and_runtest_when_available(self):
        dune = shutil.which("dune")
        if not dune:
            self.skipTest("Dune not on PATH")
        self.stage()
        build = ["build", "--profile", "release", "src/praxo_core.cma"] if os.name == "nt" else ["build", "-p", "praxo-core"]
        for arguments in (build, ["runtest", "-p", "praxo-core"]):
            result = subprocess.run([dune, *arguments], cwd=self.output,
                                    env=dict(os.environ, PYTHON=sys.executable), capture_output=True,
                                    stdin=subprocess.DEVNULL, timeout=120)
            self.assertEqual(result.returncode, 0, result.stdout.decode(errors="replace") + result.stderr.decode(errors="replace"))
