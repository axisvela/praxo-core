"""Deterministic static X1 risk-class audit probe for Core Framework Implementations."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

try:
    from .x1_risk_support import *
except ImportError:
    from x1_risk_support import *

def _decision_strict(ctx):
    risk = _findings(RISK_POLICY_TRUTHY, ctx.impl, "policy_hitl", ctx.lang, "policy decision accepted via truthiness coercion")
    if risk: return RuleResult("FAIL", [f"{f['path']}:{f['line']}" for f in risk], risk)
    return _simple(ctx, "strict_decision", ("impl",), "no strict policy decision marker in impl")
def _fail_closed(ctx):
    risk = _findings(RISK_POLICY_SWALLOW, ctx.impl, "policy_hitl", ctx.lang, "policy error swallowed in empty catch/except")
    if risk: return RuleResult("FAIL", [f"{f['path']}:{f['line']}" for f in risk], risk)
    return _simple(ctx, "fail_closed", ("impl",), "no fail-closed policy error marker in impl")
def _state_isolation(ctx):
    ids = _first(PATTERNS["run_id"], ctx.impl)
    iso = _first(PATTERNS["isolation"], ctx.tests) or _first(PATTERNS["isolation"], ctx.impl)
    if ids and iso: return RuleResult("PASS", [_ev(ids), _ev(iso)])
    return RuleResult("UNVERIFIED", [f"run_id={'yes' if ids else 'no'}, isolation={'yes' if iso else 'no'}"])
def _checkpoint(ctx):
    cp = _first(PATTERNS["checkpoint"], ctx.impl)
    test = _first(PATTERNS["checkpoint"], ctx.tests) or _first(PATTERNS["resume"], ctx.tests)
    if cp and test: return RuleResult("PASS", [_ev(cp), _ev(test)])
    return RuleResult("UNVERIFIED", [f"checkpoint impl={'yes' if cp else 'no'}, test={'yes' if test else 'no'}"])
def _http_bound(ctx, cls):
    risk = _findings(RISK_UNBOUNDED_READ, ctx.impl, cls, ctx.lang, "unbounded HTTP response read site")
    if risk: return RuleResult("FAIL", [f"{f['path']}:{f['line']}" for f in risk], risk)
    hit = _first(PATTERNS["http_positive"], ctx.impl)
    if hit: return RuleResult("PASS", [_ev(hit)])
    client = _first(HTTP_CLIENT, ctx.impl)
    if not client: return RuleResult("PASS", [f"language/{ctx.lang}: no embedded HTTP client; transport seam"])
    return RuleResult("UNVERIFIED", [f"{_ev(client)}: HTTP client without bounded-read marker"])
def _queue_bounds(ctx):
    hit = _first(PATTERNS["queue_bound"], ctx.impl)
    if hit: return RuleResult("PASS", [_ev(hit)])
    surface = _first(PATTERNS["concurrency"], ctx.impl)
    if not surface: return RuleResult("PASS", [f"language/{ctx.lang}: no concurrent worker/queue surface detected"])
    return RuleResult("UNVERIFIED", [f"{_ev(surface)}: concurrency without bounded queue marker"])
def _redirect_policy(ctx):
    risk = _findings(RISK_REDIRECT, ctx.impl, "path_ssrf_leak", ctx.lang, "explicit redirect following/allow configuration")
    if risk: return RuleResult("FAIL", [f"{f['path']}:{f['line']}" for f in risk], risk)
    hit = _first(PATTERNS["redirect_policy"], ctx.impl)
    if hit: return RuleResult("PASS", [_ev(hit)])
    client = _first(HTTP_CLIENT, ctx.impl)
    if not client: return RuleResult("PASS", [f"language/{ctx.lang}: no embedded HTTP client; transport seam"])
    curl = _first(re.compile(r"\"curl\"|system2\(\"curl\"|io\.popen\(", re.I), ctx.impl)
    if curl and not RISK_REDIRECT.search(curl[0].text): return RuleResult("PASS", [f"{_ev(curl)}: curl invocation without -L/--location"])
    return RuleResult("UNVERIFIED", [f"{_ev(client)}: HTTP client without redirect-policy marker"])
def _tls_verification(ctx):
    risk = _findings(RISK_TLS_OFF, ctx.impl, "path_ssrf_leak", ctx.lang, "TLS certificate verification disabled")
    if risk: return RuleResult("FAIL", [f"{f['path']}:{f['line']}" for f in risk], risk)
    hit = _first(PATTERNS["tls_positive"], ctx.impl)
    if hit: return RuleResult("PASS", [_ev(hit)])
    if not _first(HTTP_CLIENT, ctx.impl): return RuleResult("PASS", [f"language/{ctx.lang}: no embedded HTTP client; transport seam"])
    return RuleResult("UNVERIFIED", ["HTTP client without TLS verification marker"])
def _secret_leak(ctx):
    risk = _findings(RISK_SECRET_LOG, ctx.impl, "path_ssrf_leak", ctx.lang, "potential token/secret logging site (manual review)", severity="review")
    hit = _first(PATTERNS["redaction"], ctx.impl) or _first(PATTERNS["redaction"], ctx.tests)
    if hit: return RuleResult("PASS", [_ev(hit)] + ([f["path"] for f in risk] if risk else []), risk)
    if risk: return RuleResult("UNVERIFIED", [f["path"] for f in risk][:3], risk)
    return RuleResult("UNVERIFIED", ["no redaction/masking marker in impl or tests"])
def _missing_manifest_refs(root, lang):
    missing, checked = [], []
    base = root / "language" / lang
    ts = base / "package.json"
    if lang == "typescript" and ts.is_file():
        try:
            data = json.loads(ts.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            data = {}
        for entry in data.get("files", []):
            checked.append(f"language/typescript/{entry}")
            if any(ch in entry for ch in "*?["):
                if not list(base.glob(entry)):
                    missing.append(f"language/typescript/package.json files -> missing glob {entry}")
            elif not (base / entry).exists():
                missing.append(f"language/typescript/package.json files -> missing {entry}")
    rust = base / "Cargo.toml"
    if lang == "rust" and rust.is_file():
        match = re.search(r"include\s*=\s*\[(.*?)\]", rust.read_text(encoding="utf-8", errors="ignore"), re.S)
        for entry in re.findall(r"\"([^\"]+)\"", match.group(1) if match else ""):
            checked.append(f"language/rust/{entry}")
            if any(ch in entry for ch in "*?["):
                if not list(base.glob(entry)):
                    missing.append(f"language/rust/Cargo.toml include -> missing glob {entry}")
            elif not (base / entry).exists():
                missing.append(f"language/rust/Cargo.toml include -> missing {entry}")
    manifest_in = base / "MANIFEST.in"
    if lang == "python" and manifest_in.is_file():
        for line in manifest_in.read_text(encoding="utf-8", errors="ignore").splitlines():
            stripped = line.strip()
            if stripped.startswith("include "):
                entry = stripped.split(None, 1)[1].strip()
                checked.append(f"language/python/{entry}")
                if not (base / entry).exists():
                    missing.append(f"language/python/MANIFEST.in -> missing {entry}")
            elif stripped.startswith("recursive-include "):
                parts = stripped.split()
                if len(parts) >= 3 and not ((base / parts[1]).is_dir() and list((base / parts[1]).rglob(parts[2]))):
                    checked.append(f"language/python/{parts[1]}/{parts[2]}")
                    missing.append(f"language/python/MANIFEST.in -> missing {parts[1]}/{parts[2]}")
    scan_files = []
    for rel_dir in ("scripts/release", "scripts/languages", "scripts/consumers", ".github/workflows"):
        directory = root / rel_dir
        if directory.is_dir():
            for path in sorted(directory.rglob("*")):
                if path.is_file() and path.suffix.lower() in {".py", ".ps1", ".sh", ".yml", ".yaml", ".cs", ".java", ".rs"}:
                    name = path.name.lower()
                    if not (name.startswith("test_") or name.endswith("_test.py")):
                        scan_files.append(path)
    path_rx = re.compile(rf"language/{re.escape(lang)}/[A-Za-z0-9_./-]+")
    output_dirs = {"build", "dist", "target", "out", "bin", "_build", "node_modules", "deps", "coverage", "obj", "crate", "doc", "artifacts"}
    binary_suffix = (".zip", ".jar", ".tgz", ".tar.gz", ".nupkg", ".whl", ".gem", ".dll", ".exe", ".a", ".so", ".dylib")
    for path in scan_files:
        text = path.read_text(encoding="utf-8", errors="ignore")
        rel = path.relative_to(root).as_posix()
        for match in path_rx.finditer(text):
            token = match.group(0).rstrip(".,)'\"`:;/")
            if not token or token.endswith("-") or any(ch in token for ch in "*$<>%{}") or token.endswith(binary_suffix):
                continue
            if any(seg.startswith("build") or seg in output_dirs for seg in token.split("/")[2:]):
                continue
            line_start = text.rfind("\n", 0, match.start()) + 1
            line_end = text.find("\n", match.start())
            line = text[line_start:line_end if line_end != -1 else len(text)]
            if any(term in line for term in ("startswith(", "re.sub(", "stale", "porcelain")):
                continue
            checked.append(token)
            if not (root / token).exists():
                prefix = "review: " if "default:" in line or token.endswith(".dspec") else ""
                missing.append(f"{prefix}{rel}:{_line(text, match.start())}: reference to missing path {token}")
    return checked, missing
def _manifest_paths(ctx):
    checked, missing = _missing_manifest_refs(ctx.root, ctx.lang)
    review = [m[len("review: "):] for m in missing if m.startswith("review: ")]
    confirmed = [m for m in missing if not m.startswith("review: ")]
    findings = []
    for item in sorted(set(review)):
        path = item.split(": reference")[0].split(":")[0]
        findings.append(_mk("review", "artifact_ci_license", ctx.lang, path, int(item.split(":")[1]), "guarded workflow default references pending file", item))
    if confirmed:
        for item in sorted(set(confirmed))[:5]:
            is_ref = item.startswith((".github/", "scripts/"))
            path = item.split(": reference")[0].split(":")[0] if is_ref else f"language/{ctx.lang}"
            findings.append(_mk("confirmed", "artifact_ci_license", ctx.lang, path, int(item.split(":")[1]) if is_ref else 1, "missing artifact/script referenced path", item))
        return RuleResult("FAIL", sorted(set(confirmed))[:5], findings)
    if checked: return RuleResult("PASS", [sorted(set(checked))[0], f"{len(set(checked))} declared/referenced paths checked"], findings)
    return RuleResult("UNVERIFIED", ["no packaging manifest or script path references found"], findings)
def _ci_coverage(ctx):
    directory = ctx.root / ".github" / "workflows"
    workflows = sorted(directory.glob("*.yml")) if directory.is_dir() else []
    if not workflows: return RuleResult("UNVERIFIED", ["no .github/workflows directory"])
    needle = f"language/{ctx.lang}/"
    matched = []
    for workflow in workflows:
        text = ctx.cache.read(workflow)
        index = text.find(needle)
        if index >= 0 and re.search(r"\brun:|working-directory:|uses:", text):
            matched.append(f".github/workflows/{workflow.name}:{_line(text, index)}: {needle}")
    if matched: return RuleResult("PASS", matched[:3])
    return RuleResult("FAIL", [f"no CI workflow references {needle}"], [_mk("confirmed", "artifact_ci_license", ctx.lang, f"language/{ctx.lang}", 1, f"no CI workflow path coverage for {needle}", "")])
def _license_files(base):
    return sorted(p for p in base.iterdir() if p.is_file() and (p.name.upper().startswith("LICENSE") or p.name.upper().startswith("COPYING"))) if base.is_dir() else []
def _manifest_files(base):
    out = []
    if not base.is_dir(): return out
    for walk, dirs, files in os.walk(base):
        dirs[:] = sorted(d for d in dirs if d.lower() not in SKIP_DIRS and d.lower() not in {"examples", "example", "tutorial", "application"})
        for filename in sorted(files):
            lower = filename.lower()
            if lower in MANIFEST_NAMES or lower.endswith(MANIFEST_SUFFIXES):
                out.append(Path(walk) / filename)
    return out
def _license(ctx):
    findings, forbidden_hits = [], []
    for manifest in _manifest_files(ctx.base):
        text = ctx.cache.read(manifest)
        for match in FORBIDDEN_LICENSE.finditer(text):
            line = _line(text, match.start())
            rel = manifest.relative_to(ctx.root).as_posix()
            forbidden_hits.append(f"{rel}:{line}: {_snippet(text, match.start())}")
            findings.append(_mk("confirmed", "artifact_ci_license", ctx.lang, rel, line, "forbidden/non-MIT license token in manifest", _snippet(text, match.start())))
    if forbidden_hits: return RuleResult("FAIL", forbidden_hits[:5], findings)
    local = _license_files(ctx.base)
    root_license = ctx.root / "LICENSE"
    root_mit = root_license.is_file() and bool(MIT_MARKER.search(ctx.cache.read(root_license)))
    if local:
        for license_file in local:
            if MIT_MARKER.search(ctx.cache.read(license_file)): return RuleResult("PASS", [f"{license_file.relative_to(ctx.root).as_posix()}: MIT marker"])
        rel = local[0].relative_to(ctx.root).as_posix()
        return RuleResult("FAIL", [f"{rel}: local license is not MIT"], [_mk("confirmed", "artifact_ci_license", ctx.lang, rel, 1, "language-local license file is not MIT", "")])
    declared_path = None
    for candidate in [ctx.base / "README.md", ctx.base / "PUBLISHING.md", ctx.base / "SETUP.md"] + _manifest_files(ctx.base):
        if candidate.is_file() and re.search(r"\bMIT\b", ctx.cache.read(candidate)):
            declared_path = candidate.relative_to(ctx.root).as_posix()
            break
    if root_mit and declared_path:
        findings.append(_mk("review", "artifact_ci_license", ctx.lang, f"language/{ctx.lang}", 1, "no language-local LICENSE/COPYING; MIT relies on repository root and metadata", declared_path))
        return RuleResult("PASS", ["LICENSE (root): MIT marker", f"{declared_path}: declares MIT"], findings)
    return RuleResult("FAIL", [f"language/{ctx.lang}: no MIT license file or declaration"], [_mk("confirmed", "artifact_ci_license", ctx.lang, f"language/{ctx.lang}", 1, "missing MIT license declaration", "")])
def _negative_controls(ctx):
    deny = _first(PATTERNS["negative_control"], ctx.tests)
    allow = _first(PATTERNS["allow_control"], ctx.tests)
    if deny and allow: return RuleResult("PASS", [_ev(deny), _ev(allow)])
    return RuleResult("UNVERIFIED", [f"test deny={'yes' if deny else 'no'}, allow={'yes' if allow else 'no'}"])
def _runtime_files(ctx):
    findings = []
    required = REQUIRED_MANIFESTS.get(ctx.lang, ())
    if ctx.lang == "lua":
        version_file = ctx.base / "VERSION"
        version = version_file.read_text(encoding="utf-8").strip() if version_file.is_file() else ""
        if not version or not (ctx.base / f"praxo-core-{version}-1.rockspec").is_file():
            findings.append(_mk("confirmed", "artifact_ci_license", ctx.lang, f"language/lua/praxo-core-{version or '<missing VERSION>'}-1.rockspec", 1, "missing runtime/packaging manifest", ""))
    else:
        for name in required:
            if not (ctx.base / name).exists():
                findings.append(_mk("confirmed", "artifact_ci_license", ctx.lang, f"language/{ctx.lang}/{name}", 1, "missing runtime/packaging manifest", ""))
    findings.extend(_findings(SECRET_SCAN, ctx.impl, "artifact_ci_license", ctx.lang, "possible committed private key or credential"))
    if findings: return RuleResult("FAIL", [f"{f['path']}:{f['line']}" for f in findings[:5]], findings)
    manifest = ", ".join(required) if required else "rockspec"
    return RuleResult("PASS", [f"language/{ctx.lang}/{manifest}: present; credential scan clean"])
SIMPLE = [
    ("policy.final_reauthorization", "policy_hitl", "final_reauth", ("impl", "tests"), "no final reauthorization marker in impl or tests"),
    ("policy.approval_snapshot", "policy_hitl", "approval_snapshot", ("impl", "tests"), "no approval snapshot/edit marker in impl or tests"),
    ("policy.inherited_child_policy", "policy_hitl", "inherit_policy", ("impl", "tests"), "no inherited child policy marker in impl or tests"),
    ("run.duplicate_ids", "run_recovery", "id_gen", ("impl", "tests"), "no unique run/session id generation marker"),
    ("run.resume_authority", "run_recovery", "resume", ("impl", "tests"), "no resume authority/reauthorization marker; 0.5.0 resume transitions pending outside Go"),
    ("bounds.retry_limits", "resource_bounds", "bounded_retry", ("impl",), "no bounded retry/attempt/step marker in impl"),
    ("bounds.timeouts", "resource_bounds", "timeout", ("impl",), "no timeout/deadline marker in impl"),
    ("bounds.cleanup", "resource_bounds", "cleanup", ("impl",), "no cleanup/close/shutdown marker in impl"),
    ("effects.effect_certainty", "external_effects", "effect_certainty", ("impl",), "no effect certainty/unknown-effect marker in impl"),
    ("effects.idempotency", "external_effects", "idempotency", ("impl", "tests"), "no idempotency marker in impl or tests"),
    ("effects.retry_authorization", "external_effects", "retry_auth", ("impl",), "no retry authorization marker in impl"),
    ("effects.reconciliation", "external_effects", "reconcile", ("impl", "tests"), "no reconciliation marker; 0.5.0 effect reconciliation pending outside Go"),
    ("path.containment", "path_ssrf_leak", "path_contain", ("impl",), "no path containment marker in impl"),
    ("path.origin_allowlist", "path_ssrf_leak", "origin_allow", ("impl",), "no origin/allowlist/trusted-base-URL marker in impl"),
]
RULES = ([
    ("policy.decision_strict", "policy_hitl", _decision_strict),
    ("policy.fail_closed_errors", "policy_hitl", _fail_closed),
    ("run.state_isolation", "run_recovery", _state_isolation),
    ("run.checkpoint_boundary", "run_recovery", _checkpoint),
    ("bounds.http_reads", "resource_bounds", lambda ctx: _http_bound(ctx, "resource_bounds")),
    ("bounds.queue_workers", "resource_bounds", _queue_bounds),
    ("path.redirect_policy", "path_ssrf_leak", _redirect_policy),
    ("path.tls_verification", "path_ssrf_leak", _tls_verification),
    ("path.secret_leak", "path_ssrf_leak", _secret_leak),
    ("path.bounded_responses", "path_ssrf_leak", lambda ctx: _http_bound(ctx, "path_ssrf_leak")),
    ("artifact.manifest_paths", "artifact_ci_license", _manifest_paths),
    ("artifact.ci_coverage", "artifact_ci_license", _ci_coverage),
    ("artifact.license_declaration", "artifact_ci_license", _license),
    ("artifact.negative_controls", "artifact_ci_license", _negative_controls),
    ("artifact.runtime_files_secrets", "artifact_ci_license", _runtime_files)] +
    [(rid, cls, _simple_rule(key, pools, msg)) for rid, cls, key, pools, msg in SIMPLE])
def audit(root=ROOT, languages=None):
    root = Path(root).resolve()
    selected = tuple(languages) if languages else LANGUAGES
    cache = TextCache()
    matrix, findings = {}, []
    rule_counts = {"PASS": 0, "FAIL": 0, "UNVERIFIED": 0}
    cell_counts = {"PASS": 0, "FAIL": 0, "UNVERIFIED": 0}
    ordered = sorted(RULES, key=lambda item: (CLASSES.index(item[1]), item[0]))
    for lang in selected:
        ctx = _context(root, lang, cache)
        cells = {}
        for cls in CLASSES:
            rules = []
            for rule_id, rule_cls, fn in ordered:
                if rule_cls != cls:
                    continue
                result = fn(ctx)
                rule_counts[result.status] += 1
                findings.extend(result.findings)
                rules.append({"id": rule_id, "description": rule_id, "status": result.status, "evidence": result.evidence})
            statuses = [rule["status"] for rule in rules]
            status = "FAIL" if "FAIL" in statuses else ("UNVERIFIED" if "UNVERIFIED" in statuses else "PASS")
            cell_counts[status] += 1
            cells[cls] = {"status": status, "counts": {k: statuses.count(k) for k in ("PASS", "FAIL", "UNVERIFIED")}, "rules": rules}
        matrix[lang] = cells
    confirmed = [f for f in findings if f["severity"] == "confirmed"]
    review = [f for f in findings if f["severity"] == "review"]
    return {
        "schema": 1, "probe": "x1_risk_audit", "root": str(root), "mode": "static_repository_scan", "runtime_verification": "not_run",
        "legend": {"PASS": "static protective control marker/test evidence found and no confirmed risky pattern",
                   "FAIL": "confirmed risky pattern or missing required artifact/license/CI coverage",
                   "UNVERIFIED": "no confirmed failure and protective evidence absent or requires runtime/toolchain proof"},
        "classes": list(CLASSES), "languages": list(selected),
        "summary": {"languages": len(selected), "classes": len(CLASSES), "cells": len(selected) * len(CLASSES),
                    "cell_status_counts": cell_counts, "rule_status_counts": rule_counts,
                    "confirmed_findings": len(confirmed), "review_findings": len(review)},
        "matrix": matrix, "findings": confirmed + review}
def render_text(report):
    s = report["summary"]
    lines = [f"X1 risk audit (static): languages={s['languages']} classes={s['classes']} cells={s['cells']}",
             f"cell status: PASS={s['cell_status_counts']['PASS']} FAIL={s['cell_status_counts']['FAIL']} UNVERIFIED={s['cell_status_counts']['UNVERIFIED']}",
             f"rule status: PASS={s['rule_status_counts']['PASS']} FAIL={s['rule_status_counts']['FAIL']} UNVERIFIED={s['rule_status_counts']['UNVERIFIED']}",
             f"confirmed findings={s['confirmed_findings']} review findings={s['review_findings']}", "",
             "matrix (P=PASS F=FAIL U=UNVERIFIED):",
             "language".ljust(12) + " ".join(c[:10].ljust(10) for c in report["classes"])]
    for lang in report["languages"]:
        lines.append(lang.ljust(12) + " ".join(report["matrix"][lang][c]["status"][:1].ljust(10) for c in report["classes"]))
    lines.extend(["", "per-language evidence:"])
    for lang in report["languages"]:
        parts = []
        for cls in report["classes"]:
            cell = report["matrix"][lang][cls]
            paths = [r["evidence"][0] for r in cell["rules"] if r["evidence"]][:2]
            parts.append(f"{cls}={cell['status']} [{cell['counts']['PASS']}/{len(cell['rules'])} pass] " + (" | ".join(paths) if paths else "no evidence"))
        lines.append(f"{lang}: " + " ; ".join(parts))
    lines.extend(["", "findings:"])
    if not report["findings"]:
        lines.append("  none")
    for finding in report["findings"]:
        loc = finding["path"] + (f":{finding['line']}" if finding.get("line") else "")
        lines.append(f"  [{finding['severity']}] {finding['class']} {finding['language']} {loc}: {finding['message']} ({finding.get('text', '')})")
    return "\n".join(lines)
def main(argv=None):
    parser = argparse.ArgumentParser(description="X1 static risk audit probe")
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--format", choices=("text", "json"), default="text")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--languages", nargs="*")
    parser.add_argument("--fail-on-fail", action="store_true")
    args = parser.parse_args(argv)
    report = audit(args.root, args.languages)
    rendered = json.dumps(report, indent=2, sort_keys=True) if args.format == "json" else render_text(report)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered + "\n", encoding="utf-8")
    print(rendered)
    return 1 if args.fail_on_fail and report["summary"]["confirmed_findings"] else 0
if __name__ == "__main__":
    raise SystemExit(main())
