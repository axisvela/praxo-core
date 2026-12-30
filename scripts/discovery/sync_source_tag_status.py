import argparse
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[2]


def synchronize(root, check=False):
    records = json.loads(
        (root / "spec/release-records/0.4.0/runners.json").read_text(encoding="utf-8")
    )
    bindings = json.loads(
        (root / "spec/implementation-bindings.json").read_text(encoding="utf-8")
    )
    current = {
        (language, tag)
        for group in bindings["releaseGroups"]
        for language, tag in group["releases"].items()
    }
    changed = []
    for row in records["runners"]:
        tag = row["releaseTag"]
        if (row["language"], tag) not in current:
            continue
        if row.get("sourceTagStatus") != "pushed-source-tag":
            continue
        path = root / "spec/parity" / (tag.split("/")[0] + ".md")
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        blocks = []
        for block in text.split("\n\n"):
            if tag in block:
                block = re.sub(
                    r"is a staged tag not created on\s+origin",
                    "is pushed to origin", block,
                )
                block = re.sub(
                    r"staged tag not created on\s+origin|staged and\s+not created on\s+origin|tag not created on\s+origin",
                    "source tag pushed to origin", block,
                )
                block = block.replace(
                    "The source tag is staged and not created on origin",
                    "The source tag is pushed to origin",
                )
                block = block.replace("staged source release", "source release")
                block = block.replace("is source tag pushed to origin", "is pushed to origin")
                block = block.replace("staged tag `" + tag + "`", "source tag `" + tag + "`")
            blocks.append(block)
        updated = "\n\n".join(blocks)
        if updated != text:
            changed.append(path.relative_to(root).as_posix())
            if not check:
                path.write_text(updated, encoding="utf-8", newline="\n")
    return changed


def main(argv=None, root=ROOT):
    parser = argparse.ArgumentParser(description="Reconcile parity prose with recorded current source-tag status; does not verify remote tags.")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    changed = synchronize(root, args.check)
    for path in changed:
        print(("stale: " if args.check else "updated: ") + path)
    return int(args.check and bool(changed))


if __name__ == "__main__":
    raise SystemExit(main())
