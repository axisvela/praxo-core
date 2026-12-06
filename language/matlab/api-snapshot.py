import argparse
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parent
CORE = ROOT.parent / "matlab-octave-core"
CANDIDATE = ROOT / "+praxo"
REPO = ROOT.parents[1]


def declared(name):
    local = CANDIDATE / (name + ".m")
    path = local if local.is_file() else CORE / "+praxo" / (name + ".m")
    return re.search(r"value = '([^']+)'", path.read_text(encoding="utf-8"))[1]


def version():
    sdk = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    declared_sdk = declared("sdk_version")
    declared_spec = declared("spec_version")
    if declared_sdk != sdk:
        raise ValueError("MATLAB/Octave SDK version does not match VERSION")
    return sdk, declared_spec


def candidate_version():
    return (ROOT / "CANDIDATE_VERSION").read_text(encoding="utf-8").strip()


def candidate_target_spec():
    return "0.3.0"


def merged():
    files = {}
    for path in (CORE / "+praxo").glob("*.m"):
        files[path.name.casefold()] = path
    for path in CANDIDATE.glob("*.m"):
        if path.name.casefold() == "candidateinternal.m":
            continue
        files[path.name.casefold()] = path
    return sorted(files.values(), key=lambda path: path.name.casefold())


def declarations(paths):
    lines = []
    for path in paths:
        text = path.read_text(encoding="utf-8")
        if text.startswith("classdef PluginProcess < handle"):
            lines.extend(["praxo.PluginProcess(config)",
                          "praxo.PluginProcess.invoke(service, method, payload, timeout)",
                          "praxo.PluginProcess.stop()"])
            continue
        match = re.match(r"function\s+([^\n]+)", text)
        if not match or not re.search(r"\b" + re.escape(path.stem) + r"\s*\(", match[1]):
            raise ValueError("invalid public function declaration: " + str(path))
        lines.append("praxo." + match[1].strip())
    return lines


def snapshot():
    sdk, spec = version()
    lines = ["# PRAXO-CORE MATLAB/Octave Core API " + sdk,
             "# SPEC_VERSION " + spec, ""]
    return "\n".join(lines + declarations(merged())) + "\n"


def candidate_snapshot():
    sdk = candidate_version()
    lines = ["# PRAXO-CORE MATLAB/Octave Candidate API " + sdk,
             "# TARGET_SPEC_VERSION " + candidate_target_spec(), ""]
    paths = sorted(CANDIDATE.glob("candidate_*.m"), key=lambda path: path.name.casefold())
    return "\n".join(lines + declarations(paths)) + "\n"


def parity_errors():
    text = (REPO / "spec/parity/matlab.md").read_text(encoding="utf-8")
    sdk, spec = version()
    errors = []
    if "- Tier: core" not in text.splitlines():
        errors.append("MATLAB/Octave parity tier is not core")
    if "- SPEC_VERSION: " + spec not in text.splitlines():
        errors.append("contract version mismatch")
    if "`matlab/v" + sdk + "`" not in text:
        errors.append("parity release tag does not match VERSION")
    rows = 0
    for line in text.splitlines():
        if not line.startswith("| `"):
            continue
        cells = line.split("|")
        symbol = cells[2].strip(" `")
        name = symbol[6:] + ".m"
        found = ((CORE / "+praxo" / name).is_file() or
                 (CANDIDATE / name).is_file()) if symbol.startswith("praxo.") else False
        if not found:
            errors.append("missing parity function: " + symbol)
        rows += 1
    if rows == 0:
        errors.append("empty parity inventory")
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--candidate", action="store_true")
    args = parser.parse_args()
    sdk, _ = version()
    if args.candidate:
        version_value = candidate_version()
        target = ROOT / "api" / f"candidate-{version_value}.txt"
        content = candidate_snapshot()
        label = "MATLAB/Octave candidate API"
    else:
        target = ROOT / "api" / f"{sdk}.txt"
        content = snapshot()
        label = "MATLAB/Octave API"
    errors = parity_errors()
    if errors:
        raise ValueError("\n".join(errors))
    if args.check:
        if not target.is_file() or target.read_text(encoding="utf-8") != content:
            print(label + " snapshot is missing or stale", file=sys.stderr)
            return 1
        print(label + " snapshot and parity are current")
    else:
        target.parent.mkdir(exist_ok=True)
        target.write_text(content, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
