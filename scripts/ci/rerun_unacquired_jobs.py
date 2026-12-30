from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys

REPO_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
CAPACITY_MARKERS = ("not acquired by runner", "capacity constraints")


class RerunSafetyError(Exception):
    pass


def default_runner(command, timeout=120):
    return subprocess.run(
        command,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
        check=False,
    )


def gh_api_json(runner, method, endpoint):
    command = ["gh", "api", "--method", method, endpoint]
    result = runner(command, timeout=120)
    if result.returncode != 0:
        detail = (result.stderr or "").strip()[:400]
        raise RerunSafetyError(f"gh api {method} {endpoint} failed ({result.returncode}): {detail}")
    stdout = (result.stdout or "").strip()
    if not stdout:
        return {}
    try:
        return json.loads(stdout)
    except json.JSONDecodeError as error:
        raise RerunSafetyError(f"malformed JSON from {endpoint}") from error


def fetch_run_jobs(repo, run_id, runner, per_page=100):
    jobs = []
    total = None
    page = 1
    while True:
        endpoint = f"repos/{repo}/actions/runs/{run_id}/jobs?per_page={per_page}&page={page}"
        data = gh_api_json(runner, "GET", endpoint)
        if not isinstance(data, dict) or type(data.get("total_count")) is not int or data["total_count"] < 0:
            raise RerunSafetyError(f"{repo} run {run_id}: invalid jobs page")
        count = data["total_count"]
        if count > 1000:
            raise RerunSafetyError(f"{repo} run {run_id}: job count exceeds safety limit ({count})")
        if total is not None and total != count:
            raise RerunSafetyError(f"{repo} run {run_id}: total_count changed during pagination")
        total = count
        batch = data.get("jobs")
        if not isinstance(batch, list):
            raise RerunSafetyError(f"{repo} run {run_id}: jobs field is not a list")
        jobs.extend(job for job in batch if isinstance(job, dict))
        if len(jobs) > total:
            raise RerunSafetyError(f"{repo} run {run_id}: returned more jobs than total_count")
        if len(jobs) == total:
            return jobs
        if not batch:
            raise RerunSafetyError(f"{repo} run {run_id}: incomplete job pagination")
        page += 1


def has_capacity_annotation(annotations) -> bool:
    if not isinstance(annotations, list):
        return False
    for item in annotations:
        if not isinstance(item, dict):
            continue
        text = f"{item.get('title') or ''}\n{item.get('message') or ''}".lower()
        if any(marker in text for marker in CAPACITY_MARKERS):
            return True
    return False


def fetch_job_annotations(repo, job, runner):
    url = job.get("check_run_url")
    if not isinstance(url, str):
        return []
    marker = f"/repos/{repo}/check-runs/"
    if marker not in url:
        return []
    check_id = url.split(marker, 1)[1].split("/", 1)[0]
    if not check_id.isdigit():
        return []
    data = gh_api_json(runner, "GET", f"repos/{repo}/check-runs/{check_id}/annotations?per_page=100")
    return data if isinstance(data, list) else []


def classify_jobs(repo, jobs, runner, allow_empty_runner_only=False) -> dict:
    eligible = []
    also_rerun = []
    skipped_candidates = []

    for job in jobs:
        name = str(job.get("name") or f"job-{job.get('id')}")
        job_id = job.get("id")
        status = job.get("status")
        conclusion = job.get("conclusion")
        runner_name = job.get("runner_name")
        steps = job.get("steps")
        step_count = len(steps) if isinstance(steps, list) else 0
        runner_empty = runner_name is None or not str(runner_name).strip()

        if status != "completed":
            raise RerunSafetyError(f"run contains non-completed job {name} ({status})")

        is_target = False
        reason = ""
        category = ""
        if conclusion == "cancelled" and runner_empty:
            if step_count == 0:
                is_target = True
                category = "unacquired"
                reason = "cancelled with empty runner_name and zero steps"
            else:
                annotations = fetch_job_annotations(repo, job, runner)
                if has_capacity_annotation(annotations):
                    is_target = True
                    category = "unacquired"
                    reason = f"cancelled with empty runner_name and capacity annotation ({step_count} steps)"
                elif allow_empty_runner_only:
                    is_target = True
                    category = "empty-runner-only"
                    reason = "explicit --allow-empty-runner-only (no capacity annotation)"
                else:
                    reason = "empty runner_name with executed steps but no capacity annotation"

        summary = {"id": job_id, "name": name, "reason": reason}
        if is_target:
            summary["category"] = category
            eligible.append(summary)
        elif conclusion not in {"success", "skipped"}:
            entry = dict(summary, conclusion=conclusion, runner_name=runner_name, steps=step_count)
            also_rerun.append(entry)
            if conclusion == "cancelled":
                skipped_candidates.append(entry)

    return {
        "eligible": eligible,
        "also_rerun": also_rerun,
        "skipped_cancelled": skipped_candidates,
        "success_count": sum(j.get("conclusion") == "success" for j in jobs),
        "skipped_count": sum(j.get("conclusion") == "skipped" for j in jobs),
    }


def plan_or_rerun(
    repo,
    run_id,
    *,
    execute=False,
    allow_empty_runner_only=False,
    allow_mixed_run=False,
    runner=None,
) -> dict:
    runner = default_runner if runner is None else runner
    if not REPO_RE.fullmatch(repo or ""):
        raise RerunSafetyError("repository must be owner/name")
    if type(run_id) is not int or run_id <= 0:
        raise RerunSafetyError("run_id must be a positive integer")

    run = gh_api_json(runner, "GET", f"repos/{repo}/actions/runs/{run_id}")
    if not isinstance(run, dict) or run.get("status") != "completed":
        status = run.get("status") if isinstance(run, dict) else None
        raise RerunSafetyError(f"run {run_id} status is {status!r}, not 'completed'; refusing concurrent rerun")

    jobs = fetch_run_jobs(repo, run_id, runner)
    summary = classify_jobs(repo, jobs, runner, allow_empty_runner_only)
    eligible = summary["eligible"]
    also_rerun = summary["also_rerun"]

    if not eligible:
        return {
            "ok": True,
            "dry_run": True,
            "posted": False,
            "message": "no unacquired jobs to rerun",
            "run_id": run_id,
            "rerun_jobs": [],
            "also_rerun_jobs": [entry["name"] for entry in also_rerun],
            "details": summary,
        }

    if also_rerun and not allow_mixed_run:
        names = ", ".join(entry["name"] for entry in also_rerun)
        raise RerunSafetyError(
            "mixed run blocked: rerun-failed-jobs would also rerun non-unacquired failed/cancelled job(s): "
            f"{names}. Inspect those jobs and pass --allow-mixed-run only if rerunning them is intended."
        )

    posted = False
    if execute:
        gh_api_json(runner, "POST", f"repos/{repo}/actions/runs/{run_id}/rerun-failed-jobs")
        posted = True

    return {
        "ok": True,
        "dry_run": not posted,
        "posted": posted,
        "message": "rerun-failed-jobs requested" if posted else "dry-run plan only",
        "run_id": run_id,
        "rerun_jobs": [entry["name"] for entry in eligible],
        "also_rerun_jobs": [entry["name"] for entry in also_rerun],
        "mixed_run": bool(also_rerun),
        "details": summary,
    }


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(
        description="Precisely identify and optionally rerun only capacity-unacquired cancelled jobs"
    )
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "axisvela/praxo-core"))
    parser.add_argument("--run-id", type=int, required=True)
    parser.add_argument("--execute", action="store_true", help="perform POST rerun-failed-jobs (default is dry-run)")
    parser.add_argument("--allow-empty-runner-only", action="store_true",
                        help="also include cancelled jobs with empty runner_name even without capacity annotations")
    parser.add_argument("--allow-mixed-run", action="store_true",
                        help="allow rerun-failed-jobs when non-unacquired failed/cancelled jobs would also rerun")
    parser.add_argument("--json", action="store_true", help="print machine-readable JSON summary")
    args = parser.parse_args(argv)

    try:
        result = plan_or_rerun(
            args.repo,
            args.run_id,
            execute=args.execute,
            allow_empty_runner_only=args.allow_empty_runner_only,
            allow_mixed_run=args.allow_mixed_run,
        )
    except (RerunSafetyError, OSError, subprocess.SubprocessError) as error:
        print(f"rerun blocked: {error}", file=sys.stderr)
        return 1

    if args.json:
        print(json.dumps(result, indent=2, sort_keys=True))
        return 0

    print(result["message"] if result["message"] == "no unacquired jobs to rerun" else result["message"])
    if result["rerun_jobs"]:
        mode = "EXECUTED" if result["posted"] else "DRY-RUN (no POST; pass --execute to rerun)"
        print(f"{mode}: run {args.run_id} jobs: {', '.join(result['rerun_jobs'])}")
    if result["also_rerun_jobs"] and (result["rerun_jobs"] or result.get("mixed_run")):
        print(f"warning: rerun-failed-jobs also reruns non-unacquired jobs: {', '.join(result['also_rerun_jobs'])}")
    for entry in result["details"]["skipped_cancelled"]:
        print(f"skipped cancelled job {entry['name']}: {entry['reason']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
