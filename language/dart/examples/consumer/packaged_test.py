from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DART = Path(os.environ.get("DART", r"D:/dev/dart/dart-sdk/bin/dart.exe"))


def main() -> int:
    package_root = Path(__file__).resolve().parents[2]
    consumer_source = Path(__file__).resolve().parent / "candidate_consumer.dart"
    if not DART.exists():
        print(f"missing dart executable: {DART}", file=sys.stderr)
        return 2
    with tempfile.TemporaryDirectory(prefix="praxo-dart-packaged-") as temporary:
        root = Path(temporary)
        package = root / "praxo_core"
        package.mkdir()
        shutil.copy(package_root / "pubspec.yaml", package / "pubspec.yaml")
        shutil.copytree(package_root / "lib", package / "lib")
        consumer = root / "consumer"
        (consumer / "bin").mkdir(parents=True)
        (consumer / "pubspec.yaml").write_text(
            "\n".join(
                [
                    "name: praxo_consumer",
                    "publish_to: none",
                    "environment:",
                    '  sdk: ">=3.0.0 <4.0.0"',
                    "dependencies:",
                    "  praxo_core:",
                    "    path: ../praxo_core",
                    "",
                ]
            ),
            encoding="utf-8",
        )
        shutil.copy(consumer_source, consumer / "bin" / "main.dart")
        environment = dict(os.environ)
        environment["PUB_CACHE"] = str(root / "pubcache")
        get = subprocess.run(
            [str(DART), "pub", "get", "--offline"],
            cwd=consumer,
            env=environment,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=180,
        )
        if get.returncode != 0:
            sys.stderr.write(get.stdout)
            sys.stderr.write(get.stderr)
            return 1
        run = subprocess.run(
            [str(DART), "run", "bin/main.dart"],
            cwd=consumer,
            env=environment,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=180,
        )
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            return 1
        expected = {"allow: recorded; effects=1", "deny: policy rejected; effects=0"}
        if not expected.issubset(set(run.stdout.splitlines())):
            sys.stderr.write("packaged consumer output incomplete\n")
            return 1
        print("dart packaged consumer passed")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
