import json
from pathlib import Path


def published_go_version(root: Path) -> str:
    data = json.loads(
        (root / "docs/getting-started/agent-integration.json").read_text(encoding="utf-8")
    )
    return next(
        item["version"] for item in data["languages"] if item["language"] == "Go"
    )
