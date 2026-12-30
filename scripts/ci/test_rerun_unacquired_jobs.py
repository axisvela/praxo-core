from __future__ import annotations

import contextlib
import io
import json
import subprocess
import unittest
from unittest.mock import patch

from scripts.ci import rerun_unacquired_jobs as rerun


def completed_result(stdout="", returncode=0, stderr=""):
    return subprocess.CompletedProcess(
        ["gh", "api"], returncode, json.dumps(stdout) if not isinstance(stdout, str) else stdout, stderr
    )


def job(job_id, name="test", *, status="completed", conclusion="cancelled",
        runner_name="", steps=(), check_run_url=None):
    entry = {
        "id": job_id,
        "name": name,
        "status": status,
        "conclusion": conclusion,
        "runner_name": runner_name,
        "steps": list(steps),
    }
    if check_run_url is not None:
        entry["check_run_url"] = check_run_url
    return entry


class FakeGh:
    def __init__(self, responses):
        self.responses = responses
        self.calls = []

    def __call__(self, command, timeout=120):
        self.calls.append(tuple(command))
        method, endpoint = command[3], command[4]
        key = (method, endpoint)
        if key not in self.responses:
            return subprocess.CompletedProcess(command, 1, "", "HTTP 404")
        value = self.responses[key]
        if isinstance(value, Exception):
            raise value
        if isinstance(value, subprocess.CompletedProcess):
            return value
        if callable(value):
            value = value()
        return subprocess.CompletedProcess(
            command, 0,
            value if isinstance(value, str) else json.dumps(value), "",
        )

    @property
    def posts(self):
        return [call for call in self.calls if call[3] == "POST"]


class RerunUnacquiredJobsTests(unittest.TestCase):
    def plan(self, responses, run_id=42, **kwargs):
        gh = FakeGh(responses)
        result = rerun.plan_or_rerun("axisvela/praxo-core", run_id, runner=gh, **kwargs)
        return result, gh

    def base_responses(self, jobs, *, status="completed", total=None):
        repo = "axisvela/praxo-core"
        return {
            ("GET", f"repos/{repo}/actions/runs/42"): {"status": status},
            ("GET", f"repos/{repo}/actions/runs/42/jobs?per_page=100&page=1"): {
                "total_count": len(jobs) if total is None else total,
                "jobs": jobs,
            },
            ("POST", f"repos/{repo}/actions/runs/42/rerun-failed-jobs"): {},
        }

    def test_zero_step_unacquired_job_is_planned_and_executed(self):
        responses = self.base_responses([job(1, "macos"), job(2, "linux", conclusion="success")])
        plan, gh = self.plan(responses)
        self.assertTrue(plan["ok"])
        self.assertTrue(plan["dry_run"])
        self.assertFalse(plan["posted"])
        self.assertEqual(plan["rerun_jobs"], ["macos"])
        self.assertEqual(plan["also_rerun_jobs"], [])
        self.assertEqual(plan["details"]["eligible"][0]["category"], "unacquired")
        self.assertEqual(gh.posts, [])

        executed, gh = self.plan(responses, execute=True)
        self.assertTrue(executed["posted"])
        self.assertFalse(executed["dry_run"])
        self.assertEqual(len(gh.posts), 1)
        self.assertEqual(
            gh.posts[0][3:],
            ("POST", "repos/axisvela/praxo-core/actions/runs/42/rerun-failed-jobs"),
        )

    def test_capacity_annotation_with_steps_is_eligible(self):
        url = "https://api.github.com/repos/axisvela/praxo-core/check-runs/77"
        annotations = [{"title": "Cancelled", "message": "The job was not acquired by Runner of type hosted due to capacity constraints"}]
        responses = self.base_responses([
            job(1, "windows", steps=[{"name": "Set up"}], check_run_url=url),
        ])
        responses[("GET", "repos/axisvela/praxo-core/check-runs/77/annotations?per_page=100")] = annotations
        plan, _ = self.plan(responses)
        self.assertEqual(plan["rerun_jobs"], ["windows"])
        self.assertEqual(plan["details"]["eligible"][0]["category"], "unacquired")
        self.assertIn("capacity annotation", plan["details"]["eligible"][0]["reason"])

    def test_empty_runner_with_steps_without_annotation_needs_explicit_override(self):
        url = "https://api.github.com/repos/axisvela/praxo-core/check-runs/88"
        responses = self.base_responses([
            job(1, "windows", steps=[{"name": "Run tests"}], check_run_url=url),
        ])
        responses[("GET", "repos/axisvela/praxo-core/check-runs/88/annotations?per_page=100")] = [
            {"title": "Cancelled", "message": "Something else"}
        ]
        plan, gh = self.plan(responses, execute=True)
        self.assertEqual(plan["rerun_jobs"], [])
        self.assertFalse(plan["posted"])
        self.assertEqual(gh.posts, [])
        self.assertEqual(plan["details"]["skipped_cancelled"][0]["name"], "windows")
        self.assertIn("no capacity annotation", plan["details"]["skipped_cancelled"][0]["reason"])

        override, gh = self.plan(responses, execute=True, allow_empty_runner_only=True)
        self.assertTrue(override["posted"])
        self.assertEqual(override["details"]["eligible"][0]["category"], "empty-runner-only")

    def test_foreign_or_malformed_check_url_is_ignored(self):
        for url in (
            "https://api.github.com/repos/other/repo/check-runs/1",
            "https://api.github.com/repos/axisvela/praxo-core/check-runs/not-a-number",
            "not-a-url",
        ):
            with self.subTest(url=url):
                responses = self.base_responses([
                    job(1, "windows", steps=[{"name": "Run tests"}], check_run_url=url),
                ])
                plan, gh = self.plan(responses)
                self.assertEqual(plan["rerun_jobs"], [])
                self.assertFalse(any("/annotations" in call[4] for call in gh.calls))

    def test_annotation_fetch_failure_propagates(self):
        url = "https://api.github.com/repos/axisvela/praxo-core/check-runs/5"
        responses = self.base_responses([
            job(1, "windows", steps=[{"name": "Run tests"}], check_run_url=url),
        ])
        responses[("GET", "repos/axisvela/praxo-core/check-runs/5/annotations?per_page=100")] = (
            subprocess.TimeoutExpired(["gh", "api"], 120)
        )
        with self.assertRaises(subprocess.TimeoutExpired):
            self.plan(responses)

    def test_mixed_run_blocks_unless_explicitly_allowed(self):
        responses = self.base_responses([
            job(1, "macos", conclusion="cancelled"),
            job(2, "lint", conclusion="failure", runner_name="runner-1", steps=[{"name": "Lint"}]),
        ])
        with self.assertRaisesRegex(rerun.RerunSafetyError, "mixed run blocked.*lint"):
            self.plan(responses, execute=True)
        plan, gh = self.plan(responses, execute=True, allow_mixed_run=True)
        self.assertTrue(plan["posted"])
        self.assertTrue(plan["mixed_run"])
        self.assertEqual(plan["also_rerun_jobs"], ["lint"])
        self.assertEqual(len(gh.posts), 1)

    def test_cancelled_job_with_real_runner_is_not_treated_as_unacquired(self):
        responses = self.base_responses([
            job(1, "real", conclusion="cancelled", runner_name="runner-x", steps=[{"name": "Run"}]),
        ])
        plan, gh = self.plan(responses, execute=True)
        self.assertEqual(plan["rerun_jobs"], [])
        self.assertFalse(plan["posted"])
        self.assertEqual(plan["message"], "no unacquired jobs to rerun")
        self.assertEqual(gh.posts, [])

    def test_non_completed_or_incomplete_run_blocks(self):
        responses = self.base_responses([job(1)], status="in_progress")
        with self.assertRaisesRegex(rerun.RerunSafetyError, "not 'completed'"):
            self.plan(responses)
        for status in ("queued", "waiting", None):
            responses = self.base_responses([job(1, status=status)])
            with self.assertRaisesRegex(rerun.RerunSafetyError, "non-completed job"):
                self.plan(responses)

    def test_invalid_arguments_fail_before_api_calls(self):
        gh = FakeGh({})
        for repo in ("", "axisvela", "a/b/c", "https://github.com/a/b"):
            with self.subTest(repo=repo), self.assertRaises(rerun.RerunSafetyError):
                rerun.plan_or_rerun(repo, 1, runner=gh)
        for run_id in (0, -1, "1", True, None):
            with self.subTest(run_id=run_id), self.assertRaises(rerun.RerunSafetyError):
                rerun.plan_or_rerun("axisvela/praxo-core", run_id, runner=gh)
        self.assertEqual(gh.calls, [])

    def test_gh_error_and_malformed_json_raise(self):
        repo = "axisvela/praxo-core"
        runner = FakeGh({("GET", f"repos/{repo}/actions/runs/42"): subprocess.CompletedProcess([], 1, "", "HTTP 403")})
        with self.assertRaisesRegex(rerun.RerunSafetyError, "HTTP 403"):
            rerun.plan_or_rerun(repo, 42, runner=runner)
        runner = FakeGh({("GET", f"repos/{repo}/actions/runs/42"): "{bad json"})
        with self.assertRaisesRegex(rerun.RerunSafetyError, "malformed JSON"):
            rerun.plan_or_rerun(repo, 42, runner=runner)

    def test_job_pagination_and_validation(self):
        repo = "axisvela/praxo-core"
        first = job(1, "a")
        second = job(2, "b")

        def response():
            return {"total_count": 2, "jobs": [first]}

        responses = {
            ("GET", f"repos/{repo}/actions/runs/42"): {"status": "completed"},
            ("GET", f"repos/{repo}/actions/runs/42/jobs?per_page=100&page=1"): response,
            ("GET", f"repos/{repo}/actions/runs/42/jobs?per_page=100&page=2"): {
                "total_count": 2, "jobs": [second]
            },
        }
        plan, _ = self.plan(responses)
        self.assertEqual(plan["rerun_jobs"], ["a", "b"])

        bad_pages = [
            {"total_count": "2", "jobs": [first]},
            {"total_count": True, "jobs": [first]},
            {"total_count": 1001, "jobs": [first]},
            {"total_count": 2, "jobs": "no"},
            {"total_count": 2, "jobs": []},
            {"total_count": 2, "jobs": [first, second, job(3)]},
            {"total_count": 1, "jobs": []},
        ]
        for page in bad_pages:
            with self.subTest(page=page):
                responses = {
                    ("GET", f"repos/{repo}/actions/runs/42"): {"status": "completed"},
                    ("GET", f"repos/{repo}/actions/runs/42/jobs?per_page=100&page=1"): page,
                }
                with self.assertRaises(rerun.RerunSafetyError):
                    self.plan(responses)

        missing_second = {
            ("GET", f"repos/{repo}/actions/runs/42"): {"status": "completed"},
            ("GET", f"repos/{repo}/actions/runs/42/jobs?per_page=100&page=1"): {"total_count": 2, "jobs": [first]},
        }
        with self.assertRaisesRegex(rerun.RerunSafetyError, "HTTP 404"):
            self.plan(missing_second)

    def test_cli_dry_run_json_and_errors(self):
        responses = self.base_responses([job(1, "macos")])
        gh = FakeGh(responses)
        with patch.object(rerun, "default_runner", gh):
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                self.assertEqual(rerun.main(["--repo", "axisvela/praxo-core", "--run-id", "42", "--json"]), 0)
            parsed = json.loads(stdout.getvalue())
            self.assertTrue(parsed["dry_run"])
            self.assertEqual(parsed["rerun_jobs"], ["macos"])
            self.assertEqual(gh.posts, [])

            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                self.assertEqual(rerun.main(["--repo", "axisvela/praxo-core", "--run-id", "42", "--execute"]), 0)
            self.assertIn("EXECUTED", stdout.getvalue())
            self.assertEqual(len(gh.posts), 1)

        empty_gh = FakeGh({
            ("GET", "repos/axisvela/praxo-core/actions/runs/42"): {"status": "completed"},
            ("GET", "repos/axisvela/praxo-core/actions/runs/42/jobs?per_page=100&page=1"): {
                "total_count": 1, "jobs": [job(1, conclusion="success")]
            },
        })
        with patch.object(rerun, "default_runner", empty_gh):
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                self.assertEqual(rerun.main(["--repo", "axisvela/praxo-core", "--run-id", "42"]), 0)
            self.assertIn("no unacquired jobs to rerun", stdout.getvalue())

        bad_gh = FakeGh({})
        with patch.object(rerun, "default_runner", bad_gh):
            stderr = io.StringIO()
            with contextlib.redirect_stderr(stderr):
                self.assertEqual(rerun.main(["--repo", "bad", "--run-id", "42"]), 1)
            self.assertIn("rerun blocked", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
