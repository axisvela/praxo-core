import json
import os
import unittest
from unittest.mock import patch

from scripts.ci import ci_changes, sync_ci_routing
from scripts.ci.test_ci_changes import classify, selected_jobs, workflow_triggered
from scripts.ci.test_ci_execution import runner_counts, workflow


class ReleaseRoutingTests(unittest.TestCase):
    def test_proposal_only_catalog_and_spec_readme_skip_runtime_fanout(self):
        base_catalog = {
            "schema": 1,
            "versions": {
                "0.2.0": {"status": "supported", "vectors": "vectors-0.2.0"},
                "0.3.0": {"status": "active", "vectors": "vectors"},
            },
        }
        after_catalog = json.loads(json.dumps(base_catalog))
        after_catalog["versions"]["0.4.0"] = {"status": "proposed", "proposal": "proposals/0.4.0/README.md"}
        raw_before, raw_after = json.dumps(base_catalog), json.dumps(after_catalog)
        env = {"EVENT_NAME": "pull_request", "PR_BASE_SHA": "base", "HEAD_SHA": "head"}

        def git_show(cmd, **_kwargs):
            return raw_before if cmd[2].startswith("base:") else raw_after

        with patch.dict(os.environ, env):
            with patch.object(ci_changes.subprocess, "check_output", side_effect=git_show):
                for files in (["spec/contract-versions.json"], ["spec/README.md"], ["spec/contract-versions.json", "spec/README.md"]):
                    with self.subTest(files=files):
                        values = classify(files, "ci-lua.yml")
                        self.assertEqual(values["full"], "false")
                        self.assertEqual(values["core"], "false")
                        self.assertEqual(values["docs"], "true")
                        self.assertEqual(json.loads(values["languages"]), [])
                        for workflow_name in ("ci-lua.yml", "ci-rust.yml", "ci-java.yml", "ci-core.yml"):
                            self.assertEqual(selected_jobs(files, workflow_name), set(), workflow_name)
                        self.assertTrue(workflow_triggered(files, "docs.yml"))

    def test_catalog_non_proposal_or_unverifiable_edits_keep_full_fanout(self):
        base_catalog = {
            "schema": 1,
            "versions": {"0.3.0": {"status": "active", "vectors": "vectors"}},
        }
        after_catalog = {"schema": 1, "versions": {"0.3.0": {"status": "active", "vectors": "vectors-0.3.0"}}}
        env = {"EVENT_NAME": "pull_request", "PR_BASE_SHA": "base", "HEAD_SHA": "head"}
        with patch.dict(os.environ, env):
            with patch.object(ci_changes.subprocess, "check_output", side_effect=[
                json.dumps(base_catalog), json.dumps(after_catalog),
            ]):
                self.assertEqual(classify(["spec/contract-versions.json"])["full"], "true")
            with patch.object(ci_changes.subprocess, "check_output", side_effect=OSError("git unavailable")):
                self.assertEqual(classify(["spec/contract-versions.json"])["full"], "true")

    def test_generated_filter_only_edits_skip_runtime_jobs(self):
        before = """name: ci-java
on:
  push:
    paths: ["spec/**", "pkg/**"]
permissions:
  contents: read
concurrency:
  group: java
  cancel-in-progress: true
jobs:
  changes:
    runs-on: ubuntu-latest
    steps:
      - run: python -m scripts.ci.ci_changes
  java:
    needs: changes
    if: needs.changes.outputs.full == 'true'
    runs-on: ubuntu-latest
    steps:
      - run: java Conformance
"""
        after = before.replace('["spec/**", "pkg/**"]', '["spec/**"]')
        name = ".github/workflows/ci-java.yml"
        with patch.dict(os.environ, {"PR_BASE_SHA": "base", "PUSH_BEFORE": "base", "HEAD_SHA": "head"}):
            with patch.object(ci_changes.subprocess, "check_output", side_effect=[before, after]):
                self.assertEqual(classify([name], "ci-java.yml")["full"], "false")
            with patch.object(ci_changes.subprocess, "check_output", side_effect=[before, after]):
                self.assertEqual(classify([name], "ci-java.yml", "push")["full"], "false")
            with patch.object(ci_changes.subprocess, "check_output", side_effect=[before, after]):
                values = classify([name, "language/java/src/main/java/Agent.java"], "ci-java.yml")
                self.assertEqual(values["full"], "false")
                self.assertIn("java", json.loads(values["languages"]))
            for changed in (after.replace("java Conformance", "java NewConformance"),
                            after.replace("runs-on: ubuntu-latest", "runs-on: windows-latest"),
                            after.replace("contents: read", "contents: write")):
                with patch.object(ci_changes.subprocess, "check_output", side_effect=[before, changed]):
                    self.assertEqual(classify([name], "ci-java.yml")["full"], "true")
            with patch.object(ci_changes.subprocess, "check_output", side_effect=[before, after]):
                self.assertEqual(classify([name, "spec/wire/errors.json"], "ci-java.yml")["full"], "true")
            with patch.object(ci_changes.subprocess, "check_output", side_effect=OSError("missing revision")):
                self.assertEqual(classify([name], "ci-java.yml")["full"], "true")

    def test_release_bindings_are_metadata_without_runtime_fanout(self):
        files = ["spec/implementation-bindings.json"]
        values = classify(files)
        self.assertEqual(values["full"], "false")
        self.assertEqual(values["languages"], "[]")
        self.assertEqual(values["docs"], "true")
        for event in ("push", "pull_request"):
            self.assertTrue(workflow_triggered(files, "docs.yml", event))
            self.assertFalse(workflow_triggered(files, "ocaml-package.yml", event))
            for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                self.assertEqual(selected_jobs(files, path.name, event), set(), path.name)
                if path.name != "ci.yml" or event != "push":
                    self.assertFalse(workflow_triggered(files, path.name, event), path.name)

    def test_single_sdk_release_keeps_only_host_dependencies(self):
        for source, owner, expected in (
            ("language/java/pom.xml", "ci-java.yml", {"java", "kotlin", "scala", "groovy", "clojure"}),
            ("language/csharp/Praxo.Core/Praxo.Core.csproj", "ci-dotnet.yml", {"csharp", "powershell", "fsharp"}),
        ):
            files = [source, "spec/languages.md", "spec/implementation-bindings.json",
                     "language/registry-metadata.json", "scripts/discovery/sync_language_registry_docs.py"]
            for event in ("push", "pull_request"):
                with self.subTest(source=source, event=event):
                    values = classify(files, event=event)
                    self.assertEqual(values["full"], "false")
                    self.assertEqual(set(json.loads(values["languages"])), expected)
                    self.assertTrue(selected_jobs(files, owner, event))
                    for name in ("ci-core.yml", "ci-rust.yml", "ci-python.yml", "ci-php.yml",
                                 "ci-native.yml", "ci-optional.yml", "ci-optional2.yml", "ci-labs.yml",
                                 "ocaml-package.yml"):
                        self.assertFalse(workflow_triggered(files, name, event), name)
                    for contract in ("spec/wire/errors.json", "spec/contract-versions.json", "spec/SPEC_VERSION"):
                        self.assertEqual(classify(files + [contract])["full"], "true")
                    self.assertLess(sum(runner_counts(files, event).values()), 25)

    def test_go_changes_do_not_start_unrelated_sdk_filter_jobs(self):
        for file in ("language/go/pkg/agent/agent.go", "language/go/internal/spec/parity_test.go", "language/go/adapters/otel/sink.go",
                     "language/go/cmd/praxo-bridge/main.go", "language/go/go.mod", "language/go/go.sum", "language/go/VERSION"):
            for event in ("push", "pull_request"):
                for name in ("ci-java.yml", "ci-dotnet.yml", "ci-rust.yml", "ci-python.yml",
                             "ci-native.yml", "ci-optional.yml", "ci-optional2.yml", "ci-php.yml"):
                    with self.subTest(file=file, workflow=name, event=event):
                        self.assertFalse(workflow_triggered([file], name, event))

    def test_binding_changes_keep_fail_closed_metadata_checks(self):
        steps = workflow("docs.yml")["jobs"]["build"]["steps"]
        commands = [step.get("run", "") for step in steps]
        for module in ("check_contract_versions", "check_implementation_bindings", "check_contract_isolation"):
            self.assertIn("python -m scripts.checks." + module, commands)
        for test_module in ("test_implementation_bindings", "test_contract_isolation"):
            self.assertTrue(any("scripts.checks." + test_module in command for command in commands), test_module)

    def test_ocaml_packaging_keeps_runtime_and_contract_dependencies(self):
        for event in ("push", "pull_request"):
            for file in ("spec/vectors/toolcall.json", "spec/contract-versions.json",
                         "language/ocaml/src/praxo_core.ml",
                         "scripts/languages/ocaml/ocaml_package_contract05.py"):
                self.assertTrue(workflow_triggered([file], "ocaml-package.yml", event), file)
            for file in ("spec/release-records/future.md", "language/ocaml/llms.txt"):
                self.assertFalse(workflow_triggered([file], "ocaml-package.yml", event), file)

    def test_csharp_release_publishes_only_its_validated_core_package(self):
        config = workflow("release-csharp.yml")
        self.assertEqual(config["concurrency"], {"group": "csharp-release", "cancel-in-progress": False})
        steps = config["jobs"]["publish"]["steps"]
        commands = "\n".join(step.get("run", "") for step in steps)
        self.assertNotIn("Praxo.Core.Kelivela.csproj", commands)
        self.assertNotIn("dotnet nuget push dist/*.nupkg", commands)
        self.assertIn('dotnet nuget push "dist/Praxo.Core.${version}.nupkg"', commands)
        self.assertIn("scripts.release.csharp_artifact_consumer", commands)
        self.assertIn("--expected-version", commands)
        self.assertLess(commands.index("scripts.release.csharp_artifact_consumer"), commands.index("dotnet nuget push"))


if __name__ == "__main__":
    unittest.main()
