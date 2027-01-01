from pathlib import Path
import os
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = ROOT / "build" / "weather-simulation-review"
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
    ROOT / "src" / "praxo_agent_types.f90",
    ROOT / "src" / "praxo_agent_hooks.f90",
    ROOT / "src" / "praxo_agent.f90",
    HERE / "main.f90",
]

compiler = os.getenv("GFORTRAN", "gfortran")
if Path(compiler).is_file():
    gfortran = compiler
else:
    gfortran = shutil.which(compiler) or ""
if not gfortran:
    sys.exit("gfortran not found")

subprocess.run(
    [gfortran, "-std=f2008", "-Wall", "-Wextra", "-Werror", "-fcheck=all",
     "-ffree-line-length-none", "-I", str(BUILD), "-J", str(BUILD), "-c",
     *[str(source) for source in sources]],
    cwd=BUILD,
    check=True,
)
objects = sorted(path.name for path in BUILD.glob("*.o"))
executable = BUILD / "weather_simulation_review"
link = ["-L", str(ROOT / "build" / "re2-install" / "lib"), "-lpraxo_re2"]
if os.name != "nt":
    origin = "@loader_path" if sys.platform == "darwin" else "$ORIGIN"
    link.append(f"-Wl,-rpath,{origin}/../re2-install/lib")
subprocess.run(
    [gfortran, "-o", str(executable), *objects, *link],
    cwd=BUILD,
    check=True,
)
env = os.environ.copy()
runtime = ROOT / "build" / "re2-install" / "bin"
paths = [str(Path(gfortran).parent)]
if runtime.is_dir():
    paths.append(str(runtime))
env["PATH"] = os.pathsep.join(paths + [env.get("PATH", "")])
result = subprocess.run(
    [str(executable)],
    cwd=BUILD,
    env=env,
    stdin=subprocess.DEVNULL,
    capture_output=True,
    text=True,
    timeout=120,
)
if result.returncode != 0:
    print(result.stdout, file=sys.stderr)
    print(result.stderr, file=sys.stderr)
    raise SystemExit("Fortran weather review app failed")
print(result.stdout, end="")
for marker in (
    "success: wx-100 bias=.050 rmse=.367 status=draft_only writes=0 reads=1",
    "publish: AGENT_TOOL_NOT_ALLOWED reads=0",
    "deny: AGENT_POLICY_DENIED reads=0",
    "failure: WEATHER_SOURCE_UNAVAILABLE reads=1",
):
    if marker not in result.stdout:
        raise SystemExit(f"missing marker: {marker}")
print("Fortran weather simulation review: passed (review-only)")


