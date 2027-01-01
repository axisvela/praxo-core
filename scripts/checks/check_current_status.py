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
    "V": ("language/v/praxo/contract04_meta.v", "spec_version"),
    "D": ("language/d/source/contract.d", "praxoSpecVersion"),
    "Zig": ("language/zig/src/contract04/spec.zig", "SPEC_VERSION"),
    "COBOL": ("language/cobol/SPEC_VERSION", None),
}
EXTRA_DECLARATIONS = {
    "C++": ("language/cpp/conformance/contract.hpp", "kSpecVersion"),
    "Swift": ("language/swift/Sources/PraxoConformance/main.swift", "praxoSpecVersion"),
    "Zig": ("language/zig/src/conformance.zig", "praxo_spec_version"),
}
PUBLISHED_PIN_PATTERNS = {
    "Go": r"Go module proxy publishes `(v\d+\.\d+\.\d+)`",
    "Python": r"PyPI publishes `praxo-core==(\d+\.\d+\.\d+)`",
    "TypeScript": r"npm publishes `@axisvela/praxo-core@(\d+\.\d+\.\d+)`",
    "Java": r"Maven Central publishes `com\.axisvela:praxo-core:(\d+\.\d+\.\d+)`",
    "Rust": r"crates\.io `praxo-core==(\d+\.\d+\.\d+)`",
    "C": r"xmake package praxo-core (\d+\.\d+\.\d+)",
    "C#": r"NuGet `Praxo\.Core==(\d+\.\d+\.\d+)`",
    "PowerShell": r"PowerShell Gallery publishes `praxo-core-ps==(\d+\.\d+\.\d+)`",
    "PHP": r"Packagist `axisvela/praxo-core==(\d+\.\d+\.\d+)`",
    "Ruby": r"RubyGems `praxo-core==(\d+\.\d+\.\d+)`",
    "Lua": r"LuaRocks `praxo-core==(\d+\.\d+\.\d+-\d+)`",
    "Dart": r"pub\.dev `praxo_core==(\d+\.\d+\.\d+)`",
    "Swift": r"Swift Package Index publishes `(\d+\.\d+\.\d+)`",
    "R": r"r-universe `praxocore==(\d+\.\d+\.\d+)`",
    "Haskell": r"Hackage publishes `praxo-core==(\d+\.\d+\.\d+)`",
    "C++": r"xmake package praxo-core-cpp (\d+\.\d+\.\d+)",
    "MATLAB": r"MATLAB File Exchange publishes `(\d+\.\d+\.\d+)`",
    "Octave": r"Octave Packages publishes `(\d+\.\d+\.\d+)`",
    "Perl": r"CPAN publishes `Praxo-Core==(\d+\.\d+\.\d+)`",
    "Delphi": r"OPM publishes `(\d+\.\d+\.\d+)`",
    "Elixir": r"Hex `praxo_core==(\d+\.\d+\.\d+)`",
    "V": r"VPM (\d+\.\d+\.\d+) published",
    "D": r"DUB `praxo-core==(\d+\.\d+\.\d+)`",
    "Erlang": r"Hex `praxo_core_erlang==(\d+\.\d+\.\d+)`",
}
BASE_CLAIM_KEYS = ("governance", "portable-configuration", "governed-delegation")
EXTRA_CLAIM_LABELS = {
    "execution-correlation": ("Execution correlation public release claims", "执行关联公开 release claim"),
}
LABELS = {
    "": {
        "core": "Released Core Framework Implementations",
        "other": "Released Bridge/Sample snapshots",
        "planned": "Planned entries without release bindings",
        "governance": "Governance public release claims",
        "portable-configuration": "Configuration/MCP public release claims",
        "governed-delegation": "Governed delegation public release claims",
    },
    "zh-CN/": {
        "core": "已发布 Core 框架实现",
        "other": "已发布 Bridge/Sample 快照",
        "planned": "无发布绑定的 planned 条目",
        "governance": "治理公开 release claim",
        "portable-configuration": "配置/MCP 公开 release claim",
        "governed-delegation": "受治理委派公开 release claim",
    },
}
STATUS_ROOT_PAGES = (
    "project/planning/roadmap.md", "project/status/contract-status.md",
    "languages/registry-status.md", "project/evaluation/maintenance-baseline.md",
)
STATUS_PAGES = (*STATUS_ROOT_PAGES, "reference/contract-0-4.md")
GLOBAL_STALE_PHRASES = (
    "staged source tags are not created", "staged source tag is not created",
    "are staged in source metadata and not created", "暂存源码标签尚未创建", "暂存源码标签未创建",
    "暂存源码说明", "暂存源码版本",
)
NEGATIVE_TAG_PHRASES = (
    "not created", "has not been created", "not been created", "not yet created",
    "not yet pushed", "尚未创建", "未创建", "未推送",
)


def status_pages(active: str) -> tuple[str, ...]:
    return (*STATUS_ROOT_PAGES, contract_reference(active))


def record_dir(active: str) -> str:
    return f"spec/release-records/{active}"


def contract_reference(active: str) -> str:
    stem = active.rsplit(".", 1)[0].replace(".", "-")
    return f"reference/contract-{stem}.md"


def _text(root: Path, relative: str) -> str:
    return (root / relative).read_text(encoding="utf-8")


def _json(root: Path, relative: str):
    return json.loads(_text(root, relative))


def _rows(text: str) -> list[list[str]]:
    return [
        [cell.strip() for cell in line.strip("|").split("|")]
        for line in text.splitlines() if line.startswith("| ")
    ]


def _matrix_entries(root: Path) -> list[list[str]]:
    matrix = _text(root, "spec/languages.md").split("## Matrix\n", 1)[1].split("\n## CI Coverage", 1)[0]
    return [cells for cells in _rows(matrix) if len(cells) == 6 and cells[0] not in {"Language", "---"}]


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
    entries = []
    for cells in _matrix_entries(root):
        name, tier, status, tag, _, _ = cells
        tag = tag.strip("`")
        entry = {"language": name, "tier": tier, "status": status, "tag": tag,
                 "boundSpecVersion": bindings.get((name, tag))}
        if status == "released" and tier.startswith("Core"):
            entry["sourceSpecVersion"] = source_version(root, SOURCE_DECLARATIONS[name])
            entry["metadataSpecVersion"] = metadata[ALIASES.get(name, name)]["spec_version"]
        entries.append(entry)
    return {"activeSpecVersion": active, "bindingPairCount": len(bindings), "entries": entries}


def _claims_missing_tag(text: str, tag: str) -> bool:
    for match in re.finditer(re.escape(tag), text):
        window = text[max(0, match.start() - 30):match.end() + 60]
        if any(phrase in window for phrase in NEGATIVE_TAG_PHRASES):
            return True
        if re.search(r"\bstaged\b|暂存", text[max(0, match.start() - 25):match.end() + 15], re.I):
            return True
    return False


def _check_version_headers(root: Path, errors: list[str]) -> None:
    root_version = _text(root, "VERSION").strip()
    go_version = _text(root, "language/go/VERSION").strip()
    major_minor = ".".join(go_version.split(".")[:2]) + ".x"
    for prefix in ("", "zh-CN/"):
        for page in ("project/status/contract-status.md", "project/evaluation/verification-evidence.md"):
            rel = f"docs/{prefix}{page}"
            header = _text(root, rel).split("\n## ", 1)[0]
            if prefix:
                wanted = (f'根公共部分发布：`{root_version}`', f'Go 参考源码/模块发布：`{go_version}`')
                legacy = "当前核心版本"
            else:
                wanted = (f'Root common part release: `{root_version}`', f'Go reference source/module release: `{go_version}`')
                legacy = "Current core release:"
            if any(item not in header for item in wanted) or legacy in header:
                errors.append(f"{rel}: ambiguous or stale version stream header")
        rel = f"docs/{prefix}security/index.md"
        header = _text(root, rel).split("\n## ", 1)[0]
        label = "Go 参考源码/模块发布" if prefix else "Go reference source/module release"
        if label not in header or any(v not in header for v in (go_version, major_minor, root_version)):
            errors.append(f"{rel}: security version streams are not explicitly labeled")


def _check_stale_prose(root: Path, active: str, core: list[dict], runners: dict, staged_core: bool, errors: list[str]) -> None:
    pushed_tags = [
        entry["tag"] for entry in core
        if runners.get((entry["language"], entry["tag"]), {}).get("sourceTagStatus") == "pushed-source-tag"
    ]
    shared_surfaces = ["ROADMAP.md", "README.md", "README.zh-CN.md", "SECURITY.md", "mkdocs.yml"]
    for prefix in ("", "zh-CN/"):
        shared_surfaces.extend([
            f"docs/{prefix}index.md",
            f"docs/{prefix}project/planning/roadmap.md",
            f"docs/{prefix}languages/registry-status.md",
            f"docs/{prefix}{contract_reference(active)}",
        ])
    texts: dict[str, str] = {}
    for rel in shared_surfaces:
        text = _text(root, rel)
        texts[rel] = text
        for tag in pushed_tags:
            if tag in text and _claims_missing_tag(text, tag):
                errors.append(f"{rel}: stale unpushed-tag statement for pushed tag {tag}")
        if not staged_core:
            lowered = text.lower()
            for phrase in GLOBAL_STALE_PHRASES:
                if phrase.lower() in lowered:
                    errors.append(f"{rel}: stale unpushed-tag statement")
            if rel in {"ROADMAP.md", "README.md", "README.zh-CN.md", "mkdocs.yml", "SECURITY.md"} and "staged source" in lowered:
                errors.append(f"{rel}: stale staged-source phrase")
    changelog = _text(root, "CHANGELOG.md")
    top_section = "## [" + changelog.split("\n## [", 2)[1] if "\n## [" in changelog else changelog
    for tag in pushed_tags:
        if tag in top_section and _claims_missing_tag(top_section, tag):
            errors.append(f"CHANGELOG.md: stale unpushed-tag statement for pushed tag {tag}")


def _check_baseline(root: Path, count: int, errors: list[str]) -> None:
    for prefix in ("", "zh-CN/"):
        rel = f"docs/{prefix}project/evaluation/maintenance-baseline.md"
        text = _text(root, rel)
        normalized = " ".join(text.split())
        marker = f"当前清单共 {count} 个" if prefix else f"current inventory contains {count}"
        pair_mismatch = (
            any(int(n) != count for n in re.findall(r"(\d+)-pair", text)) or
            any(int(n) != count for n in re.findall(r"当前\s*(\d+)\s*对", text)) or
            marker not in normalized
        )
        if pair_mismatch:
            errors.append(f"{rel}: binding pair count differs")
        stale_phrases = (
            ("的判定仍为 `pending`", "后者保持 `pending`，不因契约激活而提升")
            if prefix else
            ("decisions remain `pending`", "maintenance gates below, which remain `pending`")
        )
        if any(phrase in text for phrase in stale_phrases):
            errors.append(f"{rel}: stale blanket pending STAB statement")


def validate(root: Path = ROOT) -> list[str]:
    data = inventory(root)
    metadata = _json(root, "language/registry-metadata.json")
    errors = []
    active = data["activeSpecVersion"]
    entries = data["entries"]
    core = [e for e in entries if e["status"] == "released" and e["tier"].startswith("Core")]
    other = [e for e in entries if e["status"] == "released" and not e["tier"].startswith("Core")]
    planned = [e for e in entries if e["status"] == "planned"]
    records = record_dir(active)
    runners = {(r["language"], r["releaseTag"]): r for r in _json(root, f"{records}/runners.json")["runners"]}
    claims_by_version = {}
    for record_path in sorted((root / "spec" / "release-records").glob("*/migration.json")):
        claims_by_version[record_path.parent.name] = json.loads(
            record_path.read_text(encoding="utf-8")
        ).get("releaseClaims", {})
    claims = claims_by_version.get(active, {})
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
        bound_claims = claims_by_version.get(bound, {})
        if bound_claims.get(name, {}).get("releaseTag") != tag:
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
    notes_by_name = {cells[0]: cells[5] for cells in _matrix_entries(root)}
    for entry in core:
        name = entry["language"]
        pv = metadata[ALIASES.get(name, name)].get("published_version", "")
        if not pv:
            continue
        pattern = PUBLISHED_PIN_PATTERNS.get(name)
        notes = notes_by_name.get(name, "")
        matches = re.findall(pattern, notes) if pattern else []
        if pattern is None or len(matches) != 1:
            errors.append(f"spec/languages.md: {name} Notes canonical published pin count {len(matches)} != 1")
        elif matches[0].lstrip("v") != pv.lstrip("v"):
            errors.append(f"spec/languages.md: {name} Notes published version {matches[0]} != {pv}")
    active_core = [e for e in core if e["boundSpecVersion"] == active]
    claim_keys = list(BASE_CLAIM_KEYS) + sorted(
        key for row in claims.values() for key in row.get("publicReleaseClaims", {})
        if key not in BASE_CLAIM_KEYS
    )
    public = {key: sum(c.get("publicReleaseClaims", {}).get(key) is True for c in claims.values())
              for key in dict.fromkeys(claim_keys)}
    staged_core = any(
        e["boundSpecVersion"] == active
        and runners.get((e["language"], e["tag"]), {}).get("sourceTagStatus") != "pushed-source-tag"
        for e in core
    )
    for prefix in ("", "zh-CN/"):
        page = f"docs/{prefix}project/status/contract-status.md"
        rows = _rows(_text(root, page))
        other_versions = sorted({e["boundSpecVersion"] for e in other})
        other_version = other_versions[0] if len(other_versions) == 1 else active
        wanted_rows = [
            (LABELS[prefix]["core"], active, len(active_core)),
            (LABELS[prefix]["other"], other_version, len(other)),
            (LABELS[prefix]["planned"], "none", len(planned)),
        ]
        for key in dict.fromkeys(claim_keys):
            if key in EXTRA_CLAIM_LABELS:
                label = EXTRA_CLAIM_LABELS[key][1 if prefix else 0]
            elif key in LABELS[prefix]:
                label = LABELS[prefix][key]
            else:
                label = f"{key} public release claims"
            wanted_rows.append((label, active, public[key]))
        for label, version, count in wanted_rows:
            wanted = [label, "none" if version == "none" else f"`{version}`", str(count)]
            if rows.count(wanted) != 1:
                errors.append(f"{page}: stale binding coverage row for {label}")
        roadmap = f"docs/{prefix}project/planning/roadmap.md"
        registry = f"docs/{prefix}languages/registry-status.md"
        sentence = (f"全部 {len(active_core)} 个已发布 Core 框架实现均绑定 `{active}`" if prefix
                    else f"All {len(active_core)} released Core Framework Implementations are bound to `{active}`")
        if sentence not in " ".join(_text(root, roadmap).split()):
            errors.append(f"{roadmap}: current Core binding summary differs from inventory")
        registry_summary = (
            f"{len(core)} 个已发布 Core 框架实现中，{len(active_core)} 个当前源码版本绑定 `{active}`"
            if prefix else
            f"Of {len(core)} released Core Framework Implementations, {len(active_core)} current source versions bind `{active}`"
        )
        if registry_summary not in " ".join(_text(root, registry).split()):
            errors.append(f"{registry}: current Core binding summary differs from inventory")
        registry_note = _text(root, registry)
        if staged_core and (
                ("are staged in source metadata and not created" not in registry_note
                 if not prefix else "尚未创建" not in registry_note)):
            errors.append(f"{registry}: missing staged source tag note")
        if not staged_core:
            for relative in status_pages(active):
                text = _text(root, f"docs/{prefix}{relative}")
                for phrase in ("staged source tags are not created", "暂存源码标签尚未创建", "暂存源码标签未创建"):
                    if phrase in text:
                        errors.append(f"docs/{prefix}{relative}: stale unpushed-tag statement")
    _check_version_headers(root, errors)
    _check_stale_prose(root, active, core, runners, staged_core, errors)
    _check_baseline(root, data["bindingPairCount"], errors)
    reference_rel = contract_reference(active)
    for prefix in ("", "zh-CN/"):
        reference = f"docs/{prefix}{reference_rel}"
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
    return sorted(set(errors))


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
