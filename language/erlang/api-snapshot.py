import argparse
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]
CANDIDATE_PREFIX = "praxo_candidate"


def version(candidate=False):
    sdk = (ROOT / ("CANDIDATE_VERSION" if candidate else "VERSION")).read_text(
        encoding="utf-8"
    ).strip()
    if candidate:
        module = (ROOT / "src/praxo_candidate.erl").read_text(encoding="utf-8")
        module_version = re.search(r'version\(\)\s*->\s*<<"([^"]+)">>', module)
        target = re.search(r'target_spec_version\(\)\s*->\s*<<"([^"]+)">>', module)
        if not module_version or module_version[1] != sdk:
            raise ValueError("Erlang candidate SDK version does not match CANDIDATE_VERSION")
        if not target:
            raise ValueError("Erlang candidate target contract version is missing")
        return sdk, target[1]
    models = (ROOT / "src/praxo_models.erl").read_text(encoding="utf-8")
    sdk_match = re.search(r'sdk_version\(\)\s*->\s*<<"([^"]+)">>', models)
    spec_match = re.search(r'spec_version\(\)\s*->\s*<<"([^"]+)">>', models)
    if not sdk_match or sdk_match[1] != sdk:
        raise ValueError("Erlang SDK version does not match VERSION")
    if not spec_match:
        raise ValueError("Erlang contract version is missing")
    return sdk, spec_match[1]


def is_candidate_module(module):
    return module.startswith(CANDIDATE_PREFIX)


def snapshot(candidate=False):
    sdk, spec = version(candidate)
    if candidate:
        lines = [
            "# PRAXO-CORE Erlang Candidate API " + sdk,
            "# TARGET_SPEC_VERSION " + spec,
            "# Candidate surface; target contract 0.3.0; released execution contract 0.4.0",
            "",
        ]
    else:
        lines = ["# PRAXO-CORE Erlang Core API " + sdk, "# SPEC_VERSION " + spec, ""]
    modules = []
    for path in (ROOT / "src").rglob("*.erl"):
        text = path.read_text(encoding="utf-8")
        module = re.search(r"-module\((\w+)\)", text)[1]
        if candidate and not is_candidate_module(module):
            continue
        functions = set()
        for block in re.findall(r"-export\(\[(.*?)\]\)\.", text, re.DOTALL):
            for name, arity in re.findall(r"(\w+)\s*/\s*(\d+)", block):
                functions.add((name, int(arity)))
        if not functions:
            raise ValueError("missing exports: " + module)
        modules.append((module, functions))
    for module, functions in sorted(modules):
        lines.append("## " + module)
        for name, arity in sorted(functions):
            lines.append(f"{module}.{name}/{arity}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def parity_errors():
    text = (REPO / "spec/parity/erlang.md").read_text(encoding="utf-8")
    _, spec = version()
    api = snapshot() + "\n" + snapshot(candidate=True)
    errors = []
    if "- Tier: core" not in text.splitlines():
        errors.append("Erlang parity tier is not core")
    if "- SPEC_VERSION: " + spec not in text.splitlines():
        errors.append("contract version mismatch")
    sdk = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if "`erlang/v" + sdk + "`" not in text:
        errors.append("parity release tag does not match VERSION")
    rows = 0
    for line in text.splitlines():
        if not line.startswith("| `"):
            continue
        cells = line.split("|")
        symbol = cells[2].strip(" `")
        if not re.fullmatch(r"\w+\.\w+/\d+", symbol):
            errors.append("invalid Erlang symbol: " + symbol)
        elif ("## " + symbol.split(".")[0]) not in api or symbol not in api:
            errors.append("missing Erlang export: " + symbol)
        rows += 1
    if rows == 0:
        errors.append("empty parity inventory")
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--candidate", action="store_true")
    args = parser.parse_args()
    sdk, _ = version(args.candidate)
    name = f"candidate-{sdk}.txt" if args.candidate else f"{sdk}.txt"
    target = ROOT / "api" / name
    content = snapshot(args.candidate)
    errors = parity_errors()
    if errors:
        raise ValueError("\n".join(errors))
    if args.check:
        if not target.is_file() or target.read_text(encoding="utf-8") != content:
            print(f"Erlang API snapshot is missing or stale: {name}", file=sys.stderr)
            return 1
        print(f"Erlang API snapshot and parity are current: {name}")
    else:
        target.parent.mkdir(exist_ok=True)
        target.write_text(content, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
