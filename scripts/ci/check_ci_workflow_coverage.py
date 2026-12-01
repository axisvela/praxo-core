from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github" / "workflows"
LANGUAGE = ROOT / "language"
EXCLUDED = {
    "matlab-octave-core",
    "go",
    "clojure",
    "fsharp",
    "groovy",
    "javascript",
    "kotlin",
    "opencl",
    "scala",
}


def workflow_names() -> list[Path]:
    return sorted(
        path for path in WORKFLOWS.glob("*.yml")
        if path.name.startswith("ci")
    )


def language_paths() -> list[str]:
    return sorted(
        path.name for path in LANGUAGE.iterdir()
        if path.is_dir() and path.name not in EXCLUDED
    )


def text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def main() -> int:
    paths = {path.name: text(path) for path in workflow_names()}
    missing = []
    for language in language_paths():
        owned = any(
            name != "ci.yml" and not name.startswith(("ci-examples", "ci-tutorial"))
            and f'"language/{language}/**"' in body
            and re.search(rf"^  {re.escape(language)}(?:-windows)?-(?:conformance|core):", body, re.M)
            for name, body in paths.items()
        )
        if not owned:
            missing.append(language)
    if missing:
        print("uncovered language workflows: " + ", ".join(missing), file=sys.stderr)
        return 1
    print(f"CI workflow coverage ok: {len(language_paths())} languages")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
