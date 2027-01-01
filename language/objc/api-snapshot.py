import argparse
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]


RELEASE_HEADERS = ("PraxoJSON.h", "PraxoWire.h", "PraxoCore.h", "PraxoOpenAI.h",
                   "PraxoLifecycle.h", "PraxoLifecycleOtel.h")
CONTRACT04_HEADER = "PraxoContract04.h"
CANDIDATE_HEADER = "PraxoCandidate.h"


def header_text(include_candidate=False, include_contract04=True):
    names = list(RELEASE_HEADERS)
    if include_contract04:
        names.append(CONTRACT04_HEADER)
    if include_candidate:
        names.append(CANDIDATE_HEADER)
    parts = [
        (ROOT / "src" / name).read_text(encoding="utf-8")
        for name in names
    ]
    return "\n".join(parts)


def declared_symbols(include_candidate=False, include_contract04=True):
    text = header_text(include_candidate, include_contract04)
    declarations = re.findall(
        r"(?:FOUNDATION_EXPORT|extern)\s+(.+?);", text, re.DOTALL
    )
    symbols = []
    for raw in declarations:
        declaration = re.sub(r"\s+", " ", raw).strip()
        declaration = declaration.replace("( ", "(").replace(" )", ")")
        if "PXR" in declaration:
            symbols.append(declaration)
    for name in ("PraxoLifecycle.h", "PraxoLifecycleOtel.h"):
        lifecycle = (ROOT / "src" / name).read_text(encoding="utf-8")
        symbols.extend(re.sub(r"\s+", " ", item).strip() for item in
                       re.findall(r"(?:@interface\s+[^:\n]+|[-+]\s*\([^;]+;|@property[^;]+;)", lifecycle))
    return sorted(set(symbols))


def source_version(name):
    text = "\n".join(
        (ROOT / "src" / filename).read_text(encoding="utf-8")
        for filename in ("PraxoWire.m", "PraxoCandidateOptions.m")
    )
    match = re.search(
        r'NSString \*const ' + re.escape(name) + r' = @"([^"]+)";', text
    )
    if not match:
        raise ValueError("missing " + name)
    return match.group(1)


def snapshot(candidate=False):
    released = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    spec = source_version(
        "PXRCandidateTargetSpecVersion" if candidate else "PXRSpecVersion"
    )
    sdk = (
        (ROOT / "CANDIDATE_VERSION").read_text(encoding="utf-8").strip()
        if candidate
        else source_version("PXRSDKVersion")
    )
    symbols = declared_symbols(
        include_candidate=(candidate or sdk == released),
        include_contract04=not candidate,
    )
    if not any("PXRParseToolCall" in item for item in symbols):
        raise ValueError("no public Objective-C declarations found")
    lines = [
        "# PRAXO-CORE Objective-C Core API " + sdk,
        "# SPEC_VERSION " + spec,
    ]
    if candidate and sdk != released:
        lines.append("# Candidate only; target execution contract 0.3.0; not accepted")
    lines.extend(["", *symbols, ""])
    return "\n".join(lines)


def header_has_symbol(header, symbol):
    if symbol in header:
        return True
    leaf = symbol.rsplit(".", 1)[-1]
    if leaf in header:
        return True
    parts = [part for part in leaf.split(":") if part]
    return bool(parts) and all(part in header for part in parts)


def parity_errors():
    text = (REPO / "spec/parity/objc.md").read_text(encoding="utf-8")
    spec = source_version("PXRSpecVersion")
    header = header_text(True, include_contract04=True)
    errors = []
    if "- SPEC_VERSION: " + spec not in text.splitlines():
        errors.append("contract version mismatch")
    rows = 0
    for line in text.splitlines():
        if not line.startswith("| `"):
            continue
        cells = line.split("|")
        raw = cells[2] if len(cells) > 2 else ""
        match = re.search(r"`([^`]+)`", raw)
        symbol = match.group(1) if match else raw.strip(" `")
        if not header_has_symbol(header, symbol):
            errors.append("missing parity symbol: " + symbol)
        rows += 1
    if rows == 0:
        errors.append("empty parity inventory")
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--candidate", action="store_true")
    args = parser.parse_args()
    version = (
        (ROOT / "CANDIDATE_VERSION").read_text(encoding="utf-8").strip()
        if args.candidate
        else source_version("PXRSDKVersion")
    )
    target = ROOT / "api" / f"{version}.txt"
    content = snapshot(args.candidate)
    errors = parity_errors()
    if errors:
        raise ValueError("\n".join(errors))
    if args.check:
        if not target.is_file() or target.read_text(encoding="utf-8") != content:
            print("Objective-C API snapshot is missing or stale", file=sys.stderr)
            return 1
        print("Objective-C API snapshot and parity are current")
    else:
        target.parent.mkdir(exist_ok=True)
        target.write_text(content, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
