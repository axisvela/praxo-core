import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
CORE = ROOT.parent / "matlab-octave-core"


def exe_snapshot():
    return {str(path.resolve()).lower() for path in ROOT.parents[1].rglob("*.exe")}


def main():
    before = exe_snapshot()
    parser = argparse.ArgumentParser()
    parser.add_argument("--octave", default=os.environ.get("OCTAVE", "octave-cli"))
    args = parser.parse_args()
    executable = shutil.which(args.octave)
    if not executable:
        parser.error("Octave CLI not found; set OCTAVE or pass --octave")
    subprocess.run([sys.executable, str(ROOT / "api-snapshot.py"), "--check"], check=True)
    subprocess.run([sys.executable, str(ROOT / "api-snapshot.py"), "--candidate", "--check"],
                   check=True)
    environment = os.environ.copy()
    environment["PRAXO_PYTHON"] = sys.executable
    environment["OCTAVE"] = executable
    subprocess.run([executable, "--quiet", "--no-history", "--no-init-file", "--no-site-file",
                    "--eval", "run_tests"], cwd=CORE, env=environment, check=True, timeout=180)
    subprocess.run([executable, "--quiet", "--no-history", "--no-init-file", "--no-site-file",
                    "--path", str(CORE), "--path", str(ROOT), "--path", str(ROOT / "tests"),
                    "--eval", "candidate_tests"], cwd=CORE, check=True, timeout=120)
    paths = ["--path", str(CORE), "--path", str(ROOT), "--path", str(CORE / "tests"),
             "--path", str(CORE / "tool")]
    for name in ("test_contract04_governance", "test_contract04_config",
                 "test_contract04_mcp_lifecycle", "test_contract04_mcp_transport",
                 "test_contract04_delegation", "test_contract04_delegation_agent", "test_portable_config_validation"):
        subprocess.run([executable, "--quiet", "--no-history", "--no-init-file",
                        "--no-site-file", *paths, "--eval", name],
                       cwd=CORE, env=environment, check=True, timeout=300)
    for name, directory in (("hitl_example", ROOT / "examples" / "hitl"),
                            ("session_checkpoint_example", ROOT / "examples" / "session-checkpoint")):
        subprocess.run([executable, "--quiet", "--no-history", "--no-init-file", "--no-site-file",
                        "--path", str(CORE), "--path", str(directory),
                        "--eval", name], cwd=CORE, check=True, timeout=120)
    new_exes = sorted(exe_snapshot() - before)
    if new_exes:
        raise RuntimeError("new executable files generated: " + ", ".join(new_exes[:5]))
    print("MATLAB source tests passed generatedExe=0 nativeMatlab=unverified")


if __name__ == "__main__":
    main()
