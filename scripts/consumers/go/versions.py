import json
from pathlib import Path


def published_go_version(root: Path) -> str:
    data = json.loads((root / "language/registry-metadata.json").read_text(encoding="utf-8"))
    return str(data["Go"]["published_version"]).removeprefix("v")
