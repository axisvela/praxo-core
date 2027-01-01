from pathlib import Path
import os
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "build" / "live-model-example"
BUILD.mkdir(parents=True, exist_ok=True)
sources = [
    ROOT / "src" / "praxo_types.f90",
    ROOT / "src" / "praxo_lifecycle.f90",
    ROOT / "src" / "praxo_unicode.f90",
    ROOT / "src" / "praxo_interfaces.f90",
    ROOT / "src" / "praxo_json.f90",
    ROOT / "src" / "praxo_context.f90",
    ROOT / "src" / "praxo_stream.f90",
    ROOT / "src" / "praxo_pattern.f90",
    ROOT / "src" / "praxo_schema.f90",
    ROOT / "src" / "praxo_middleware.f90",
    ROOT / "src" / "praxo_openai.f90",
    ROOT / "src" / "praxo_agent_types.f90",
    ROOT / "src" / "praxo_agent_hooks.f90",
    ROOT / "src" / "praxo_agent.f90",
    Path(__file__).with_name("live_model_example.f90"),
]
compiler = shutil.which("gfortran")
if not compiler:
    sys.exit("gfortran not found")
subprocess.run(
    [compiler, "-std=f2008", "-Wall", "-Wextra", "-Werror", "-fcheck=all",
     "-ffree-line-length-none", "-I", str(BUILD), "-J", str(BUILD), "-c",
     *[str(source) for source in sources]],
    cwd=BUILD,
    check=True,
)
objects = sorted(path.name for path in BUILD.glob("*.o"))
executable = BUILD / "live_model_example"
link = ["-L", str(ROOT / "build" / "re2-install" / "lib"), "-lpraxo_re2"]
subprocess.run(
    [compiler, "-o", str(executable), *objects, *link],
    cwd=BUILD,
    check=True,
)
if os.environ.get("PRAXO_RUN_LIVE") != "1":
    print(f"built {executable}")
    sys.exit(0)
env = os.environ.copy()
runtime = ROOT / "build" / "re2-install" / "bin"
paths = [str(Path(compiler).parent)]
if runtime.is_dir():
    paths.append(str(runtime))
env["PATH"] = os.pathsep.join(paths + [env.get("PATH", "")])
subprocess.run([str(executable)], cwd=BUILD, env=env, check=True)
