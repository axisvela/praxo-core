import os
from pathlib import Path
import shutil
import subprocess
import sys


MODULES = ("types", "lifecycle", "unicode", "interfaces", "json", "openai", "anthropic",
           "gemini", "pattern", "schema", "context", "stream", "middleware",
           "agent_types", "agent_hooks", "agent", "candidate_errors", "candidate", "execution",
           "execution_helpers", "execution_batch", "execution_run", "runtime", "checkpoint", "toolcall", "policy",
           "sse", "plugin", "harmovela", "kelivela_types", "kelivela_ops",
           "kelivela", "mcp", "otel", "retriever", "delegation",
           "contract04_sha256", "contract04_diag", "contract04_json_parse",
           "contract04_json", "contract04_schema_util", "contract04_schema",
           "contract04_validate", "contract04_config_types",
           "contract04_config_lifecycle", "contract04_config_support",
           "contract04_config_preflight", "contract04_config",
           "contract04_delegation_types", "contract04_delegation_util",
           "contract04_delegation_state", "contract04_delegation",
           "contract04_delegation_agent")


def run(command, cwd, env, timeout):
    subprocess.run(command, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                   check=True, timeout=timeout, text=True)


def main():
    root = Path(__file__).resolve().parent
    build = root / "build" / "consumer-packaged"
    if build.exists():
        shutil.rmtree(build)
    modules = build / "mod"
    objects = build / "obj"
    library = build / "lib"
    for directory in (modules, objects, library):
        directory.mkdir(parents=True)
    compiler = shutil.which(os.environ.get("FC", "gfortran"))
    if not compiler:
        print("BLOCKED: gfortran not found")
        return 2
    prefix = root / "build" / "re2-install"
    if not (prefix / "lib" / "libpraxo_re2.dll.a").is_file():
        print("BLOCKED: RE2 bridge not built")
        return 2
    archiver = shutil.which("ar")
    if not archiver:
        print("BLOCKED: ar not found")
        return 2
    env = os.environ.copy()
    env["PATH"] = str(Path(compiler).parent) + os.pathsep + env["PATH"]
    flags = ["-std=f2008", "-Wall", "-Wextra", "-Werror", "-fcheck=all",
             "-ffree-line-length-none", "-fbacktrace", "-g", "-J", str(modules)]
    compiled = []
    sources = [root / "src" / f"praxo_{name}.f90" for name in MODULES]
    sources += [root / "src" / "adapters" / f"praxo_{name}.f90" for name in (
        "otel_w3c", "otel_lifecycle_payload", "otel_lifecycle")]
    for source in sources:
        target = objects / f"{source.stem}.o"
        run([compiler, *flags, "-c", str(source), "-o", str(target)],
            build, env, 600)
        compiled.append(str(target))
    archive = library / "libpraxo_fortran.a"
    run([archiver, "rcs", str(archive), *compiled], build, env, 120)
    consumer = build / "allow_deny.f90"
    shutil.copyfile(root / "tests" / "consumer_allow_deny.f90", consumer)
    executable = build / ("consumer_allow_deny.exe" if os.name == "nt" else "consumer_allow_deny")
    run([compiler, "-std=f2008", "-ffree-line-length-none", "-I", str(modules),
         "-J", str(modules), "-o", str(executable), str(consumer),
         "-Wl,--whole-archive", str(archive), "-Wl,--no-whole-archive",
         "-L", str(prefix / "lib"), "-lpraxo_re2"], build, env, 120)
    env["PATH"] = str(prefix / "bin") + os.pathsep + env["PATH"]
    for mode in ("allow", "deny"):
        result = subprocess.run([str(executable), mode], cwd=build, env=env,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=60, text=True)
        print(result.stdout.strip())
        if result.returncode != 0:
            print(f"consumer {mode} failed with code {result.returncode}")
            return 1
    print("PASS: packaged Fortran consumer allow and deny")
    return 0


if __name__ == "__main__":
    sys.exit(main())
