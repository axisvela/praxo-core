from __future__ import annotations

import posixpath
import re
from pathlib import Path

from scripts.discovery.jvm_install import (
    sample_host_gradle as jvm_sample_host_gradle,
    sample_host_lines as jvm_sample_host_lines,
)
from scripts.discovery.mirror_readme import (
    DEFAULT_SPEC_VERSION,
    ORGANIZATION,
    REPO_PREFIX,
    _catalog_entries,
    _catalog_section,
    _cell,
    _community,
    _example_description,
    _feature_bullets,
    _first_code_block,
    _intro,
    _read,
    _rewrite_links,
    _section,
)

LINK = re.compile(r"(\]\(<?)([^\s)>]+)(>?[^)]*\))")
HOST_EXAMPLE_DIRS = ("representative-chain", "advanced-delegation")


def _matrix_row(root: Path, display: str) -> list[str]:
    path = root / "spec/languages.md"
    section = path.read_text(encoding="utf-8").split("## Matrix\n", 1)[1].split(
        "\n## CI Coverage", 1
    )[0]
    for line in section.splitlines():
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if len(cells) == 6 and cells[0] == display:
            return cells
    raise ValueError(f"missing matrix row for {display}")


def _source_version(tag: str, notes: str) -> str:
    match = re.search(r"sample source version `([^`]+)`", notes)
    if match is not None:
        return match.group(1)
    match = re.search(r"/v([0-9][^`\s]*)$", tag)
    if match is not None:
        return match.group(1)
    raise ValueError(f"sample tag has no version: {tag}")


def sample_mirror_entry(
    root: Path, key: str, config: dict, manifest: dict
) -> dict:
    item = config["sample_mirrors"][key]
    display = item["name"]
    host_key = item["host_key"]
    host_name = item["host_name"]
    row = _matrix_row(root, display)
    tier, tag, notes = row[1], row[3].strip("`"), row[5]
    host_meta = manifest.get(host_name)
    if not isinstance(host_meta, dict):
        host_meta = next(
            (
                value
                for value in manifest.values()
                if isinstance(value, dict) and value.get("dir") == f"language/{host_key}"
            ),
            None,
        )
    if not isinstance(host_meta, dict):
        raise ValueError(f"missing host metadata for {key}: {host_name}")
    host = {
        "key": host_key,
        "name": host_name,
        "repository": host_meta["discovery"]["repository"],
        "repository_url": f"https://github.com/{host_meta['discovery']['repository']}",
        "docs": host_meta["docs"],
        "package": host_meta["package"],
        "install": host_meta["install"],
        "url": host_meta.get("url", ""),
        "tag": host_meta.get("tag", ""),
        "source_version": host_meta.get("source_version", ""),
        "published_version": host_meta.get("published_version", ""),
        "release_jar_version": host_meta.get("release_jar_version", ""),
    }
    spec_version = _read(root / "spec/SPEC_VERSION").strip() or DEFAULT_SPEC_VERSION
    return {
        "key": key,
        "name": display,
        "dir": item.get("dir", f"language/{key}"),
        "package": f"no separate package (sample over {host['package']})",
        "published_version": "",
        "source_version": _source_version(tag, notes),
        "registry": f"No separate package (uses {host['name']} Core)",
        "url": "",
        "install": host["install"],
        "source_install": f"Use the {host['name']} Core from {host['repository']}",
        "tag": tag,
        "tier": tier,
        "status": f"sample-only source snapshot; no separate package; uses {host['name']} Core",
        "docs": item.get(
            "docs",
            f"https://axisvela.github.io/praxo-core/languages/{key}/",
        ),
        "source_dirs": [item.get("dir", f"language/{key}")],
        "source_files": [],
        "readme_source": f"{item.get('dir', f'language/{key}')}/README.md",
        "examples_dirs": None,
        "highlights": None,
        "intro": None,
        "mirror_kind": "sample",
        "host": host,
        "spec_version": spec_version,
    }


def _sample_link_rows(root: Path, entry: dict) -> list[tuple[str, str, str]]:
    directory = root / entry["dir"] / "examples"
    if not directory.is_dir():
        return []
    rows: list[tuple[str, str, str]] = []
    readme = directory / "README.md"
    if readme.is_file():
        rows.append((
            "examples guide",
            f"{entry['dir']}/examples/README.md",
            _example_description(directory, root),
        ))
    for path in sorted(directory.iterdir(), key=lambda item: item.name.lower()):
        if not path.is_dir() or not (path / "README.md").is_file():
            continue
        rows.append((
            path.name,
            f"{entry['dir']}/examples/{path.name}",
            _example_description(path, root),
        ))
    for path in sorted(directory.iterdir(), key=lambda item: item.name.lower()):
        if path.is_file() and path.name.startswith("sample."):
            rows.append((
                path.name,
                f"{entry['dir']}/examples/{path.name}",
                "Runnable governed allow/deny sample source.",
            ))
    return rows


def _host_links(root: Path, host: dict) -> list[str]:
    lines = []
    base = f"{host['repository_url']}/tree/main/language/{host['key']}/examples"
    labels = {
        "representative-chain": "representative chain",
        "advanced-delegation": "advanced delegation",
    }
    for name in HOST_EXAMPLE_DIRS:
        if (root / "language" / host["key"] / "examples" / name).is_dir():
            lines.append(f"- [{host['name']} {labels[name]}]({base}/{name})")
    return lines


def sample_mirror_readme(entry: dict, root: Path) -> str:
    key = entry["key"]
    host = entry["host"]
    readme_source = entry["readme_source"]
    source_readme = _read(root / readme_source)
    positioning, bullets = _intro(source_readme)
    bullets = _feature_bullets(bullets)
    if not positioning:
        positioning = (
            f"Sample tutorials, examples, and reference applications for {entry['name']} "
            f"over the {host['name']} Core."
        )
    positioning = _rewrite_links(positioning, readme_source)
    if "praxocore" not in positioning.lower():
        positioning = (
            "PRAXO-CORE (also written praxocore) is an embeddable, MIT-licensed "
            "agent framework. " + positioning
        )
    bullets = [_rewrite_links(bullet, readme_source) for bullet in bullets]
    if not bullets:
        bullets = [f"- Sample-only usage over the [{host['name']} Core]({host['repository_url']}); no separate package."]
    if not any(host["repository_url"] in bullet for bullet in bullets):
        bullets.append(
            f"- Host Core: [{host['name']} Framework Implementation]({host['repository_url']}) "
            f"([`{host['package']}`]({host['url']}))."
            if host.get("url")
            else f"- Host Core: [{host['name']} Framework Implementation]({host['repository_url']}) (`{host['package']}`)."
        )
    lines = [
        f"# PRAXO-CORE for {entry['name']}",
        "",
        positioning,
        "",
        "## At a glance",
        "",
        "| Field | Value |",
        "| --- | --- |",
        f"| Type | {entry['tier']} (sample only; no independent Core) |",
        f"| Host Framework Implementation | [{host['name']} Core]({host['repository_url']}) |",
        f"| Host package | `{host['package']}` |",
        f"| Host install/use | `{host['install']}` |",
        *(
            [f"| Host Gradle | `{jvm_sample_host_gradle(host)}` |"]
            if jvm_sample_host_gradle(host) else []
        ),
        f"| Host documentation | {host['docs']} |",
        f"| Sample source tag | [`{entry['tag']}`](https://github.com/{ORGANIZATION}/praxo-core/tree/{entry['tag']}) |",
        f"| Current sample version | `{entry['source_version']}` |",
        f"| Contract | `SPEC_VERSION` `{_spec_version(entry, root)}` |",
        "| Registry publication | not published (sample only) |",
        f"| Documentation | {entry['docs']} |",
        "| License | MIT |",
        "",
        "## Highlights",
        "",
        *bullets,
        "",
        "## Quick start",
        "",
        f"This repository contains sample tutorials, examples, and reference applications for "
        f"**{entry['name']}** over the [{host['name']} Core]({host['repository_url']}). "
        f"The host Core is not vendored here; install or check out the host package/repository first:",
        "",
        f"- Host package: `{host['package']}`",
        f"- Host install/use: `{host['install']}`",
        f"- Host repository: {host['repository_url']}",
        f"- Host documentation: {host['docs']}",
        *jvm_sample_host_lines(host),
        "",
        f"Sample instructions live in [`{entry['dir']}/README.md`]({entry['dir']}/README.md) "
        f"and [`{entry['dir']}/examples/README.md`]({entry['dir']}/examples/README.md). "
        "Those commands use canonical monorepo paths; in this standalone sample mirror, use the "
        "host Core checkout or package and adapt the import/classpath as documented by the host Core.",
    ]
    examples_readme = _read(root / entry["dir"] / "examples" / "README.md")
    quick_start = _first_code_block(
        _section(examples_readme, {"build and run"})
    )
    if quick_start:
        lines.extend(["", "Canonical sample command (from a monorepo checkout):", "", quick_start])
    rows = _sample_link_rows(root, entry)
    lines.extend([
        "",
        "## Examples",
        "",
        f"Examples live under [`{entry['dir']}/examples`]({entry['dir']}/examples).",
        "",
        "| Entry | What it shows |",
        "| --- | --- |",
    ])
    for name, relative, description in rows:
        lines.append(f"| [{_cell(name)}]({relative}) | {_cell(description)} |")
    lines.extend([
        "",
        "## Scenario Tutorials",
        "",
        f"No language-specific `Tutorial/` slices are recorded for {entry['name']} yet. "
        "Use the host Core examples and the shared tutorial catalog:",
        "",
        *_host_links(root, host),
        "- [Host Core examples](https://github.com/"
        f"{host['repository']}/tree/main/language/{host['key']}/examples)",
        "- [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/)",
        "- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/)",
        "- [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/)",
    ])
    applications = _catalog_entries(root, entry, "application")
    if applications:
        lines.extend(_catalog_section(
            "Reference Applications",
            f"Reference application sources live under `{entry['dir']}/application`. "
            "See each README for implementation scope and validation status.",
            applications,
        ))
    else:
        lines.extend([
            "",
            "## Reference Applications",
            "",
            f"No language-specific reference application is recorded for {entry['name']} yet. "
            f"See the [{host['name']} Core repository]({host['repository_url']}) and the "
            "[Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).",
        ])
    lines.extend([
        "",
        "## Boundaries",
        "",
        "Reference application source is not end-to-end portfolio acceptance; follow each README's scope and evidence.",
        f"{entry['name']} is a sample-only usage of the {host['name']} Core, not an independent Core "
        "implementation or separate package. Policy, tool-scope, approval, and execution controls "
        "are inherited from the host Core.",
        "PRAXO-CORE is not a hosted model, workflow engine, identity provider, or safety controller. "
        "Do not infer exactly-once execution, complete sandbox isolation, production security "
        "certification, live-provider behavior, or physical safety from this sample.",
        "",
        _community(),
        "",
        "## Repository layout",
        "",
        f"- `{entry['dir']}/README.md` - sample overview and host boundary",
        f"- `{entry['dir']}/examples/` - runnable sample sources and examples README",
        f"- `{entry['dir']}/application/` - reference application sources when recorded",
        "- `LICENSE` - MIT license",
        "- Host Core source is linked, not vendored here",
        "",
        "## Canonical source",
        "",
        f"- Canonical source: https://github.com/{ORGANIZATION}/praxo-core/tree/main/{entry['dir']}",
        f"- Host Framework Implementation: {host['repository_url']}",
        f"- Host documentation: {host['docs']}",
        f"- Mirror repository: https://github.com/{ORGANIZATION}/{REPO_PREFIX}{key}",
        "- Release index: https://axisvela.github.io/praxo-core/languages/registry-status/",
        "",
        f"This repository is a sample-only discovery mirror of the canonical {entry['name']} "
        "tutorials, examples, and reference applications. The monorepo remains the canonical source "
        "of truth; the host Core source remains in its dedicated repository. The mirror's `main` "
        "branch tracks current source, not a release snapshot. Source tags refer to the canonical "
        "monorepo and are not necessarily present in this mirror; syncing the branch does not "
        "publish mirror tags or registry packages.",
        "",
        "MIT licensed.",
        "",
    ])
    return "\n".join(lines)


def _spec_version(entry: dict, root: Path) -> str:
    return (
        entry.get("spec_version")
        or _read(root / "spec/SPEC_VERSION").strip()
        or DEFAULT_SPEC_VERSION
    )


def _rewrite_link(
    target: str, source_relative: str, entry: dict, root: Path
) -> str:
    if target.startswith(("http://", "https://", "mailto:", "#", "/")):
        return target
    path_part, separator, fragment = target.partition("#")
    if not path_part:
        return target
    resolved = posixpath.normpath(
        posixpath.join(posixpath.dirname(source_relative), path_part)
    )
    sample_prefix = entry["dir"].rstrip("/") + "/"
    if resolved == entry["dir"] or resolved.startswith(sample_prefix):
        return target
    host = entry["host"]
    if resolved.startswith(f"language/{host['key']}/"):
        repository = host["repository"]
    else:
        repository = f"{ORGANIZATION}/praxo-core"
    is_dir = path_part.endswith("/") or (root / resolved).is_dir()
    action = "tree" if is_dir else "blob"
    rewritten = f"https://github.com/{repository}/{action}/main/{resolved}"
    if separator:
        rewritten += separator + fragment
    return rewritten


def rewrite_sample_links(
    destination: Path, entry: dict, root: Path
) -> None:
    base = destination / entry["dir"]
    if not base.is_dir():
        return
    for path in sorted(base.rglob("*.md")):
        if not path.is_file():
            continue
        relative = path.relative_to(destination).as_posix()
        lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
        output: list[str] = []
        fenced = False
        for line in lines:
            if line.lstrip().startswith("```"):
                fenced = not fenced
                output.append(line)
                continue
            if fenced:
                output.append(line)
                continue
            output.append(
                LINK.sub(
                    lambda match: (
                        match[1]
                        + _rewrite_link(match[2], relative, entry, root)
                        + match[3]
                    ),
                    line,
                )
            )
        updated = "".join(output)
        if updated != path.read_text(encoding="utf-8"):
            path.write_text(updated, encoding="utf-8", newline="\n")
