from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

from scripts.ci import ci_changes

BASE_REQUIRED = ("changes", "docs-build")

SCOPE_CONDITIONS = {
    "core-runtime": (
        "needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true' || "
        "contains(fromJSON(needs.changes.outputs.languages), 'go')"
    ),
    "python-runtime": (
        "needs.changes.outputs.full == 'true' || "
        "contains(fromJSON(needs.changes.outputs.languages), 'python')"
    ),
    "typescript-runtime": (
        "needs.changes.outputs.full == 'true' || "
        "contains(fromJSON(needs.changes.outputs.languages), 'typescript')"
    ),
    "java-runtime": (
        "needs.changes.outputs.full == 'true' || "
        "contains(fromJSON(needs.changes.outputs.languages), 'java')"
    ),
}

UNSELECTED_BLOCKING_CONCLUSIONS = frozenset({"failure"})


def normalize_routing(routing: dict | None) -> dict | None:
    if not isinstance(routing, dict):
        return None
    normalized = {}
    for key, value in routing.items():
        if isinstance(value, str):
            text = value.strip()
            if text in {"true", "false"}:
                normalized[key] = text == "true"
            elif text.startswith("[") or text.startswith("{"):
                try:
                    normalized[key] = json.loads(text)
                except json.JSONDecodeError:
                    return None
            else:
                normalized[key] = value
        else:
            normalized[key] = value
    for required_key in ("full", "core", "languages"):
        if required_key not in normalized:
            return None
    if not isinstance(normalized["languages"], list) or not all(
        isinstance(item, str) for item in normalized["languages"]
    ):
        return None
    return normalized


def required_jobs_for_routing(routing: dict, extra_required=()) -> list[str]:
    normalized = normalize_routing(routing)
    if normalized is None:
        raise ValueError("invalid routing inputs; expected full, core, and languages")
    full = bool(normalized["full"])
    core = bool(normalized["core"])
    languages = set(normalized["languages"])
    selected = list(BASE_REQUIRED)
    predicates = {
        "core-runtime": full or core or "go" in languages,
        "python-runtime": full or "python" in languages,
        "typescript-runtime": full or "typescript" in languages,
        "java-runtime": full or "java" in languages,
    }
    for job_key in SCOPE_CONDITIONS:
        if predicates[job_key]:
            selected.append(job_key)
    for job_key in extra_required:
        if job_key not in selected:
            selected.append(job_key)
    return selected


def _conclusion_of(value) -> str | None:
    if isinstance(value, dict):
        result = value.get("result")
        return result if isinstance(result, str) else None
    if isinstance(value, str):
        return value
    return None


def evaluate_gate(
    routing: dict | None = None,
    job_results: dict | None = None,
    *,
    needs: dict | None = None,
    files: list[str] | None = None,
    event: str = "pull_request",
    ref_type: str = "branch",
    workflow_file: str = ".github/workflows/pr-gate.yml",
    extra_required=(),
) -> dict:
    failures: list[str] = []
    if routing is None and files is not None:
        routing = ci_changes.classify(
            files, event=event, ref_type=ref_type, workflow_file=workflow_file
        )
    if needs is not None:
        if job_results is None:
            job_results = needs
        if routing is None and isinstance(needs.get("changes"), dict):
            routing = needs["changes"].get("outputs")
    normalized_routing = normalize_routing(routing)
    if normalized_routing is None:
        return {
            "ok": False,
            "required": list(BASE_REQUIRED),
            "failures": ["routing: missing or invalid routing report (fail-closed)"],
            "results": {},
        }
    if not isinstance(job_results, dict):
        return {
            "ok": False,
            "required": list(BASE_REQUIRED),
            "failures": ["job_results: missing or invalid job results (fail-closed)"],
            "results": {},
        }

    required = required_jobs_for_routing(normalized_routing, extra_required)
    results = {key: _conclusion_of(value) for key, value in job_results.items()}
    required_set = set(required)

    for job in required:
        conclusion = results.get(job)
        if conclusion is None:
            failures.append(f"{job}: missing result (expected 'success')")
        elif conclusion != "success":
            detail = " (skipped is not runtime acceptance)" if conclusion == "skipped" else ""
            failures.append(f"{job}: conclusion '{conclusion}' != 'success'{detail}")

    for job in sorted(results):
        if job in required_set:
            continue
        conclusion = results[job]
        if conclusion in UNSELECTED_BLOCKING_CONCLUSIONS:
            failures.append(f"{job}: unselected job reported '{conclusion}' (fail-closed)")

    return {
        "ok": not failures,
        "required": required,
        "failures": failures,
        "results": results,
    }


def _load_json_arg(value: str | None) -> dict | None:
    if value is None:
        return None
    text = value.strip()
    if not text:
        return None
    if text.startswith("@"):
        return json.loads(Path(text[1:]).read_text(encoding="utf-8"))
    if not text.startswith(("{", "[")) and Path(text).is_file():
        return json.loads(Path(text).read_text(encoding="utf-8"))
    return json.loads(text)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Evaluate the scoped pr-gate aggregation result")
    parser.add_argument("--routing-json", help="inline JSON, @file, or file path for routing outputs")
    parser.add_argument("--needs-json", help="inline JSON, @file, or file path for GitHub needs context")
    parser.add_argument("--job-results", help="inline JSON, @file, or file path for {jobKey: conclusion}")
    parser.add_argument("--files", nargs="*", help="changed files to classify when no routing JSON is given")
    parser.add_argument("--base", help="base revision for git diff")
    parser.add_argument("--head", default="HEAD", help="head revision for git diff")
    parser.add_argument("--extra-required", nargs="*", default=[], help="additional required job keys")
    parser.add_argument("--output", help="optional path to write the JSON report")
    args = parser.parse_args(argv)

    try:
        needs = _load_json_arg(args.needs_json or os.environ.get("NEEDS_JSON"))
        routing = _load_json_arg(args.routing_json or os.environ.get("ROUTING_JSON"))
        job_results = _load_json_arg(args.job_results or os.environ.get("JOB_RESULTS"))
        files = args.files
        if files is None and (args.base or os.environ.get("CI_CHANGED_FILES") is not None):
            override = os.environ.get("CI_CHANGED_FILES")
            if args.files is None and override is not None and not args.base:
                files = [line for line in override.splitlines() if line]
            elif args.base:
                files = ci_changes.git_diff(args.base, args.head)
        report = evaluate_gate(
            routing=routing,
            job_results=job_results,
            needs=needs,
            files=files,
            extra_required=args.extra_required,
        )
    except (OSError, ValueError, json.JSONDecodeError) as error:
        report = {
            "ok": False,
            "required": list(BASE_REQUIRED),
            "failures": [f"input error: {error}"],
            "results": {},
        }

    rendered = json.dumps(report, indent=2, sort_keys=True)
    print(rendered)
    if args.output:
        Path(args.output).write_text(rendered + "\n", encoding="utf-8")
    if not report["ok"]:
        for failure in report["failures"]:
            print(f"::error::{failure}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
