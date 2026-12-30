from __future__ import annotations

import argparse
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[2]
ALIASES = {"Octave": "GNU Octave", "OCaml / Caml": "OCaml", "Delphi": "Delphi / Free Pascal"}
SOURCE_DECLARATIONS = {
    "Go": ("language/go/internal/spec/spec.go", "referenceContractVersion"),
    "Python": ("language/python/praxo/__init__.py", "SPEC_VERSION"),
    "TypeScript": ("language/typescript/src/index.ts", "SPEC_VERSION"),
    "Java": ("language/java/src/main/java/com/axisvela/praxo/Version.java", "SPEC_VERSION"),
    "Rust": ("language/rust/src/lib.rs", "SPEC_VERSION"),
    "C#": ("language/csharp/Praxo.Core/PraxoSpec.cs", "SPEC_VERSION"),
    "C": ("language/c/include/praxo.h", "PRAXO_SPEC_VERSION"),
    "C++": ("language/cpp/include/praxo/contract04.hpp", "kSpecVersion"),
    "PowerShell": ("language/powershell/praxo-core-ps/praxo-core-ps.psd1", "PraxoSpecVersion"),
    "PHP": ("language/php/src/SpecVersion.php", "SPEC_VERSION"),
    "Ruby": ("language/ruby/lib/praxo/contract.rb", "SPEC_VERSION"),
    "Lua": ("language/lua/praxo/spec.lua", "version"),
    "Swift": ("language/swift/Sources/PraxoCore/Contract04/Contract04Version.swift", "specVersion"),
    "Julia": ("language/julia/src/PraxoCore.jl", "SPEC_VERSION"),
    "R": ("language/r/R/config04.R", "spec_version"),
    "Haskell": ("language/haskell/src/Praxo/Wire.hs", "specVersion"),
    "Fortran": ("language/fortran/src/praxo_types.f90", "PRAXO_SPEC_VERSION"),
    "Dart": ("language/dart/lib/src/version.dart", "SPEC_VERSION"),
    "MATLAB": ("language/matlab-octave-core/+praxo/spec_version.m", "value"),
    "Octave": ("language/matlab-octave-core/+praxo/spec_version.m", "value"),
    "Perl": ("language/perl/lib/Praxo/Core.pm", "SPEC_VERSION"),
    "Delphi": ("language/delphi/src/praxo.pas", "PraxoSpecVersion"),
    "OCaml / Caml": ("language/ocaml/src/praxo_types.ml", "spec_version"),
    "Objective-C": ("language/objc/src/PraxoWire.m", "PXRSpecVersion"),
    "Elixir": ("language/elixir/lib/praxo/spec_version.ex", "@spec_version"),
    "Erlang": ("language/erlang/src/praxo_models.erl", "spec_version"),
    "Nim": ("language/nim/src/praxo/version.nim", "praxoRuntimeSpecVersion"),
    "V": ("language/v/praxo/contract04_meta.v", "contract04_spec_version"),
    "D": ("language/d/source/contract.d", "praxoSpecVersion"),
    "Zig": ("language/zig/src/contract04/spec.zig", "SPEC_VERSION"),
    "COBOL": ("language/cobol/SPEC_VERSION", None),
}
EXTRA_DECLARATIONS = {
    "C++": ("language/cpp/conformance/contract.hpp", "kSpecVersion"),
    "Swift": ("language/swift/Sources/PraxoConformance/main.swift", "praxoSpecVersion"),
    "Zig": ("language/zig/src/conformance.zig", "praxo_spec_version"),
}
STATUS_PAGES = (
    "project/planning/roadmap.md", "project/status/contract-status.md",
    "languages/registry-status.md", "project/evaluation/maintenance-baseline.md",
    "reference/contract-0-4.md",
)


def _text(root: Path, relative: str) -> str:
    return (root / relative).read_text(encoding="utf-8")


def _json(root: Path, relative: str):
    return json.loads(_text(root, relative))


def _rows(text: str) -> list[list[str]]:
    return [
        [cell.strip() for cell in line.strip("|").split("|")]
        for line in text.splitlines() if line.startswith("| ")
    ]


def source_version(root: Path, declaration: tuple[str, str | None]) -> str:
    relative, symbol = declaration
    text = _text(root, relative)
    if symbol is None:
        value = text.strip()
        if re.fullmatch(r"\d+\.\d+\.\d+", value):
            return value
    else:
        matches = re.findall(r"(?<!\w)" + re.escape(symbol) + r"""(?!\w)[^\n]*?['"](\d+\.\d+\.\d+)['"]""", text)
        if len(matches) == 1:
            return matches[0]
    raise ValueError(f"{relative}: missing or ambiguous source contract declaration")


def inventory(root: Path = ROOT) -> dict:
    active = _text(root, "spec/SPEC_VERSION").strip()
    groups = _json(root, "spec/implementation-bindings.json")["releaseGroups"]
    bindings = {(name, tag): group["specVersion"]
                for group in groups for name, tag in group["releases"].items()}
    for row in _json(root, "spec/implementation-bindings.json").get("historicalReleaseBindings", []):
        bindings[(row["language"], row["releaseTag"])] = row["specVersion"]
    metadata = _json(root, "language/registry-metadata.json")
    matrix = _text(root, "spec/languages.md").split("## Matrix\n", 1)[1].split("\n## CI Coverage", 1)[0]
    entries = []
    for cells in _rows(matrix):
        if len(cells) != 6 or cells[0] in {"Language", "---"}:
            continue
        name, tier, status, tag, _, _ = cells
        tag = tag.strip("`")
        entry = {"language": name, "tier": tier, "status": status, "tag": tag,
                 "boundSpecVersion": bindings.get((name, tag))}
        if status == "released" and tier.startswith("Core"):
            entry["sourceSpecVersion"] = source_version(root, SOURCE_DECLARATIONS[name])
            entry["metadataSpecVersion"] = metadata[ALIASES.get(name, name)]["spec_version"]
        entries.append(entry)
    return {"activeSpecVersion": active, "bindingPairCount": len(bindings), "entries": entries}


def validate(root: Path = ROOT) -> list[str]:
    data = inventory(root)
    metadata = _json(root, "language/registry-metadata.json")
    errors = []
    active = data["activeSpecVersion"]
    entries = data["entries"]
    core = [e for e in entries if e["status"] == "released" and e["tier"].startswith("Core")]
    other = [e for e in entries if e["status"] == "released" and not e["tier"].startswith("Core")]
    planned = [e for e in entries if e["status"] == "planned"]
    runners = {(r["language"], r["releaseTag"]): r
               for r in _json(root, "spec/release-records/0.4.0/runners.json")["runners"]}
    claims = _json(root, "spec/release-records/0.4.0/migration.json")["releaseClaims"]
    for entry in entries:
        name, bound = entry["language"], entry["boundSpecVersion"]
        if entry["status"] == "released" and bound is None:
            errors.append(f"{name}: current release has no contract binding")
        if entry["status"] == "planned" and (bound is not None or entry["tag"] != "none"):
            errors.append(f"{name}: planned entry must not imply a released binding")
    for entry in core:
        name, tag, bound = entry["language"], entry["tag"], entry["boundSpecVersion"]
        if any(entry[key] != bound for key in ("sourceSpecVersion", "metadataSpecVersion")):
            errors.append(f"{name}: source/metadata contract differs from release binding {bound}")
        if name in EXTRA_DECLARATIONS and source_version(root, EXTRA_DECLARATIONS[name]) != bound:
            errors.append(f"{name}: conformance runner declaration differs from release binding")
        runner = runners.get((name, tag), {})
        if runner.get("boundSpecVersion") != bound:
            errors.append(f"{name}: current runner binding differs")
        if claims.get(name, {}).get("releaseTag") != tag:
            errors.append(f"{name}: current release claim tag differs")
        parity = f"spec/parity/{tag.split('/')[0]}.md"
        if name not in {"Go", "Python", "TypeScript", "Java"}:
            text = _text(root, parity)
            if re.findall(r"^- SPEC_VERSION: (\S+)$", text, re.M) != [bound]:
                errors.append(f"{parity}: parity contract differs from current release")
            status = runner.get("sourceTagStatus")
            if status == "pushed-source-tag":
                if re.search(r"staged source(?: tag)?\s+`" + re.escape(tag) + r"`|tag not created|planned source tag", text, re.I):
                    errors.append(f"{parity}: stale unpushed current source tag")
            elif status == "planned-source-tag-not-created":
                if re.search(r"pushed source(?: tag)?\s+`?" + re.escape(tag) + r"|source tag (?:is )?pushed", text, re.I):
                    errors.append(f"{parity}: stale pushed current source tag")
            expected_source = metadata[ALIASES.get(name, name)]["source_version"].removeprefix("v")
            for bullet in re.findall(r"^- Source version: ([^\s(]+)", text, re.M):
                if bullet.removeprefix("v") != expected_source:
                    errors.append(f"{parity}: source version bullet {bullet!r} != {expected_source!r}")
    if set(SOURCE_DECLARATIONS) != {e["language"] for e in core}:
        errors.append("source declaration inventory does not match released Core entries")
    active_core = [e for e in core if e["boundSpecVersion"] == active]
    public = {key: sum(c["publicReleaseClaims"][key] is True for c in claims.values())
              for key in ("governance", "portable-configuration", "governed-delegation")}
    labels = {
        "": ("Released Core Framework Implementations", "Released Bridge/Sample snapshots",
             "Planned entries without release bindings", "Governance public release claims",
             "Configuration/MCP public release claims", "Governed delegation public release claims"),
        "zh-CN/": ("已发布 Core 框架实现", "已发布 Bridge/Sample 快照", "无发布绑定的 planned 条目",
                   "治理公开 release claim", "配置/MCP 公开 release claim", "受治理委派公开 release claim"),
    }
    expected = ((active, len(active_core)), (active, len(other)), ("none", len(planned)),
                (active, public["governance"]), (active, public["portable-configuration"]),
                (active, public["governed-delegation"]))
    root_summary = f"All {len(active_core)} released Core Framework Implementations are bound to `{active}`"
    if root_summary not in " ".join(_text(root, "ROADMAP.md").split()):
        errors.append("ROADMAP.md: current Core binding summary differs from inventory")
    for prefix in ("", "zh-CN/"):
        page = f"docs/{prefix}project/status/contract-status.md"
        rows = _rows(_text(root, page))
        for label, (version, count) in zip(labels[prefix], expected):
            wanted = [label, "none" if version == "none" else f"`{version}`", str(count)]
            if rows.count(wanted) != 1:
                errors.append(f"{page}: stale binding coverage row for {label}")
        roadmap = f"docs/{prefix}project/planning/roadmap.md"
        registry = f"docs/{prefix}languages/registry-status.md"
        sentence = (f"全部 {len(active_core)} 个已发布 Core 框架实现均绑定 `{active}`" if prefix
                    else f"All {len(active_core)} released Core Framework Implementations are bound to `{active}`")
        for path in (roadmap, registry):
            if sentence not in " ".join(_text(root, path).split()):
                errors.append(f"{path}: current Core binding summary differs from inventory")
        staged_core = any(
            e["boundSpecVersion"] == active
            and runners.get((e["language"], e["tag"]), {}).get("sourceTagStatus") != "pushed-source-tag"
            for e in core
        )
        registry_note = _text(root, f"docs/{prefix}languages/registry-status.md")
        if staged_core and (
                ("are staged in source metadata and not created" not in registry_note
                 if not prefix else "尚未创建" not in registry_note)):
            errors.append(f"docs/{prefix}languages/registry-status.md: missing staged source tag note")
        for relative in STATUS_PAGES:
            text = _text(root, f"docs/{prefix}{relative}")
            if staged_core:
                continue
            for phrase in ("staged source tags are not created", "暂存源码标签尚未创建", "暂存源码标签未创建"):
                if phrase in text:
                    errors.append(f"docs/{prefix}{relative}: stale unpushed-tag statement")
        baseline = f"docs/{prefix}project/evaluation/maintenance-baseline.md"
        marker = (f"当前清单共 {data['bindingPairCount']} 个" if prefix
                  else f"current inventory contains {data['bindingPairCount']}")
        if marker not in " ".join(_text(root, baseline).split()):
            errors.append(f"{baseline}: binding pair count differs")
        reference = f"docs/{prefix}reference/contract-0-4.md"
        reference_rows = _rows(_text(root, reference))
        for entry in core:
            meta = metadata[ALIASES.get(entry["language"], entry["language"])]
            row = [entry["language"], f"`{meta['source_version']}`", f"`{entry['tag']}`",
                   f"`{entry['boundSpecVersion']}`"]
            if reference_rows.count(row) != 1:
                errors.append(f"{reference}: stale source binding row for {entry['language']}")
        support = f"docs/{prefix}languages/support.md"
        support_rows = _rows(_text(root, support))
        for row in support_rows:
            if len(row) != 4:
                continue
            tag = row[1].strip("`")
            if "/v" not in tag:
                continue
            name = {"OCaml": "OCaml / Caml", "Delphi / Free Pascal": "Delphi"}.get(row[0], row[0])
            current = next((e for e in core if e["language"] == name), None)
            if current and tag != current["tag"]:
                errors.append(f"{support}: {name} source tag differs from current release")
    readme = _text(root, "language/python/README.md")
    python = next(e for e in core if e["language"] == "Python")
    if f"current source uses `{python['boundSpecVersion']}` vectors" not in readme:
        errors.append("language/python/README.md: stale current vector contract")
    for prefix in ("", "zh-CN/"):
        evidence = _text(root, f"docs/{prefix}project/evaluation/verification-evidence.md")
        version = metadata["Haskell"]["published_version"]
        if f"https://hackage.haskell.org/package/praxo-core-{version}" not in evidence:
            errors.append(f"docs/{prefix}project/evaluation/verification-evidence.md: stale Hackage link")
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Check current binding/status consistency without runtime or network claims")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    try:
        errors = validate()
        if errors:
            for error in errors:
                print(error)
            return 1
        print(json.dumps(inventory(), indent=2) if args.json else "current release bindings and bilingual status summaries agree")
        return 0
    except (ValueError, KeyError, OSError) as error:
        print(error)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
