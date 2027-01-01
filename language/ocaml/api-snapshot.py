import argparse
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parent
SRC = ROOT / "src"
REPO = ROOT.parents[1]


def interface():
    return "\n".join([
        (SRC / "praxo_core.mli").read_text(encoding="utf-8"),
        (SRC / "praxo_observation.mli").read_text(encoding="utf-8"),
        (SRC / "adapters" / "praxo_otlp.mli").read_text(encoding="utf-8"),
    ])


def released_interfaces():
    for path in (
        SRC / "praxo_core.mli",
        SRC / "praxo_candidate.mli",
        SRC / "praxo_observation.mli",
        SRC / "adapters" / "praxo_otlp.mli",
    ):
        yield path.read_text(encoding="utf-8")


def type_source():
    return (SRC / "praxo_types.ml").read_text(encoding="utf-8")


def snapshot():
    sdk = re.search(r'let sdk_version = "([^"]+)"', type_source())
    declared_spec = re.search(r'let spec_version = "([^"]+)"', type_source())
    if not sdk or not declared_spec:
        raise ValueError("OCaml SDK or contract version is missing")
    version_file = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if sdk[1] != version_file:
        raise ValueError("OCaml SDK version does not match VERSION")
    lines = ["# PRAXO-CORE OCaml Core API " + sdk[1],
             "# SPEC_VERSION " + declared_spec[1], ""]
    for text in released_interfaces():
        for raw in text.splitlines():
            line = raw.strip()
            if line.startswith("val ") or line.startswith("type ") or line.startswith("exception "):
                if line.startswith("val "):
                    line = line.split("[@@ocaml.doc", 1)[0].rstrip()
                lines.append(line)
    if len(lines) <= 3:
        raise ValueError("no public OCaml declarations found")
    return "\n".join(lines) + "\n"


def parity_errors():
    text = (REPO / "spec/parity/ocaml.md").read_text(encoding="utf-8")
    mli = interface() + "\n" + (SRC / "praxo_correlation_propagation.ml").read_text(encoding="utf-8")
    spec = re.search(r'let spec_version = "([^"]+)"', type_source())[1]
    errors = []
    sdk = re.search(r'let sdk_version = "([^"]+)"', type_source())[1]
    if "- Tier: core" not in text.splitlines():
        errors.append("OCaml parity tier is not core")
    if "- SPEC_VERSION: " + spec not in text.splitlines():
        errors.append("contract version mismatch")
    if "`ocaml/v" + sdk + "`" not in text:
        errors.append("parity release tag does not match VERSION")
    rows = 0
    for line in text.splitlines():
        if not line.startswith("| `"):
            continue
        if "candidate" in line.lower():
            continue
        cells = line.split("|")
        symbol = cells[2].strip(" `")
        name = symbol.split(".")[-1]
        if not re.search(r"^(val|type|exception|let)\s+" + re.escape(name) + r"\b", mli, re.MULTILINE):
            errors.append("missing parity declaration: " + symbol)
        rows += 1
    if rows == 0:
        errors.append("empty parity inventory")
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    sdk = re.search(r'let sdk_version = "([^"]+)"', type_source())[1]
    target = ROOT / "api" / f"{sdk}.txt"
    content = snapshot()
    errors = parity_errors()
    if errors:
        raise ValueError("\n".join(errors))
    if args.check:
        if not target.is_file() or target.read_text(encoding="utf-8") != content:
            print("OCaml API snapshot is missing or stale", file=sys.stderr)
            return 1
        print("OCaml API snapshot and parity are current")
    else:
        target.parent.mkdir(exist_ok=True)
        target.write_text(content, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
