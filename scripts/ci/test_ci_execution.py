import contextlib
import io
import itertools
import json
import re
import unittest
from functools import lru_cache
from unittest.mock import patch

import yaml

from scripts.ci import ci_changes
from scripts.ci import check_ci_workflow_coverage as coverage
from scripts.ci import sync_ci_routing
from scripts.ci.test_ci_changes import classify, condition_matches, selected_jobs, workflow_triggered


@lru_cache(maxsize=None)
def workflow(name):
    return yaml.safe_load((sync_ci_routing.WORKFLOWS / name).read_text(encoding="utf-8"))


def active_steps(files, name, job, event="pull_request"):
    values = classify(files, name, event)
    if not condition_matches(workflow(name)["jobs"][job]["if"], values):
        return []
    return [step for step in workflow(name)["jobs"][job]["steps"]
            if "if" not in step or condition_matches(step["if"], values)]


def matrix_size(matrix):
    axes = {key: value for key, value in matrix.items() if key not in {"include", "exclude"}}
    rows = [dict(zip(axes, values)) for values in itertools.product(*axes.values())] if axes else []
    rows = [row for row in rows if not any(all(row.get(key) == value for key, value in exclusion.items())
                                         for exclusion in matrix.get("exclude", []))]
    extras = sum(not any(all(key not in axes or row[key] == value for key, value in inclusion.items())
                         for row in rows) for inclusion in matrix.get("include", []))
    return len(rows) + extras


def runner_counts(files, event="pull_request"):
    result = {}
    for path in sorted(sync_ci_routing.WORKFLOWS.glob("ci*.yml")):
        if not workflow_triggered(files, path.name, event):
            continue
        jobs = workflow(path.name)["jobs"]
        selected = selected_jobs(files, path.name, event)
        count = int("changes" in jobs)
        for name, job in jobs.items():
            if name in selected or job.get("if") == "always()":
                count += matrix_size(job["strategy"]["matrix"]) if "matrix" in job.get("strategy", {}) else 1
        result[path.name] = count
    for name in ("docs.yml", "language-mirrors.yml"):
        if workflow_triggered(files, name, event):
            result[name] = 1 + int(event == "push")
    return result


class CiExecutionTests(unittest.TestCase):
    def test_governance_artifacts_and_config_manifest_route_to_native_consumers(self):
        ts_file = "scripts/consumers/typescript/test_typescript_governance_artifact.py"
        self.assertIn("typescript-conformance", selected_jobs([ts_file], "ci-typescript.yml", "pull_request"))
        ts_steps = active_steps([ts_file], "ci-typescript.yml", "typescript-conformance", "pull_request")
        self.assertTrue(any("test_typescript_governance_artifact" in (s.get("run") or "") for s in ts_steps))
        for name in ("ci-core.yml", "ci-python.yml", "ci-java.yml"):
            self.assertEqual(selected_jobs([ts_file], name, "pull_request"), set(), name)

        java_file = "scripts/consumers/java/test_java_governance_artifact.py"
        self.assertIn("java-conformance", selected_jobs([java_file], "ci-java.yml", "pull_request"))
        java_steps = active_steps([java_file], "ci-java.yml", "java-conformance", "pull_request")
        self.assertTrue(any("test_java_governance_artifact" in (s.get("run") or "") for s in java_steps))
        for name in ("ci-core.yml", "ci-python.yml", "ci-typescript.yml"):
            self.assertEqual(selected_jobs([java_file], name, "pull_request"), set(), name)

        manifest = "spec/contract-0.4.0/config-manifest.json"
        self.assertIn("test", selected_jobs([manifest], "ci-core.yml", "pull_request"))
        self.assertIn("go-candidate-artifact", selected_jobs([manifest], "ci-core.yml", "pull_request"))
        self.assertIn("python-conformance", selected_jobs([manifest], "ci-python.yml", "pull_request"))
        self.assertIn("typescript-conformance", selected_jobs([manifest], "ci-typescript.yml", "pull_request"))
        self.assertIn("java-conformance", selected_jobs([manifest], "ci-java.yml", "pull_request"))
        self.assertEqual(selected_jobs([manifest], "ci-rust.yml", "pull_request"), set())

    def test_candidate_artifact_checks_route_to_owner_jobs(self):
        go_file = "scripts/consumers/go/test_go_candidate_artifact.py"
        self.assertIn("go-candidate-artifact", selected_jobs([go_file], "ci-core.yml", "pull_request"))
        core_steps = active_steps([go_file], "ci-core.yml", "go-candidate-artifact", "pull_request")
        self.assertIn("python -m unittest scripts.consumers.go.test_go_candidate_artifact -v", [step.get("run") for step in core_steps])
        for workflow_name in ("ci-python.yml", "ci-rust.yml", "ci-java.yml"):
            self.assertEqual(selected_jobs([go_file], workflow_name, "pull_request"), set(), workflow_name)

        py_file = "scripts/consumers/python/test_python_candidate_artifact.py"
        self.assertIn("python-conformance", selected_jobs([py_file], "ci-python.yml", "pull_request"))
        py_steps = active_steps([py_file], "ci-python.yml", "python-conformance", "pull_request")
        self.assertTrue(any("python -m unittest scripts.consumers.python.test_python_candidate_artifact -v" in (step.get("run") or "") for step in py_steps))
        for workflow_name in ("ci-core.yml", "ci-rust.yml", "ci-java.yml"):
            self.assertEqual(selected_jobs([py_file], workflow_name, "pull_request"), set(), workflow_name)

    def test_mcp_candidate_lifecycle_routes_only_its_dependencies(self):
        workflow = "ci-mcp-candidate.yml"
        for file in ("language/go/internal/portableconfig/candidate_lifecycle.go",
                     "language/go/tests/portable-config/lifecycle/lifecycle_test.go",
                     "language/go/adapters/mcp/transport.go",
                     "spec/portable-config/fixtures/fake_mcp_server.py"):
            with self.subTest(file=file):
                self.assertIn("mcp-candidate-lifecycle", selected_jobs([file], workflow, "pull_request"))
        for file in ("docs/reference/contract-0-4.md", "spec/portable-config/README.md",
                     "language/go/tests/portable-config/lifecycle/README.md",
                     "language/go/adapters/anthropic/adapter.go", "language/python/praxo/agent.py",
                     "language/go/internal/governeddelegation/node.go"):
            with self.subTest(file=file):
                self.assertFalse(workflow_triggered([file], workflow, "pull_request"))

    def test_typescript_candidate_runtime_matrix_covers_advertised_versions(self):
        config = workflow("ci-typescript.yml")
        job = config["jobs"]["typescript-source-runtime"]
        matrix = job["strategy"]["matrix"]
        self.assertEqual(matrix["os"], ["ubuntu-latest", "windows-latest", "macos-latest"])
        self.assertEqual(matrix["node"], ["20", "22"])
        commands = [step.get("run") for step in job["steps"]]
        for command in ("npm run build", "npm run api:check", "npm run conformance",
                        "node --test tests/all.test.js"):
            self.assertIn(command, commands)
        for event in ("push", "pull_request"):
            with self.subTest(event=event):
                self.assertIn("typescript-source-runtime",
                              selected_jobs(["language/typescript/src/agent.ts"],
                                            "ci-typescript.yml", event))

    def test_sandbox_candidate_runs_in_adapter_owner(self):
        command = "python -m unittest scripts.consumers.go.test_go_sandbox_candidate -v"
        for file in ("scripts/consumers/go/test_go_sandbox_candidate.py",
                     "language/go/tests/sandbox-consumer/sandbox_test.go", "language/go/tests/sandbox-consumer/go.mod",
                     "language/go/adapters/kelivela/session.go", "language/go/adapters/workspace/profile/profile.go",
                     "language/go/pkg/agent/agent.go", "language/go/go.mod", "language/go/go.sum"):
            for event in ("push", "pull_request"):
                with self.subTest(file=file, event=event):
                    self.assertIn("adapters", selected_jobs([file], "ci-adapters.yml", event))
                    steps = active_steps([file], "ci-adapters.yml", "adapters", event)
                    self.assertIn(command, [step.get("run") for step in steps])
                    self.assertIn("actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065",
                                  [step.get("uses", "").split(" #")[0] for step in steps])
        for file in ("docs/getting-started/index.md", "language/python/praxo/agent.py",
                     "language/java/application/src/main/java/App.java",
                     "scripts/consumers/go/test_go_consumer.py"):
            self.assertNotIn("adapters", selected_jobs([file], "ci-adapters.yml"))

    def test_nested_markdown_only_runs_docs(self):
        for file in ("language/python/Tutorial/bug-repair/README.md",
                     "language/php/examples/retry/README.md", "language/java/application/README.md"):
            with self.subTest(file=file):
                self.assertEqual(json.loads(classify([file])["languages"]), [])
                for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                    expected = {"scenario-catalog"} if (
                        path.name == "ci-tutorials.yml" and "/Tutorial/" in file
                    ) else set()
                    self.assertEqual(selected_jobs([file], path.name), expected)
        self.assertEqual(classify(["spec/agent.md"])["full"], "true")
        self.assertIn("python-conformance", selected_jobs(["language/python/src/prompts/repair.md"], "ci-python.yml"))
        self.assertIn("python-conformance", selected_jobs([
            "language/python/Tutorial/bug-repair/README.md", "language/python/praxo/agent.py"], "ci-python.yml"))

    def test_ci_is_a_small_gate_and_portfolio_is_scheduled(self):
        self.assertEqual(set(workflow("ci.yml")["jobs"]), {"changes", "script-tests"})
        portfolio = workflow("portfolio.yml")
        events = portfolio.get("on", portfolio.get(True))
        self.assertEqual(set(events), {"schedule", "workflow_dispatch"})
        for job in portfolio["jobs"].values():
            self.assertNotIn("if", job)
            self.assertNotIn("needs", job)
        tutorials = workflow("ci-tutorials.yml")["jobs"]
        self.assertEqual(set(tutorials), {"changes", "scenario-catalog", "shared-service-integrations"})

    def test_ordinary_sdk_events_have_dedicated_owners(self):
        portfolio = yaml.safe_load((sync_ci_routing.WORKFLOWS / "portfolio.yml").read_text(encoding="utf-8"))["jobs"]
        for path in sync_ci_routing.WORKFLOWS.glob("ci-*.yml"):
            for name in workflow(path.name)["jobs"]:
                if name != "changes" and name in portfolio:
                    self.assertNotIn("if", portfolio[name])
                    self.assertNotIn("needs", portfolio[name])
        for language, file in (("php", "src/Agent.php"), ("python", "praxo/agent.py"), ("java", "src/main/java/Agent.java")):
            for event in ("push", "pull_request"):
                files = [f"language/{language}/{file}"]
                self.assertEqual(workflow_triggered(files, "ci.yml", event), event == "push")
                self.assertEqual(selected_jobs(files, "ci.yml", event), set())
        self.assertIn("example-sdks", portfolio)

    def test_release_workflows_receive_same_commit_main_push_checks(self):
        for name in ("ci.yml", "docs.yml"):
            config = workflow(name)
            events = config.get("on", config.get(True))
            self.assertEqual(events["push"], {"branches": ["main"]}, name)
            self.assertIn("paths", events["pull_request"], name)
        changes = workflow("ci.yml")["jobs"]["changes"]
        self.assertNotIn("if", changes)
        self.assertTrue(any(step.get("run") == "python -m scripts.ci.ci_changes" for step in changes["steps"]))
        self.assertTrue(any(step.get("run") == "python -m scripts.ci.sync_ci_routing --check" for step in changes["steps"]))
        for file in ("README.md", "docs/getting-started/index.md", "spec/languages.md",
                     "language/php/src/Agent.php", "language/python/praxo/agent.py",
                     "language/java/application/src/main/java/App.java"):
            with self.subTest(file=file):
                self.assertEqual(runner_counts([file], "push")["ci.yml"], 1)
                self.assertEqual(selected_jobs([file], "ci.yml", "push"), set())

    def test_portfolio_unique_commands_moved_to_ordinary_owners(self):
        cases = {"ci-php.yml": {"php-conformance": "php language/php/tests/plugin_process.php",
                                     "php-windows-conformance": "php language/php/tests/plugin_process.php"},
                 "ci-java.yml": {"java-conformance": "com.axisvela.praxo.plugin.ProcessHostSelfTest"},
                 "ci-native.yml": {"cpp-conformance": "praxo-cpp-plugin-process"},
                 "ci-optional.yml": {"julia-conformance": "language/julia/tests/plugin_process.jl"},
                 "ci-optional2.yml": {"nim-conformance": "praxo-nim-plugin-process",
                                       "d-conformance": "./build/plugin_process_tests",
                                       "zig-conformance": "zig test src/plugin_process.zig"}}
        for name, jobs in cases.items():
            for job, command in jobs.items():
                self.assertIn(command, str(workflow(name)["jobs"][job]))
        for name, job in workflow("ci.yml")["jobs"].items():
            owners = [workflow(path.name)["jobs"][name] for path in sync_ci_routing.WORKFLOWS.glob("ci-*.yml")
                      if name != "changes" and name in workflow(path.name)["jobs"]]
            if owners:
                commands = {step["run"].strip() for step in job["steps"] if "run" in step}
                owned = {step["run"].strip() for owner in owners for step in owner["steps"] if "run" in step}
                self.assertTrue(commands <= owned, (name, commands - owned))

    def test_zig_agent_tests_run_in_owner_and_portfolio(self):
        for name in ("ci-optional2.yml", "portfolio.yml"):
            steps = workflow(name)["jobs"]["zig-conformance"]["steps"]
            self.assertTrue(any(step.get("run") == "zig test src/agent_test.zig" for step in steps))

    def test_core_event_paths_match_classifier(self):
        for file in ("language/go/api/public-api.txt", "language/go/benchmarks/agent_test.go",
                     "language/go/tests/consumer/main.go", "language/go/pkg/agent/agent.go"):
            for event in ("push", "pull_request"):
                with self.subTest(file=file, event=event):
                    self.assertEqual(classify([file])["core"], "true")
                    self.assertTrue({"test", "race", "published-consumer"} <=
                                    selected_jobs([file], "ci-core.yml", event))

    def test_representative_routing_boundaries(self):
        cases = (
            (["docs/getting-started/index.md"], "[]", "[]", "false"),
            (["language/rust/src/agent.rs"], '["rust"]', '["rust"]', "false"),
            (["language/rust/application/src/main.rs"], "[]", '["rust"]', "false"),
            (["spec/vectors/agent.json"], json.dumps(ci_changes.LANGUAGES, separators=(",", ":")),
             json.dumps(ci_changes.LANGUAGES, separators=(",", ":")), "true"),
        )
        for files, languages, applications, full in cases:
            with self.subTest(files=files):
                values = classify(files)
                self.assertEqual(values["languages"], languages)
                self.assertEqual(values["applications"], applications)
                self.assertEqual(values["full"], full)
        self.assertEqual(selected_jobs(["language/rust/application/src/main.rs"], "ci-rust.yml"), set())

    def test_local_sdk_sources_select_only_dependent_applications(self):
        cases = {
            "erlang": ("src/praxo_agent.erl", {"erlang-ai-ops"}),
            "rust": ("src/agent.rs", {"rust-ai-ops"}),
            "julia": ("src/PraxoCore.jl", {"julia-ai-science"}),
            "cpp": ("include/praxo/agent.hpp", {"cpp-ai-edge-application"}),
            "ruby": ("lib/praxo_core.rb", {"ruby-ai-commerce", "ruby-service-desk"}),
            "cobol": ("src/agent.cob", {"cobol-batch-analyst"}),
        }
        for language, (source, jobs) in cases.items():
            for event in ("push", "pull_request"):
                files = [f"language/{language}/{source}"]
                with self.subTest(language=language, event=event):
                    self.assertEqual(json.loads(classify(files)["applications"]), [language])
                    self.assertEqual(selected_jobs(files, "ci-applications.yml", event), jobs)
                    self.assertEqual(selected_jobs(files, "ci-python.yml", event), set())
            for source in ("README.md", "src/docs/guide.md", "examples/consumer/lockfile"):
                self.assertEqual(selected_jobs([f"language/{language}/{source}"], "ci-applications.yml"), set())
        for file in ("language/rust/Cargo.toml", "language/rust/Cargo.lock",
                     "language/julia/Project.toml", "language/cpp/src/agent.cpp",
                     "language/cpp/CMakeLists.txt", "language/cobol/copy/agent.cpy"):
            self.assertTrue(selected_jobs([file], "ci-applications.yml"), file)
        for language in ("java", "elixir", "php"):
            self.assertEqual(selected_jobs([f"language/{language}/src/agent"], "ci-applications.yml"), set())

    def test_release_workflow_pr_edits_run_existing_regressions(self):
        steps = workflow("docs.yml")["jobs"]["build"]["steps"]
        self.assertIn({
            "name": "Run release script tests",
            "run": 'python -m unittest discover -s scripts/release -t . -p "test_*.py" -v',
        }, steps)
        for path in sync_ci_routing.WORKFLOWS.glob("release*.yml"):
            files = [f".github/workflows/{path.name}"]
            with self.subTest(workflow=path.name):
                self.assertTrue(workflow_triggered(files, "docs.yml"))
                self.assertEqual(classify(files)["full"], "false")
                for name in ("ci-core.yml", "ci-java.yml", "ci-applications.yml"):
                    self.assertEqual(selected_jobs(files, name), set())

    def test_powershell_release_scripts_run_existing_execution_tests_only(self):
        for source in ("release-check.ps1", "api-snapshot.ps1", "api-snapshot.Tests.ps1", "sbom.ps1"):
            files = [f"scripts/release/powershell/{source}"]
            for event in ("push", "pull_request"):
                with self.subTest(source=source, event=event):
                    self.assertEqual(classify(files)["full"], "false")
                    self.assertEqual(classify(files)["core"], "false")
                    self.assertEqual(selected_jobs(files, "ci-core.yml", event), {"test"})
                    commands = str(active_steps(files, "ci-core.yml", "test", event))
                    self.assertIn("./scripts/release/powershell/release-check.Tests.ps1", commands)
                    self.assertIn("./scripts/release/powershell/api-snapshot.Tests.ps1", commands)
                    for name in ("ci-security.yml", "ci-java.yml", "ci-dotnet.yml", "ci-applications.yml"):
                        self.assertEqual(selected_jobs(files, name, event), set())

    def test_language_coverage_fails_when_all_sdk_owners_are_removed(self):
        remaining = [path for path in coverage.workflow_names()
                     if path.name == "ci.yml" or path.name.startswith(("ci-examples", "ci-tutorial"))]
        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(coverage, "workflow_names", return_value=remaining), \
                contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            self.assertEqual(coverage.main(), 1)
        self.assertNotIn("coverage ok", stdout.getvalue())
        for language in coverage.language_paths():
            self.assertIn(language, stderr.getvalue())

    def test_language_coverage_fails_for_one_missing_owner(self):
        remaining = [path for path in coverage.workflow_names() if path.name != "ci-rust.yml"]
        stderr = io.StringIO()
        with patch.object(coverage, "workflow_names", return_value=remaining), contextlib.redirect_stderr(stderr):
            self.assertEqual(coverage.main(), 1)
        self.assertEqual(stderr.getvalue().strip(), "uncovered language workflows: rust")

    def test_language_coverage_accepts_current_owners(self):
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(coverage.main(), 0)

    def test_examples_execute_only_the_changed_sdk(self):
        for language, file in (("php", "examples/retry/retry.php"),
                               ("python", "examples/structured-output-app/app.py")):
            files = [f"language/{language}/{file}"]
            steps = active_steps(files, "ci-examples.yml", "example-sdks")
            text = "\n".join(str(step) for step in steps)
            self.assertEqual(set(re.findall(r"language/([a-z]+)/", text)), {language})
            actions = {step["uses"].split("@", 1)[0] for step in steps if "uses" in step}
            allowed = {"actions/checkout", "actions/setup-python"}
            if language == "php":
                allowed.add("shivammathur/setup-php")
                self.assertIn("php language/php/examples/mcp/mcp.php", text)
            else:
                self.assertIn("language/python/examples/structured-output-app", text)
                self.assertIn("python -m unittest test_governance.py", text)
            self.assertTrue(actions <= allowed, actions)
            self.assertNotIn("apt-get install", text)
            self.assertNotIn("shared-service-integrations", selected_jobs(files, "ci-tutorials.yml"))

    def test_labs_intersect_languages_and_skip_unrelated_preparation(self):
        files = ["language/go/pkg/agent/agent.go"]
        values = classify(files, "ci-labs.yml")
        self.assertEqual(values["labs"], "true")
        self.assertEqual(json.loads(values["behavior_languages"]), ["go"])
        self.assertEqual(json.loads(values["compatibility_languages"]), [])
        steps = active_steps(files, "ci-labs.yml", "behavior-lab")
        text = str(steps)
        self.assertIn('--languages "$LAB_LANGUAGES"', text)
        self.assertIn("actions/setup-go@", text)
        for unrelated in ("npm ci", "mvn -q", "cmake --build", "setup-node@", "setup-java@",
                          "rust-toolchain@", "setup-dotnet@", "setup-beam@", "setup-php@",
                          "gh-actions-lua@", "setup-ruby@"):
            self.assertNotIn(unrelated, text)
        env = workflow("ci-labs.yml")["jobs"]["behavior-lab"]["env"]["LAB_LANGUAGES"]
        self.assertIn("fromJSON(needs.changes.outputs.behavior_languages)", env)
        self.assertEqual(active_steps(files, "ci-labs.yml", "compatibility-lab"), [])

    def test_lab_script_changes_do_not_expand_the_full_portfolio(self):
        files = ["scripts/labs/test_behavior_lab.py"]
        values = classify(files, "ci-labs.yml")
        self.assertEqual(values["full"], "false")
        self.assertEqual(values["labs"], "true")
        self.assertEqual(json.loads(values["languages"]), [])
        self.assertIn("behavior-lab", selected_jobs(files, "ci-labs.yml"))
        for workflow_name in ("ci-python.yml", "ci-java.yml", "ci-php.yml", "ci-applications.yml"):
            self.assertEqual(selected_jobs(files, workflow_name), set())

    def test_all_selected_runtime_jobs_stay_within_the_changed_sdk(self):
        for language, file in (("php", "src/Agent.php"), ("python", "praxo/agent.py")):
            files = [f"language/{language}/{file}"]
            allowed_actions = {"actions/checkout", "actions/setup-python", "actions/upload-artifact"}
            if language == "php":
                allowed_actions.add("shivammathur/setup-php")
                allowed_actions.add("actions/setup-go")
            for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml"):
                for job in selected_jobs(files, path.name):
                    for step in active_steps(files, path.name, job):
                        with self.subTest(language=language, workflow=path.name, job=job, step=step):
                            self.assertTrue(set(re.findall(r"language/([a-z]+)/", str(step))) <= {language})
                            if "uses" in step:
                                self.assertIn(step["uses"].split("@", 1)[0], allowed_actions)

    def test_full_and_scheduled_labs_retain_all_runtimes(self):
        for event in ("workflow_dispatch", "schedule"):
            values = classify([], "ci-labs.yml", event)
            for lab, languages in ci_changes.LAB_LANGUAGES.items():
                self.assertEqual(json.loads(values[f"{lab}_languages"]), list(languages))
                job = workflow("ci-labs.yml")["jobs"][lab + "-lab"]
                self.assertEqual(active_steps([], "ci-labs.yml", lab + "-lab", event), job["steps"])
        job = workflow("ci-examples.yml")["jobs"]["example-sdks"]
        self.assertEqual(active_steps([], "ci-examples.yml", "example-sdks", "workflow_dispatch"), job["steps"])

    def test_php_package_scripts_are_scoped_and_tests_are_not_swallowed(self):
        job = workflow("ci-php.yml")["jobs"]["php-package"]
        self.assertEqual(job["runs-on"], "ubuntu-latest")
        setup = next(step for step in job["steps"] if step.get("uses", "").startswith("shivammathur/setup-php@"))
        self.assertEqual(setup["with"]["tools"], "composer")
        command = next(step for step in job["steps"] if step.get("run") == "python -m scripts.languages.php.test_php_package")
        self.assertEqual(command["env"], {"PRAXO_PHP": "php", "PRAXO_COMPOSER": "composer"})
        for file, language in (("scripts/languages/php/test_php_package.py", "php"),
                               ("scripts/languages/ocaml/test_ocaml_package.py", "ocaml")):
            values = classify([file])
            self.assertEqual(values["full"], "false")
            self.assertEqual(json.loads(values["languages"]), [language])
            if language == "php":
                self.assertIn("php-package", selected_jobs([file], "ci-php.yml"))
                for name in ("ci.yml", "ci-python.yml", "ci-java.yml", "ci-native.yml"):
                    self.assertFalse(workflow_triggered([file], name), name)
            else:
                self.assertIn("ocaml-conformance", selected_jobs([file], "ci-optional2.yml"))
                self.assertTrue(workflow_triggered([file], "ocaml-package.yml"))
                self.assertFalse(workflow_triggered([file], "ci-php.yml"))
        docs = workflow("docs.yml")["jobs"]["build"]["steps"]
        self.assertFalse(any('discover -s scripts -t . -p "test_*.py"' in step.get("run", "") for step in docs))
        self.assertTrue(any("test_ci_execution" in step.get("run", "") for step in docs))
        fallback = workflow("ci.yml")["jobs"]["script-tests"]
        self.assertEqual(fallback["if"], "needs.changes.outputs.full == 'true'")
        self.assertTrue(any('discover -s scripts -t . -p "test_*.py"' in step.get("run", "") for step in fallback["steps"]))
        self.assertTrue(any(step.get("with", {}).get("tools") == "composer" for step in fallback["steps"]))

    def test_matrix_counts_include_extra_java_version(self):
        self.assertEqual(matrix_size({"os": ["linux", "windows", "macos"], "java": ["21"],
                                      "include": [{"os": "linux", "java": "23"}]}), 4)
        self.assertEqual(matrix_size({"os": ["linux", "windows"], "node": ["20", "22"]}), 4)
        with self.assertRaisesRegex(ValueError, "custom step conditions"):
            sync_ci_routing.scoped_steps("    steps:\n      - run: php language/php/tests/run.php\n        if: always()\n")

    def test_each_portfolio_sdk_keeps_an_ordinary_conformance_owner(self):
        portfolio = yaml.safe_load((sync_ci_routing.WORKFLOWS / "portfolio.yml").read_text(encoding="utf-8"))["jobs"]
        for name in portfolio:
            if not name.endswith("-conformance") or name == "spec-conformance":
                continue
            language = name.removesuffix("-conformance").removesuffix("-windows")
            files = [f"language/{language}/src/routing-probe"]
            owners = [path.name for path in sync_ci_routing.WORKFLOWS.glob("ci*.yml")
                      if name in selected_jobs(files, path.name)]
            self.assertEqual(len(owners), 1, (name, owners))

    def test_pr_gate_runs_governance_candidates_for_affected_paths(self):
        config = yaml.safe_load(
            (sync_ci_routing.WORKFLOWS / "pr-gate.yml").read_text(encoding="utf-8")
        )
        jobs = config["jobs"]
        for name in ("changes", "docs-build", "core-runtime", "python-runtime",
                     "typescript-runtime", "java-runtime", "pr-gate"):
            self.assertIn(name, jobs)
        self.assertEqual(jobs["pr-gate"]["if"], "always()")
        self.assertIn("changes", jobs["pr-gate"]["needs"])
        self.assertIn("NEEDS_JSON", jobs["pr-gate"]["steps"][-1]["env"])
        self.assertIn("scripts.ci.evaluate_pr_gate", jobs["pr-gate"]["steps"][-1]["run"])
        for job_name, language in (("core-runtime", "core"), ("python-runtime", "python"),
                                   ("typescript-runtime", "typescript"), ("java-runtime", "java")):
            condition = jobs[job_name]["if"]
            self.assertIn("needs.changes.outputs.full == 'true'", condition)
            if language == "core":
                self.assertIn("needs.changes.outputs.core == 'true'", condition)
                self.assertIn("contains(fromJSON(needs.changes.outputs.languages), 'go')", condition)
            else:
                self.assertIn(
                    f"contains(fromJSON(needs.changes.outputs.languages), '{language}')", condition
                )
        commands_by_job = {
            name: [step.get("run", "") for step in job.get("steps", [])]
            for name, job in jobs.items()
        }
        all_commands = [command for commands in commands_by_job.values() for command in commands]
        for job_name, command in (
            ("python-runtime", "python -m unittest tests.test_governance_candidate -v"),
            ("typescript-runtime", "node --test tests/governance-candidate.test.js"),
            ("java-runtime", "java -cp target/classes:target/test-classes com.axisvela.praxo.agent.AgentGovernanceCandidateSelfTest"),
            ("python-runtime", "python conformance/run.py"),
            ("python-runtime", "python api-snapshot.py --check"),
            ("python-runtime", "python api-signatures.py --check"),
            ("python-runtime", "python -m unittest discover -s tests"),
            ("core-runtime", "go test -timeout=120s ./pkg/... ./internal/... ./contract04/..."),
            ("core-runtime", "go vet ./pkg/... ./internal/... ./contract04/..."),
            ("typescript-runtime", "npm run api:check"),
            ("typescript-runtime", "npm run conformance"),
            ("typescript-runtime", "node --test tests/all.test.js"),
            ("java-runtime", "java -cp target/classes com.axisvela.praxo.conformance.ApiSnapshot --check"),
            ("java-runtime", "java -cp target/classes com.axisvela.praxo.conformance.ApiSnapshot --contract04 --check"),
            ("java-runtime", "java -cp target/classes com.axisvela.praxo.conformance.ApiSignatures --check"),
            ("java-runtime", "java -cp target/classes com.axisvela.praxo.conformance.ApiSignatures --contract04 --check"),
            ("java-runtime", "java -cp target/classes com.axisvela.praxo.conformance.Run"),
            ("java-runtime", "java -Xint -cp target/classes:target/test-classes com.axisvela.praxo.contract04tests.Contract04SelfTest"),
            ("docs-build", "python -m scripts.checks.check_current_status"),
            ("docs-build", "python -m scripts.checks.check_consumer_pins"),
            ("docs-build", "python -m scripts.discovery.sync_language_registry_docs --check"),
            ("docs-build", "python -m scripts.discovery.sync_support_status --check"),
        ):
            self.assertIn(command, commands_by_job[job_name], (job_name, command))
        self.assertIn("classify", (sync_ci_routing.ROOT / "scripts/ci/ci_changes.py").read_text(encoding="utf-8"))
        text = (sync_ci_routing.WORKFLOWS / "pr-gate.yml").read_text(encoding="utf-8")
        self.assertNotIn("kelivela-open", text)
        self.assertNotIn("Install KELIVELA", text)
        self.assertIn('adapters/$mod', text)

    def test_pr_gate_path_filters_cover_contract_adapters_and_workflow_itself(self):
        from scripts.ci import ci_changes
        def selected(files):
            values = ci_changes.classify(
                files, event="pull_request", ref_type="branch",
                workflow_file=".github/workflows/pr-gate.yml",
            )
            return values
        go = selected(["language/go/pkg/agent/agent.go"])
        self.assertEqual(go["core"], "true")
        self.assertNotIn("python", json.loads(go["languages"]))
        go_contract = selected(["language/go/contract04/configuration.go"])
        self.assertEqual(go_contract["core"], "true")
        go_adapter = selected(["language/go/adapters/kelivela/session.go"])
        self.assertEqual(go_adapter["core"], "true")
        self.assertNotIn("go", json.loads(go_adapter["languages"]))
        py = selected(["language/python/tests/test_delegation.py"])
        self.assertIn("python", json.loads(py["languages"]))
        self.assertEqual(py["core"], "false")
        ts = selected(["language/typescript/src/adapters/kelivela.ts"])
        self.assertIn("typescript", json.loads(ts["languages"]))
        java = selected(["language/java/src/main/java/com/axisvela/praxo/Version.java"])
        self.assertIn("java", json.loads(java["languages"]))
        workflow = selected([".github/workflows/pr-gate.yml"])
        self.assertEqual(workflow["full"], "true")
        self.assertEqual(workflow["core"], "true")

    def test_representative_runner_counts(self):
        cases = {"README.md": (1, 3), "language/python/Tutorial/bug-repair/README.md": (4, 7),
                 "language/php/src/Agent.php": (9, 13), "language/python/praxo/agent.py": (9, 13),
                 "language/java/application/src/main/java/App.java": (4, 8),
                 "language/php/examples/consumer/composer.json": (10, 13),
                 "scripts/labs/test_behavior_lab.py": (4, 6)}
        for file, (pull_request, push) in cases.items():
            with self.subTest(file=file):
                self.assertEqual(sum(runner_counts([file]).values()), pull_request)
                self.assertEqual(sum(runner_counts([file], "push").values()), push)


if __name__ == "__main__":
    unittest.main()
