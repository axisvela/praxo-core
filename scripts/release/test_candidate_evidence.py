import io
import subprocess
import unittest
from unittest.mock import patch

from scripts.release import verify_release_checks as gate


REPO = "axisvela/praxo-core"
SHA = "a" * 40


class CandidateEvidenceTests(unittest.TestCase):
    def setUp(self):
        from scripts.release.test_release_checks import ReleaseChecksTests
        self.fake_gh = ReleaseChecksTests.fake_gh.__get__(self)
        self.set_workflow = ReleaseChecksTests.set_workflow.__get__(self)
        ReleaseChecksTests.setUp(self)

    def verify(self):
        return gate.verify_release_checks(REPO, SHA)

    def test_no_final_commit_scope_or_release_range_acceptance_claim(self):
        with patch("sys.stdout", new_callable=io.StringIO) as output:
            self.assertEqual(gate.main(["--repo", REPO, "--sha", SHA]), 0)
        self.assertIn("do not establish release-range runtime acceptance", output.getvalue())
        for call in self.mock_process.call_args_list:
            self.assertNotIn("/commits/", call.args[0][4])
            self.assertNotIn("/compare/", call.args[0][4])

    def test_required_ci_and_docs_jobs_cannot_be_skipped_or_substituted(self):
        for run_id, name in ((101, "changes"), (201, "build")):
            endpoint = f"repos/{REPO}/actions/runs/{run_id}/attempts/1/jobs"
            original = self.responses[endpoint]
            for jobs in ([{"name": "unrelated", "status": "completed", "conclusion": "success"}],
                         [{"name": name, "status": "completed", "conclusion": "skipped"}]):
                self.responses[endpoint] = [{"total_count": len(jobs), "jobs": jobs}]
                with self.assertRaisesRegex(gate.GateError, "required job"):
                    self.verify()
            self.responses[endpoint] = original

    def test_routed_security_and_bridge_skips_are_reported_not_required(self):
        from scripts.release.test_release_checks import run_fixture
        for index, name in enumerate(gate.OPTIONAL_WORKFLOWS, 3):
            run = run_fixture(name, id=index * 100, workflow_id=index * 10)
            self.set_workflow(name, index * 10, run, [
                {"name": "changes", "status": "completed", "conclusion": "success"},
                {"name": "module-security" if name == "ci-security" else "lisp-bridge",
                 "status": "completed", "conclusion": "skipped"}])
        for message in self.verify()[2:]:
            self.assertIn("1 skipped (not runtime acceptance)", message)

    def test_optional_evidence_api_errors_are_not_missing_evidence(self):
        self.responses[f"repos/{REPO}/actions/workflows/ci-core.yml"] = subprocess.CalledProcessError(
            1, ["gh", "api"], stderr="HTTP 403")
        with self.assertRaisesRegex(gate.GateError, "unavailable"):
            self.verify()

    def test_optional_workflow_requires_successful_changes_job(self):
        from scripts.release.test_release_checks import run_fixture
        self.set_workflow("ci-security", 30, run_fixture("ci-security", id=301, workflow_id=30), [
            {"name": "module-security", "status": "completed", "conclusion": "success"}])
        with self.assertRaisesRegex(gate.GateError, "required job changes"):
            self.verify()


if __name__ == "__main__":
    unittest.main()
