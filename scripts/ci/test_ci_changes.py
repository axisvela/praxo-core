import contextlib
import io
import json
import os
import re
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from scripts.ci import ci_changes
from scripts.ci import sync_ci_routing


ROOT = Path(__file__).resolve().parents[2]


def classify(files, workflow="ci.yml", event="pull_request"):
    env = dict(os.environ)
    for key in ("EVENT_NAME", "REF_TYPE", "WORKFLOW_FILE"):
        env.pop(key, None)
    env.pop("GITHUB_OUTPUT", None)
    env["EVENT_NAME"] = event
    env["WORKFLOW_FILE"] = ".github/workflows/" + workflow
    env["CI_CHANGED_FILES"] = "\n".join(files)
    output = io.StringIO()
    with patch.dict(os.environ, env, clear=True), contextlib.redirect_stdout(output):
        if ci_changes.main() != 0:
            raise AssertionError("CI change classification failed")
    values = {}
    for line in output.getvalue().splitlines():
        key, value = line.split("=", 1)
        values[key] = value
    return values


def workflow_triggered(files, workflow, event="pull_request"):
    path = ROOT / ".github/workflows" / workflow
    body = path.read_text(encoding="utf-8")
    if event in {"workflow_dispatch", "schedule"}:
        return f"  {event}:" in body
    block = re.split(r"\n  \w", body.split(f"  {event}:\n", 1)[1], maxsplit=1)[0]
    if "paths:" not in block:
        return True
    if "paths: *docs-paths" in block:
        block = body.split("paths: &docs-paths\n", 1)[1].split("\n  pull_request:", 1)[0]
    paths = re.findall(r'^      - "([^"]+)"$', block, re.M)
    for file in files:
        included = False
        for pattern in paths:
            exclude = pattern.startswith("!")
            pattern = pattern.removeprefix("!")
            expression = re.escape(pattern).replace(r"\*\*/", "(?:.*/)?").replace(r"\*\*", ".*").replace(r"\*", "[^/]*")
            if re.fullmatch(expression, file):
                included = not exclude
        if included:
            return True
    return False


def condition_matches(condition, values):
    if condition == "always()":
        return True
    for term in condition.split(" || "):
        contains = re.fullmatch(r"contains\(fromJSON\(needs.changes.outputs.(\w+)\), '([^']+)'\)", term)
        comparison = re.fullmatch(r"needs.changes.outputs.(\w+) (==|!=) '([^']*)'", term)
        compound = re.fullmatch(
            r"\(needs\.changes\.outputs\.(\w+) == '([^']*)' && needs\.changes\.outputs\.(\w+) != '\[\]'\)", term)
        if contains:
            matched = contains[2] in json.loads(values[contains[1]])
        elif comparison:
            equal = values[comparison[1]] == comparison[3]
            matched = equal if comparison[2] == "==" else not equal
        elif compound:
            matched = values[compound[1]] == compound[2] and json.loads(values[compound[3]]) != []
        else:
            raise AssertionError("Unsupported routing condition: " + term)
        if matched:
            return True
    return False


def selected_jobs(files, workflow, event="pull_request"):
    if not workflow_triggered(files, workflow, event):
        return set()
    path = ROOT / ".github/workflows" / workflow
    body = path.read_text(encoding="utf-8")
    values = classify(files, workflow, event)
    selected = set()
    for name, job in sync_ci_routing.jobs(body):
        if name == "changes":
            continue
        condition = re.search(r"^    if: (.+)$", job, re.M)[1]
        if condition == "always()":
            continue
        if condition_matches(condition, values):
            selected.add(name)
    return selected


class CiChangesTests(unittest.TestCase):
    def test_spec04_native_delegation_vectors_select_declared_core_gates(self):
        files = ["spec/contract-0.4.0/delegation.json"]
        values = classify(files)
        self.assertEqual(values["core"], "true")
        self.assertEqual(values["docs"], "true")
        self.assertEqual(values["full"], "false")
        self.assertEqual(json.loads(values["languages"]),
                         ["clojure", "groovy", "java", "javascript", "kotlin", "python",
                          "scala", "typescript"])
        for event in ("push", "pull_request"):
            self.assertIn("test", selected_jobs(files, "ci-core.yml", event))
            self.assertIn("race", selected_jobs(files, "ci-core.yml", event))
            for workflow in ("ci-python.yml", "ci-typescript.yml", "ci-java.yml"):
                self.assertTrue(workflow_triggered(files, workflow, event))
                self.assertTrue(selected_jobs(files, workflow, event))
            self.assertFalse(workflow_triggered(files, "ci-native.yml", event))

    def test_shared_upgrade_driver_is_scoped_to_consumers(self):
        files = ["scripts/consumers/upgrade_baseline.py"]
        values = classify(files)
        self.assertEqual(values["full"], "false")
        self.assertEqual(values["consumers"], "true")
        selected = set(json.loads(values["languages"]))
        self.assertTrue({"go", "python", "typescript", "java"} <= selected)
        self.assertFalse({"rust", "swift", "c", "php"} & selected)
        self.assertFalse(workflow_triggered(files, "ci-rust.yml"))

    def test_portable_proposal_readme_is_docs_only(self):
        values = classify(["spec/portable-config/README.md"])
        self.assertEqual(values["docs"], "true")
        self.assertEqual(values["full"], "false")
        self.assertEqual(json.loads(values["languages"]), [])

    def test_classifier_cli_matches_in_process_routing(self):
        env = dict(os.environ, EVENT_NAME="pull_request", REF_TYPE="branch",
                   WORKFLOW_FILE=".github/workflows/ci.yml",
                   CI_CHANGED_FILES="language/java/pom.xml\nspec/implementation-bindings.json")
        env.pop("GITHUB_OUTPUT", None)
        result = subprocess.run([sys.executable, "-m", "scripts.ci.ci_changes"],
                                cwd=ROOT, env=env, text=True, capture_output=True,
                                check=True, timeout=30)
        self.assertEqual(dict(line.split("=", 1) for line in result.stdout.splitlines()),
                         classify(env["CI_CHANGED_FILES"].splitlines()))

    def test_language_change_does_not_run_core(self):
        values = classify(["language/python/praxo/agent.py"])
        self.assertEqual(values["core"], "false")
        self.assertEqual(json.loads(values["languages"]), ["python"])

    def test_core_go_change_runs_core(self):
        values = classify(["language/go/pkg/agent/agent.go"])
        self.assertEqual(values["core"], "true")
        self.assertEqual(json.loads(values["languages"]), [])

    def test_example_go_change_does_not_run_core(self):
        values = classify(["language/go/examples/embedded-service/main.go"])
        self.assertEqual(values["examples"], "true")
        self.assertEqual(values["core"], "false")

    def test_consumer_change_does_not_run_core(self):
        values = classify(["language/python/examples/consumer/starter.py"])
        self.assertEqual(values["consumers"], "false")
        self.assertEqual(values["core"], "false")
        self.assertEqual(json.loads(values["languages"]), ["python"])

    def test_go_consumer_change_does_not_run_core(self):
        values = classify(["language/go/examples/consumer-go/main.go"])
        self.assertEqual(values["consumers"], "true")
        self.assertEqual(values["core"], "false")

    def test_spec_change_runs_full_matrix(self):
        values = classify(["spec/vectors/agent.json"])
        self.assertEqual(values["full"], "true")
        self.assertEqual(values["core"], "true")

    def test_spec_release_records_are_docs_only(self):
        for file in ("spec/release-records/nested/future.md",):
            with self.subTest(file=file):
                values = classify([file])
                self.assertEqual(values["docs"], "true")
                for key in ("full", "core", "examples", "consumers", "adapters", "labs", "release_powershell"):
                    self.assertEqual(values[key], "false", key)
                for key in ("languages", "applications", "tutorials", "example_languages",
                            "compatibility_languages", "behavior_languages"):
                    self.assertEqual(values[key], "[]", key)
                for event in ("push", "pull_request"):
                    self.assertTrue(workflow_triggered([file], "docs.yml", event))
                    for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                        with self.subTest(event=event, workflow=path.name):
                            self.assertEqual(selected_jobs([file], path.name, event), set())
                            if path.name != "ci.yml" or event != "push":
                                self.assertFalse(workflow_triggered([file], path.name, event))

    def test_portable_config_fixtures_run_declared_loader_gates(self):
        files = ["spec/portable-config/v1.schema.json"]
        values = classify(files, "ci-core.yml")
        self.assertEqual(values["docs"], "true")
        self.assertEqual(values["full"], "false")
        self.assertEqual(values["core"], "false")
        self.assertEqual(json.loads(values["languages"]),
                         ["c", "clojure", "cobol", "cpp", "d", "delphi", "fortran", "go",
                          "groovy", "java", "javascript", "kotlin", "nim", "objc", "ocaml",
                          "opencl", "python", "scala", "swift", "typescript", "v", "zig"])
        self.assertIn("cpp-conformance", selected_jobs(
            ["spec/portable-config/v1.schema.json"], "ci-native.yml", "pull_request"))
        for event in ("push", "pull_request"):
            with self.subTest(event=event):
                self.assertIn("test", selected_jobs(files, "ci-core.yml", event))
                self.assertTrue(selected_jobs(files, "ci-python.yml", event))
                self.assertTrue(selected_jobs(files, "ci-typescript.yml", event))
                self.assertIn("nim-conformance", selected_jobs(files, "ci-optional2.yml", event))
                self.assertIn("d-conformance", selected_jobs(files, "ci-optional2.yml", event))
                self.assertIn("v-conformance", selected_jobs(files, "ci-optional2.yml", event))
                self.assertIn("ocaml-conformance", selected_jobs(files, "ci-optional2.yml", event))
                self.assertIn("zig-conformance", selected_jobs(files, "ci-optional2.yml", event))
                self.assertIn("objc-conformance", selected_jobs(files, "ci-optional2.yml", event))
                self.assertIn("swift-conformance", selected_jobs(files, "ci-swift.yml", event))
                self.assertIn("delphi-conformance", selected_jobs(files, "ci-delphi.yml", event))
                self.assertIn("java-conformance", selected_jobs(files, "ci-java.yml", event))

    def test_spec_execution_contract_runs_full_matrix(self):
        for file in ("spec/execution/requirements.md", "spec/execution/errors.json",
                     "spec/execution/error-vectors.json"):
            with self.subTest(file=file):
                values = classify([file])
                self.assertEqual(values["full"], "true")
                self.assertEqual(values["core"], "true")

    def test_spec_proposals_do_not_mask_active_contract_changes(self):
        proposals = ("spec/execution/requirements.md", "spec/execution/error-vectors.json")
        for proposal in proposals:
            for active in ("spec/wire.md", "spec/vectors/agent.json"):
                for files in ([proposal, active], [active, proposal]):
                    with self.subTest(proposal=proposal, files=files):
                        self.assertEqual(classify(files), classify([active]))
                        self.assertEqual(classify(files)["full"], "true")
                for event in ("push", "pull_request"):
                    for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                        with self.subTest(proposal=proposal, active=active, event=event, workflow=path.name):
                            self.assertEqual(selected_jobs([proposal, active], path.name, event),
                                             selected_jobs([active], path.name, event))

    def test_readme_and_docs_do_not_run_test_workflows(self):
        for file in ("README.md", "docs/getting-started/index.md"):
            for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                with self.subTest(file=file, workflow=path.name):
                    self.assertEqual(selected_jobs([file], path.name), set())

    def test_php_source_selects_php_gates_not_sibling_sdks(self):
        files = ["language/php/src/Agent.php"]
        selected = selected_jobs(files, "ci-php.yml")
        self.assertIn("php-conformance", selected)
        self.assertIn("current-php-consumer", selected)
        self.assertNotIn("ruby-conformance", selected)
        self.assertNotIn("elixir-conformance", selected)
        self.assertEqual(selected_jobs(files, "ci-java.yml"), set())
        self.assertEqual(selected_jobs(files, "ci-applications.yml"), set())
        self.assertEqual(selected_jobs(files, "ci-tutorials.yml"), set())
        self.assertEqual(selected_jobs(files, "ci-labs.yml"), set())
        self.assertEqual(selected_jobs(files, "ci-examples.yml"), set())

    def test_swift_source_selects_only_swift_conformance(self):
        files = ["language/swift/Sources/PraxoCore/Lifecycle.swift"]
        for event in ("push", "pull_request"):
            with self.subTest(event=event):
                self.assertEqual(
                    selected_jobs(files, "ci-swift.yml", event),
                    {"swift-conformance"},
                )
                self.assertEqual(selected_jobs(files, "ci-optional.yml", event), set())

    def test_julia_package_inputs_select_only_julia_runtime_gate(self):
        for name in ("build_julia_package.py", "test_julia_package.py", "verify_consumer.jl"):
            files = ["scripts/languages/julia/" + name]
            with self.subTest(name=name):
                self.assertEqual(classify(files)["languages"], '["julia"]')
                self.assertEqual(classify(files)["full"], "false")
                self.assertEqual(selected_jobs(files, "ci-optional.yml"), {"julia-conformance"})
                for workflow in ("ci-applications.yml", "ci-tutorial-julia.yml", "ci-examples-julia.yml", "ci-php.yml"):
                    self.assertEqual(selected_jobs(files, workflow), set(), workflow)

    def test_ruby_package_inputs_select_only_ruby_runtime_gate(self):
        for name in ("build_ruby_package.py", "test_ruby_package.py"):
            files = ["scripts/languages/ruby/" + name]
            with self.subTest(name=name):
                self.assertEqual(classify(files)["languages"], '["ruby"]')
                self.assertEqual(classify(files)["full"], "false")
                self.assertEqual(selected_jobs(files, "ci-ruby.yml"),
                                 {"ruby-conformance", "current-ruby-consumer"})
                for workflow in ("ci-applications.yml", "ci-tutorials.yml", "ci-examples.yml", "ci-php.yml"):
                    self.assertEqual(selected_jobs(files, workflow), set(), workflow)

    def test_remaining_split_builder_inputs_select_their_language(self):
        for language in ("lua", "swift", "v", "nim", "d"):
            files = [f"scripts/languages/{language}/build_{language}_package.py"]
            with self.subTest(language=language):
                self.assertEqual(classify(files)["languages"], json.dumps([language]).replace(" ", ""))
                self.assertEqual(classify(files)["full"], "false")

    def test_php_consumer_pin_does_not_fan_out_to_apps_tutorials_labs_or_examples(self):
        files = ["language/php/examples/consumer/composer.json"]
        self.assertEqual(classify(files)["languages"], '["php"]')
        self.assertEqual(classify(files)["applications"], "[]")
        self.assertEqual(classify(files)["tutorials"], "[]")
        self.assertEqual(classify(files)["example_languages"], "[]")
        self.assertEqual(classify(files)["labs"], "false")
        self.assertIn("current-php-consumer", selected_jobs(files, "ci-php.yml"))
        for workflow in ("ci-applications.yml", "ci-tutorials.yml", "ci-labs.yml", "ci-examples.yml"):
            self.assertEqual(selected_jobs(files, workflow), set(), workflow)

    def test_tutorial_and_example_changes_select_only_their_own_targets(self):
        tutorial = ["language/php/Tutorial/api-orchestration/app.php"]
        self.assertEqual(classify(tutorial)["tutorials"], '["php"]')
        tutorials = selected_jobs(tutorial, "ci-tutorial-php.yml")
        self.assertTrue(any(name.startswith("php-") for name in tutorials))
        self.assertEqual(selected_jobs(tutorial, "ci-tutorial-java.yml"), set())
        self.assertEqual(selected_jobs(tutorial, "ci-tutorial-python.yml"), set())
        self.assertEqual(selected_jobs(tutorial, "ci-tutorials.yml"), {"scenario-catalog"})
        self.assertEqual(selected_jobs(tutorial, "ci-applications.yml"), set())
        self.assertEqual(selected_jobs(tutorial, "ci-labs.yml"), set())
        example = ["language/python/examples/structured-output/app.py"]
        self.assertEqual(classify(example)["example_languages"], '["python"]')
        examples = selected_jobs(example, "ci-examples.yml")
        self.assertTrue(examples)
        self.assertEqual(selected_jobs(example, "ci-tutorials.yml"), set())
        self.assertEqual(selected_jobs(example, "ci-labs.yml"), set())

    def test_java_application_does_not_run_sdk_or_consumers(self):
        files = ["language/java/application/src/main/java/App.java"]
        self.assertEqual(selected_jobs(files, "ci-applications.yml"),
                         {"java-ai-commerce", "java-service-desk"})
        for workflow in ("ci.yml", "ci-java.yml", "ci-examples.yml", "ci-tutorials.yml"):
            self.assertEqual(selected_jobs(files, workflow), set())

    def test_service_desk_consumer_scripts_select_their_language(self):
        for language, filename, job in (
            ("java", "scripts/consumers/java/service_desk/README.md", "current-java-consumer"),
            ("python", "scripts/consumers/python/service_desk/service_desk.py", "current-python-consumer"),
            ("ruby", "scripts/consumers/ruby/service_desk/service_desk.rb", "current-ruby-consumer"),
        ):
            files = [filename]
            with self.subTest(language=language):
                self.assertIn(language, json.loads(classify(files)["languages"]))
                self.assertIn(job, selected_jobs(files, f"ci-{language}.yml"))

    def test_scenario_application_jobs_are_language_scoped(self):
        ruby = ["language/ruby/application/service-desk/run-tests.rb"]
        self.assertEqual(selected_jobs(ruby, "ci-applications.yml"),
                         {"ruby-ai-commerce", "ruby-service-desk"})
        python = ["language/python/application/django-service-desk/manage.py"]
        self.assertEqual(selected_jobs(python, "ci-applications.yml"), {"python-django-service-desk"})
        typescript = ["language/typescript/application/storefront/app/page.tsx"]
        self.assertEqual(selected_jobs(typescript, "ci-applications.yml"), {"typescript-storefront"})
        csharp = ["language/csharp/application/industrial-maintenance/Program.cs"]
        self.assertEqual(selected_jobs(csharp, "ci-applications.yml"), {"csharp-industrial-maintenance"})
        r = ["language/r/application/app.R"]
        self.assertEqual(selected_jobs(r, "ci-applications.yml"), {"r-demand-pricing"})
        for workflow in ("ci.yml", "ci-python.yml", "ci-ruby.yml", "ci-typescript.yml",
                         "ci-dotnet.yml", "ci-tutorial-r.yml"):
            self.assertEqual(selected_jobs(python + ruby + typescript + csharp + r, workflow), set())

    def test_workflow_change_is_local_not_global_full(self):
        files = [".github/workflows/ci-java.yml"]
        self.assertIn("java-conformance", selected_jobs(files, "ci-java.yml"))
        for workflow in ("ci.yml", "ci-php.yml", "ci-tutorials.yml", "ci-applications.yml"):
            self.assertEqual(selected_jobs(files, workflow), set())
        self.assertEqual(classify([".github/workflows/php-release.yml"])["full"], "false")

    def test_shared_spec_and_manual_dispatch_keep_every_gate(self):
        targeted = {"ci-tutorials.yml", "ci-examples.yml", "ci-applications.yml"}
        targeted.update(path.name for path in sync_ci_routing.WORKFLOWS.glob("ci-tutorial-*.yml"))
        targeted.update(path.name for path in sync_ci_routing.WORKFLOWS.glob("ci-examples-*.yml"))
        for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
            body = path.read_text(encoding="utf-8")
            expected = {name for name, job in sync_ci_routing.jobs(body)
                        if name != "changes" and not re.search(r"^    if: always\(\)$", job, re.M)}
            with self.subTest(workflow=path.name):
                spec = set() if path.name in targeted else expected
                self.assertEqual(selected_jobs(["spec/vectors/agent.json"], path.name), spec)
                self.assertEqual(selected_jobs([], path.name, "workflow_dispatch"), expected)

    def test_shared_runtime_dependencies(self):
        cases = [
            ("language/c/src/agent.c", "ci-optional2.yml", "objc-conformance"),
            ("language/csharp/Praxo.Core/Agent.cs", "ci-examples-powershell.yml", "powershell-examples"),
            ("language/java/src/main/java/Agent.java", "ci-java.yml", "kotlin-sample"),
            ("language/matlab-octave-core/agent.m", "ci-optional2.yml", "octave-conformance"),
            ("language/dart/lib/agent.dart", "ci-examples-dart.yml", "dart-examples"),
            ("language/go/pkg/agent/agent.go", "ci-adapters.yml", "adapters"),
            ("language/go/pkg/agent/agent.go", "ci-bridge.yml", "bridge"),
            ("language/go/pkg/agent/agent.go", "ci-core.yml", "race"),
        ]
        for file, workflow, job in cases:
            with self.subTest(file=file, workflow=workflow):
                self.assertIn(job, selected_jobs([file], workflow))
        self.assertIn("c-android-conformance", selected_jobs(["language/c/src/agent.c"], "ci-native.yml"))

    def test_sandbox_candidate_has_precise_adapter_ownership(self):
        for file in ("scripts/consumers/go/test_go_sandbox_candidate.py",
                     "language/go/tests/sandbox-consumer/go.mod", "language/go/tests/sandbox-consumer/sandbox_test.go",
                     "language/go/tests/governance-consumer/go.mod", "language/go/tests/governance-consumer/governance_test.go"):
            with self.subTest(file=file):
                values = classify([file])
                self.assertEqual(values["adapters"], "true")
                for key in ("full", "core", "examples", "consumers", "labs"):
                    self.assertEqual(values[key], "false", key)
                self.assertEqual(values["languages"], "[]")
                self.assertEqual(values["applications"], "[]")
                for event in ("push", "pull_request"):
                    self.assertEqual(selected_jobs([file], "ci-adapters.yml", event), {"adapters"})
                    for workflow in ("ci-core.yml", "ci-java.yml", "ci-python.yml", "ci-rust.yml",
                                     "ci-php.yml", "ci-applications.yml", "ci-examples.yml", "ci-labs.yml"):
                        self.assertEqual(selected_jobs([file], workflow, event), set(), workflow)

    def test_sandbox_candidate_keeps_adapter_and_core_dependencies(self):
        for file in ("language/go/adapters/workspace/profile/profile.go", "language/go/adapters/kelivela/session.go",
                     "language/go/adapters/workspace/go.mod", "language/go/adapters/kelivela/go.sum",
                     "language/go/pkg/agent/agent.go", "language/go/internal/spec/privacy_test.go", "language/go/go.mod", "language/go/go.sum"):
            for event in ("push", "pull_request"):
                with self.subTest(file=file, event=event):
                    self.assertIn("adapters", selected_jobs([file], "ci-adapters.yml", event))
                    self.assertEqual(classify([file])["languages"], "[]")
                    for workflow in ("ci-java.yml", "ci-python.yml", "ci-rust.yml", "ci-php.yml"):
                        self.assertEqual(selected_jobs([file], workflow, event), set(), workflow)

    def test_generated_workflows_are_current_and_fail_closed(self):
        for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
            body = path.read_text(encoding="utf-8")
            with self.subTest(workflow=path.name):
                self.assertEqual(sync_ci_routing.render(path), body)
                self.assertIn("github.event_name == 'push'", body.split("cancel-in-progress:")[1].splitlines()[0])
                for name, job in sync_ci_routing.jobs(body):
                    if name == "changes" or re.search(r"^    if: always\(\)$", job, re.M):
                        continue
                    self.assertIn("    needs: changes\n", job)
                    self.assertIn("needs.changes.outputs.full == 'true'", job.splitlines()[1])

    def test_push_diff_does_not_use_merge_base(self):
        with patch.dict(os.environ, {"EVENT_NAME": "push"}), patch.object(ci_changes.subprocess, "check_output", return_value="file\0") as run:
            self.assertEqual(ci_changes.git_diff("before", "after"), ["file"])
            self.assertEqual(run.call_args.args[0], ["git", "diff", "--name-only", "--no-renames", "-z", "before", "after"])

    def test_pull_request_diff_uses_merge_base(self):
        with patch.dict(os.environ, {"EVENT_NAME": "pull_request"}), patch.object(ci_changes.subprocess, "check_output", return_value="") as run:
            ci_changes.git_diff("base", "head")
            self.assertEqual(run.call_args.args[0], ["git", "diff", "--name-only", "--no-renames", "-z", "base...head"])

    def test_script_and_scheduled_changes_remain_full(self):
        self.assertEqual(classify(["scripts/check_contract.py"])["full"], "true")
        self.assertEqual(classify([], event="schedule")["full"], "true")

    def test_labs_run_for_lab_or_core_changes_not_every_sdk_source_change(self):
        self.assertIn("behavior-lab", selected_jobs(["scripts/labs/test_behavior_lab.py"], "ci-labs.yml"))
        self.assertIn("compatibility-lab", selected_jobs(["scripts/labs/test_compatibility_lab.py"], "ci-labs.yml"))
        self.assertIn("behavior-lab", selected_jobs(["language/go/pkg/agent/agent.go"], "ci-labs.yml"))
        self.assertEqual(selected_jobs(["language/php/src/Agent.php"], "ci-labs.yml"), set())
        self.assertEqual(selected_jobs(["language/python/praxo/agent.py"], "ci-labs.yml"), set())

    def test_docs_and_mirror_concurrency_keep_writes_serialized(self):
        workflows = ROOT / ".github/workflows"
        docs = (workflows / "docs.yml").read_text(encoding="utf-8")
        self.assertNotIn("paths:", docs.split("  push:\n", 1)[1].split("  pull_request:", 1)[0])
        self.assertIn('      - "docs/**"', docs.split("  pull_request:\n", 1)[1])
        for name in ("docs.yml", "language-mirrors.yml"):
            body = (workflows / name).read_text(encoding="utf-8")
            concurrency = body.split("concurrency:\n", 1)[1].split("\njobs:", 1)[0]
            self.assertIn("github.event.pull_request.number", concurrency)
            self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' }}", concurrency)

    def test_shared_action_and_dotnet_configuration_dependencies(self):
        self.assertEqual(classify([".github/actions/setup/action.yml"])["full"], "true")
        self.assertIn("powershell-examples", selected_jobs(["global.json"], "ci-examples-powershell.yml"))

    def test_generator_preserves_execution_and_rejects_hidden_job_dependencies(self):
        execution = """    runs-on: ${{ matrix.os }}
    timeout-minutes: 15
    strategy:
      matrix:
        os: [ubuntu-latest, windows-latest]
    steps:
      - uses: actions/checkout@v4
      - run: php language/php/tests/run.php
      - uses: actions/upload-artifact@v4
        if: always()
"""
        workflow = Mock(name="workflow")
        workflow.name = "ci-fixture.yml"
        workflow.read_text.return_value = "name: fixture\non:\n  workflow_dispatch:\njobs:\n  php:\n" + execution
        rendered = sync_ci_routing.render(workflow)
        self.assertIn(execution, rendered)
        self.assertIn("    needs: changes\n", rendered)
        workflow.read_text.return_value = workflow.read_text.return_value.replace("  php:\n", "  php:\n    needs: build\n")
        with self.assertRaisesRegex(ValueError, "preserve custom job dependencies"):
            sync_ci_routing.render(workflow)

    def test_scoped_docs_scripts_skip_runtime_workflows_but_run_docs(self):
        files = [
            "scripts/discovery/docs_hooks.py",
            "scripts/checks/check_registry_state.py",
            "scripts/release/release_manifest.py",
            "scripts/execution/execution_correctness.py",
            "scripts/validation/test_docs_content.py",
            "scripts/validation/test_docs_maintenance.py",
        ]
        for file in files:
            values = classify([file])
            with self.subTest(file=file):
                self.assertEqual(values["full"], "false")
                self.assertEqual(values["core"], "false")
                self.assertEqual(values["docs"], "true")
                self.assertEqual(json.loads(values["languages"]), [])
                for event in ("push", "pull_request"):
                    self.assertTrue(workflow_triggered([file], "docs.yml", event))
                    for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                        if path.name == "ci.yml" and event == "push":
                            self.assertTrue(workflow_triggered([file], path.name, event))
                            self.assertEqual(selected_jobs([file], path.name, event), set())
                        else:
                            self.assertFalse(workflow_triggered([file], path.name, event), path.name)

    def test_routing_script_changes_do_not_launch_runtime_portfolios(self):
        for file in ("scripts/ci/ci_changes.py", "scripts/ci/sync_ci_routing.py",
                     "scripts/ci/test_ci_changes.py", "scripts/ci/test_ci_execution.py"):
            values = classify([file])
            with self.subTest(file=file):
                self.assertEqual(values["full"], "false")
                self.assertEqual(values["languages"], "[]")
                self.assertTrue(workflow_triggered([file], "ci.yml"))
                for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                    if path.name != "ci.yml":
                        self.assertFalse(workflow_triggered([file], path.name), path.name)

    def test_discovery_metadata_and_generated_entries_do_not_select_sdks(self):
        files = ["language/discovery.json", "language/registry-metadata.json", "spec/languages.md",
                 "language/php/README.md", "language/java/REGISTRY.md",
                 "language/python/llms.txt", "language/csharp/llms.md", "language/perl/README.pod"]
        for file in files:
            values = classify([file])
            with self.subTest(file=file):
                self.assertEqual(values["docs"], "true")
                self.assertEqual(values["full"], "false")
                self.assertEqual(json.loads(values["languages"]), [])
                self.assertEqual(json.loads(values["applications"]), [])
                self.assertTrue(workflow_triggered([file], "docs.yml"))
                self.assertTrue(workflow_triggered([file], "language-mirrors.yml"))
                for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                    self.assertFalse(workflow_triggered([file], path.name), path.name)

    def test_tutorial_workflows_are_language_scoped(self):
        paths = sorted(sync_ci_routing.WORKFLOWS.glob("ci-tutorial-*.yml"))
        self.assertGreaterEqual(len(paths), 20)
        for path in paths:
            language = path.name.removeprefix("ci-tutorial-").removesuffix(".yml")
            with self.subTest(workflow=path.name):
                self.assertTrue(selected_jobs([f"language/{language}/Tutorial/demo/app"], path.name))
                for other in ("php", "python", "java", "go", "rust"):
                    if other != language:
                        self.assertEqual(
                            selected_jobs([f"language/{other}/Tutorial/demo/app"], path.name), set())

    def test_mixed_metadata_and_source_changes_keep_runtime_gates(self):
        files = ["scripts/discovery/docs_hooks.py", "language/php/README.md", "language/php/src/Agent.php"]
        self.assertEqual(classify(files)["full"], "false")
        self.assertIn("php-conformance", selected_jobs(files, "ci-php.yml"))
        self.assertEqual(selected_jobs(files, "ci-applications.yml"), set())
        self.assertNotIn("ruby-conformance", selected_jobs(files, "ci-php.yml"))
        self.assertIn("csharp-conformance", selected_jobs([
            "language/discovery.json", "language/csharp/Praxo.Core/Praxo.Core.csproj"], "ci-dotnet.yml"))

    def test_unknown_scripts_keep_conservative_full_fanout(self):
        files = ["scripts/new_shared_check.py", "scripts/discovery/registry_discovery.py"]
        self.assertEqual(classify(files)["full"], "true")
        for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
            if path.name in {"ci-applications.yml", "ci-examples.yml", "ci-tutorials.yml"} or path.name.startswith("ci-tutorial-") or path.name.startswith("ci-examples-"):
                continue
            with self.subTest(workflow=path.name):
                self.assertEqual(selected_jobs(files, path.name), selected_jobs([], path.name, "workflow_dispatch"))

    def test_docs_and_mirror_discovery_gates_and_inputs(self):
        inputs = ["scripts/discovery/registry_catalog.py", "scripts/discovery/registry_discovery.py",
                  "scripts/discovery/repository_discovery.py", "scripts/discovery/sync_language_registry_docs.py",
                  "scripts/discovery/mirror_readme.py", "scripts/discovery/test_discovery.py",
                  "language/discovery.json", "language/registry-metadata.json"]
        for workflow in ("docs.yml", "language-mirrors.yml"):
            body = (sync_ci_routing.WORKFLOWS / workflow).read_text(encoding="utf-8")
            self.assertIn("python -m scripts.discovery.repository_discovery --check", body)
            for event in ("push", "pull_request"):
                for file in inputs:
                    with self.subTest(workflow=workflow, event=event, file=file):
                        self.assertTrue(workflow_triggered([file], workflow, event))
        docs = (sync_ci_routing.WORKFLOWS / "docs.yml").read_text(encoding="utf-8")
        self.assertIn("python -m scripts.discovery.test_discovery -v", docs)
        self.assertIn("python -m scripts.discovery.sync_language_registry_docs --check", docs)
        for file in ("language/csharp/Praxo.Core/Praxo.Core.csproj", "language/erlang/src/praxo_core.app.src",
                     "language/ruby/praxo-core.gemspec", "language/perl/Makefile.PL",
                     "language/powershell/praxo-core-ps/praxo-core-ps.psd1"):
            self.assertTrue(workflow_triggered([file], "docs.yml"), file)

    def test_go_core_keeps_reference_application_and_bridge_gates(self):
        for file in ("language/go/pkg/agent/agent.go", "language/go/go.mod", "language/go/go.sum"):
            with self.subTest(file=file):
                self.assertIn("go-ai-ops", selected_jobs([file], "ci-applications.yml"))
                self.assertIn("bridge", selected_jobs([file], "ci-bridge.yml"))
                selected = selected_jobs([file], "ci-core.yml")
                self.assertTrue({"lisp-bridge", "tcl-bridge", "prolog-bridge", "test", "race"} <= selected)
                self.assertNotIn("csharp-conformance", selected)
        self.assertIn("bridge", selected_jobs(["bindings/shell/praxo-bridge.sh"], "ci-bridge.yml"))

    def test_dotnet_shared_runtime_and_visual_basic_use_actual_paths(self):
        files = ["language/csharp/Praxo.Core/Agent.cs", "language/csharp/samples/VbSample/Program.vb",
                 "language/csharp/samples/VbSample/VbSample.vbproj", "language/fsharp/examples/Program.fs"]
        for file in files:
            with self.subTest(file=file):
                selected = selected_jobs([file], "ci-dotnet.yml")
                self.assertIn("csharp-conformance", selected)
                self.assertEqual(selected_jobs([file], "ci-bridge.yml"), set())
        portfolio = (sync_ci_routing.WORKFLOWS / "portfolio.yml").read_text(encoding="utf-8")
        self.assertIn("dotnet run --project language/csharp/samples/VbSample", portfolio)
        body = (sync_ci_routing.WORKFLOWS / "ci-dotnet.yml").read_text(encoding="utf-8")
        jobs = dict(sync_ci_routing.jobs(body))
        self.assertIn("dotnet run --project language/csharp/samples/VbSample", jobs["csharp-conformance"])
        self.assertIn("powershell-core", selected_jobs([files[0]], "ci-dotnet.yml"))


if __name__ == "__main__":
    unittest.main()
