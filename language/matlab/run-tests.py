import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
CORE = ROOT.parent / "matlab-octave-core"


def main():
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
                    "--eval", "run_tests"], cwd=CORE, env=environment, check=True, timeout=120)
    subprocess.run([executable, "--quiet", "--no-history", "--no-init-file", "--no-site-file",
                    "--path", str(CORE), "--path", str(ROOT), "--path", str(ROOT / "tests"),
                    "--eval", "candidate_tests"], cwd=CORE, check=True, timeout=120)
    subprocess.run([executable, "--quiet", "--no-history", "--no-init-file", "--no-site-file",
                    "--path", str(CORE), "--path", str(ROOT), "--path", str(CORE / "tests"),
                    "--path", str(CORE / "tool"),
                    "--eval", "test_portable_config_validation"],
                   cwd=CORE, check=True, timeout=120)
    for name, directory in (("hitl_example", ROOT / "examples" / "hitl"),
                            ("session_checkpoint_example", ROOT / "examples" / "session-checkpoint")):
        subprocess.run([executable, "--quiet", "--no-history", "--no-init-file", "--no-site-file",
                        "--path", str(CORE), "--path", str(directory),
                        "--eval", name], cwd=CORE, check=True, timeout=120)


if __name__ == "__main__":
    main()
