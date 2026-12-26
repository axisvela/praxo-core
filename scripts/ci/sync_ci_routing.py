from __future__ import annotations

import argparse
import re
from pathlib import Path

from scripts.ci.ci_changes import (
    ADAPTER_CONSUMER_FILES, ADAPTER_CONSUMER_PREFIXES,
    APPLICATION_SOURCE_PREFIXES, CI_SCRIPT_PREFIXES, DISCOVERY_INPUTS, DOC_MARKDOWN_PATTERNS,
    DOCS_SCRIPT_PREFIXES, LAB_LANGUAGES, LAB_SCRIPT_PREFIXES,
    LANGUAGE_DOC_FILES, LANGUAGE_SCRIPT_PREFIXES, SHARED_CONSUMER_FILES,
)

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github/workflows"
SHARED = ["spec/**", "scripts/**", ".github/actions/**"]
GO_SHARED = ["language/go/pkg/**", "language/go/internal/**", "language/go/cmd/**", "bindings/**", "language/go/adapters/**",
             "language/go/go.mod", "language/go/go.sum", "language/go/VERSION", "Makefile"]


def jobs(body):
    return re.findall(r"^  ([\w-]+):\n(.*?)(?=^  [\w-]+:|\Z)",
                      body.split("\njobs:\n", 1)[1], re.M | re.S)


def languages(name, body):
    found = set(re.findall(r"language/([a-z-]+)(?:/|\s|$)", body))
    if "go" in found and not re.search(r"language/go/(?:examples|Tutorial|application)(?:/|\s|$)", body):
        found.discard("go")
    for selection in re.findall(r"--languages ([a-z,]+)", body):
        found.update(selection.split(","))
    match = re.fullmatch(r"current-([a-z]+)-consumer", name)
    if match:
        found.add(match[1])
    for prefix, language in LANGUAGE_SCRIPT_PREFIXES.items():
        if prefix in body:
            found.add(language)
    if name.removesuffix("-lab") in LAB_LANGUAGES:
        found.update(LAB_LANGUAGES[name.removesuffix("-lab")])
    return found


def selection(deps, output="languages"):
    return "needs.changes.outputs.full == 'true' || " + " || ".join(
        f"contains(fromJSON(needs.changes.outputs.{output}), '{language}')" for language in sorted(deps))


def step_languages(step):
    deps = languages("", step)
    actions = {"setup-go@": {"go"}, "setup-node@": {"typescript"}, "setup-java@": {"java"},
               "rust-toolchain@": {"rust"}, "setup-dotnet@": {"csharp"}, "setup-php@": {"php"},
               "setup-ruby@": {"ruby"}, "setup-beam@": {"elixir", "erlang"}, "gh-actions-lua@": {"lua"}}
    for action, required in actions.items():
        if action in step:
            deps.update(required)
    if "apt-get update" in step and "apt-get install" not in step:
        deps.update({"c", "cpp", "fortran", "cobol", "lua", "r"})
    if "apt-get install" in step:
        for package, required in {"gfortran": {"fortran"}, "gnucobol": {"cobol"},
                                  "r-base": {"r"}, "lua5.4": {"lua"},
                                  "g++ cmake ninja-build": {"c", "cpp", "fortran", "cobol"}}.items():
            if package in step:
                deps.update(required)
    return deps


def scoped_steps(job, output="languages"):
    header, steps = job.split("    steps:\n", 1)
    result = []
    for step in re.findall(r"^      - .*?(?=^      - |\Z)", steps, re.M | re.S):
        deps = step_languages(step)
        if deps:
            existing = re.search(r"^        if: (.+)$", step, re.M)
            if existing and not existing[1].startswith("needs.changes.outputs."):
                raise ValueError("Preserve custom step conditions explicitly before scoping")
            step = re.sub(r"^        if: needs.changes.outputs.*\n", "", step, flags=re.M)
            first, rest = step.split("\n", 1)
            step = first + "\n        if: " + selection(deps, output) + "\n" + rest
        result.append(step)
    return header + "    steps:\n" + "".join(result)


def render(path):
    body = path.read_text(encoding="utf-8")
    original_jobs = jobs(body)
    portfolio = set()
    if path.name == "ci.yml":
        portfolio = {name for owner in WORKFLOWS.glob("ci-*.yml")
                     for name, _ in jobs(owner.read_text(encoding="utf-8"))}
        portfolio.add("example-sdks")
    owned = set()
    for name, job in original_jobs:
        if name != "changes" and name not in portfolio:
            owned.update(languages(name, job))
    owned.discard("go")
    workflow = f".github/workflows/{path.name}"
    tutorial_scope = path.name == "ci-tutorials.yml" or path.name.startswith("ci-tutorial-")
    targeted = {
        "ci-mcp-candidate.yml": [
            "spec/**", "scripts/**",
            "language/go/tests/portable-config/lifecycle/**",
            "language/go/internal/portableconfig/**", "language/go/pkg/**",
            "language/go/go.mod", "language/go/go.sum", "language/go/adapters/mcp/**",
            workflow, "!spec/proposals/**", "!spec/contract-0.4.0/**", "spec/portable-config/**",
            *[f"!{prefix}**" for prefix in DOCS_SCRIPT_PREFIXES + CI_SCRIPT_PREFIXES + LAB_SCRIPT_PREFIXES],
            *[f"!{prefix}**" for prefix in LANGUAGE_SCRIPT_PREFIXES],
            *[f"!{name}" for name in sorted(SHARED_CONSUMER_FILES)],
            *[f"!{name}" for name in sorted(DISCOVERY_INPUTS)],
            "!language/**/*.md", "!scripts/**/*.md", "!spec/proposals/**/*.md",
            "!spec/portable-config/**/*.md",
        ],
        "ci-applications.yml": [
            "language/*/application/**",
            *[prefix + "**" if prefix.endswith("/") else prefix
              for prefixes in APPLICATION_SOURCE_PREFIXES.values() for prefix in prefixes],
            "language/go/pkg/**", "language/go/internal/**", "language/go/cmd/**",
            "bindings/**", "language/go/adapters/**", "language/go/go.mod", "language/go/go.sum", "language/go/VERSION",
            "Makefile", workflow,
            *[f"!language/**/{name}" for name in sorted(LANGUAGE_DOC_FILES)],
            *[f"!{pattern}" for pattern in DOC_MARKDOWN_PATTERNS],
        ],
        "ci-tutorials.yml": [
            "language/*/Tutorial/**", "docs/**/agent-scenarios.md",
            "docs/**/tutorial-catalog.md", "docs/**/tutorial-plan.md",
            "mkdocs.yml", workflow,
        ],
        "ci-examples.yml": [
            "language/*/examples/**", "!language/*/examples/consumer/**", workflow,
        ],
        "ci-labs.yml": [*SHARED, *GO_SHARED, *[f"!{name}" for name in sorted(DISCOVERY_INPUTS)], "!spec/proposals/**",
                        *[f"!{prefix}**" for prefix in DOCS_SCRIPT_PREFIXES + CI_SCRIPT_PREFIXES], workflow],
    }.get(path.name)
    if path.name.startswith("ci-tutorial-"):
        language = path.name.removeprefix("ci-tutorial-").removesuffix(".yml")
        targeted = [f"language/{language}/Tutorial/**", workflow]
    if path.name.startswith("ci-examples-"):
        language = path.name.removeprefix("ci-examples-").removesuffix(".yml")
        targeted = [f"language/{language}/**", workflow]
        if language == "powershell":
            targeted.insert(1, "language/csharp/**")
            targeted.insert(2, "global.json")
        if language == "matlab":
            targeted.insert(1, "language/matlab-octave-core/**")
    if targeted is not None:
        patterns = targeted
        if path.name.startswith("ci-examples-") or (tutorial_scope and path.name != "ci-tutorials.yml"):
            patterns += [f"!language/**/{name}" for name in sorted(LANGUAGE_DOC_FILES)]
            patterns += [f"!{pattern}" for pattern in DOC_MARKDOWN_PATTERNS]
    else:
        patterns = SHARED + [f"language/{language}/**" for language in sorted(owned)]
        if "go" in owned or path.name in {"ci.yml", "ci-core.yml", "ci-security.yml", "ci-adapters.yml", "ci-bridge.yml"}:
            patterns += GO_SHARED
        if {"matlab", "octave"} & owned:
            patterns.append("language/matlab-octave-core/**")
        if {"csharp", "powershell", "fsharp"} & owned:
            patterns.append("global.json")
        if path.name == "ci.yml":
            patterns += ["language/go/api/**", "language/go/benchmarks/**", "language/go/tests/**", ".github/**"]
        if path.name == "ci-core.yml":
            patterns += ["language/go/api/**", "language/go/benchmarks/**", "language/go/tests/**"]
        patterns.append(workflow)
        patterns += [f"!{prefix}**" for prefix in DOCS_SCRIPT_PREFIXES]
        if path.name != "ci.yml":
            patterns += [f"!{prefix}**" for prefix in CI_SCRIPT_PREFIXES + LAB_SCRIPT_PREFIXES]
        patterns += [f"!{name}" for name in sorted(DISCOVERY_INPUTS)]
        patterns.append("!spec/proposals/**")
        patterns.append("!spec/contract-0.4.0/**")
        if path.name in {
            "ci-core.yml", "ci-python.yml", "ci-typescript.yml", "ci-java.yml",
            "ci-native.yml", "ci-dotnet.yml", "ci-rust.yml", "ci-php.yml",
            "ci-ruby.yml", "ci-lua.yml",
        }:
            patterns.append("spec/contract-0.4.0/governance.json")
        if path.name == "ci-core.yml":
            patterns.append("spec/contract-0.4.0/delegation.json")
            patterns.append("spec/contract-0.4.0/configuration.json")
            patterns.append("spec/contract-0.4.0/config-manifest.json")
        if path.name == "ci-python.yml":
            patterns.append("spec/contract-0.4.0/config-manifest.json")
        if path.name in {"ci-core.yml", "ci-python.yml", "ci-typescript.yml", "ci-optional.yml", "ci-optional2.yml", "ci-native.yml", "ci-delphi.yml"}:
            patterns.append("spec/portable-config/**")
            patterns.append("!spec/portable-config/**/*.md")
        patterns += [f"!language/**/{name}" for name in sorted(LANGUAGE_DOC_FILES)]
        patterns.append("!language/*/application/**")
        patterns += [f"!{pattern}" for pattern in DOC_MARKDOWN_PATTERNS]
        patterns += [f"!{prefix}**" for prefix, language in sorted(LANGUAGE_SCRIPT_PREFIXES.items())
                     if language not in owned]
        patterns += [f"!{name}" for name, dependencies in sorted(SHARED_CONSUMER_FILES.items())
                     if path.name != "ci.yml" and not (dependencies & owned)
                     and not (path.name == "ci-core.yml" and "go" in dependencies)]
        if path.name == "ci-core.yml":
            patterns.append("scripts/release/powershell/**")
            patterns.append("scripts/consumers/go/test_go_candidate_artifact.py")
        if path.name == "ci-adapters.yml":
            patterns += sorted(ADAPTER_CONSUMER_FILES)
            patterns += [prefix + "**" for prefix in ADAPTER_CONSUMER_PREFIXES]
    paths = "    paths:\n" + "".join(f'      - "{p}"\n' for p in dict.fromkeys(patterns))
    push_paths = "" if path.name == "ci.yml" else paths
    events = "on:\n  push:\n    branches: [main]\n" + push_paths + "  pull_request:\n" + paths
    body = re.sub(r"on:\n.*?(?=  workflow_dispatch:)", lambda _: events, body, count=1, flags=re.S)
    concurrency = ("concurrency:\n"
                   "  group: ${{ github.workflow }}-${{ github.event_name }}-${{ github.event.pull_request.number || github.ref }}\n"
                   "  cancel-in-progress: ${{ github.event_name == 'pull_request' || github.event_name == 'push' }}\n\n")
    body = re.sub(r"^concurrency:\n.*?(?=^\w)", "", body, flags=re.M | re.S)
    body = body.replace("\njobs:\n", "\n" + concurrency + "jobs:\n", 1)
    changes = """  changes:
    runs-on: ubuntu-latest
    outputs:
      full: ${{ steps.filter.outputs.full }}
      core: ${{ steps.filter.outputs.core }}
      docs: ${{ steps.filter.outputs.docs }}
      examples: ${{ steps.filter.outputs.examples }}
      consumers: ${{ steps.filter.outputs.consumers }}
      adapters: ${{ steps.filter.outputs.adapters }}
      languages: ${{ steps.filter.outputs.languages }}
      applications: ${{ steps.filter.outputs.applications }}
      tutorials: ${{ steps.filter.outputs.tutorials }}
      example_languages: ${{ steps.filter.outputs.example_languages }}
      labs: ${{ steps.filter.outputs.labs }}
      compatibility_languages: ${{ steps.filter.outputs.compatibility_languages }}
      behavior_languages: ${{ steps.filter.outputs.behavior_languages }}
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4
        with:
          fetch-depth: 0
      - id: filter
        env:
          EVENT_NAME: ${{ github.event_name }}
          REF_TYPE: ${{ github.ref_type }}
          PR_BASE_SHA: ${{ github.event.pull_request.base.sha }}
          PUSH_BEFORE: ${{ github.event.before }}
          HEAD_SHA: ${{ github.sha }}
""" + f"          WORKFLOW_FILE: .github/workflows/{path.name}\n" + "        run: python -m scripts.ci.ci_changes\n"
    if path.name == "ci.yml":
        changes += "      - run: python -m scripts.ci.check_ci_workflow_coverage\n"
        changes += "      - run: python -m scripts.ci.sync_ci_routing --check\n"
        changes += "      - run: python -m unittest discover -s scripts -t . -p test_ci_changes.py -v\n"
        changes += "      - uses: actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065 # v5\n        with:\n          python-version: '3.12'\n"
        changes += "      - run: python -m pip install PyYAML==6.0.3\n"
        changes += "      - run: python -m unittest discover -s scripts -t . -p test_ci_execution.py -v\n"
        changes += "      - run: python -m unittest scripts.ci.test_ci_release_routing -v\n"
    if path.name == "ci-core.yml":
        changes = changes.replace("    outputs:\n", "    outputs:\n      release_powershell: ${{ steps.filter.outputs.release_powershell }}\n", 1)
    rendered = []
    for name, job in original_jobs:
        if name == "changes":
            continue
        if re.search(r"^    if: always\(\)$", job, re.M):
            rendered.append(f"  {name}:\n{job}")
            continue
        needs = re.search(r"^    needs:(.*)$", job, re.M)
        if needs and needs[1].strip() != "changes":
            raise ValueError(f"{path.name}/{name}: preserve custom job dependencies explicitly")
        deps = languages(name, job)
        if deps:
            output = "applications" if path.name == "ci-applications.yml" else "languages"
            if tutorial_scope:
                output = "tutorials"
            if path.name == "ci-examples.yml" and name == "example-sdks":
                output = "example_languages"
            condition = "needs.changes.outputs.full == 'true' || " + " || ".join(
                f"contains(fromJSON(needs.changes.outputs.{output}), '{lang}')" for lang in sorted(deps))
            if "go" in deps and output == "languages":
                condition += " || needs.changes.outputs.core == 'true'"
        else:
            existing = re.search(r"^    if: (.+)$", job, re.M)
            condition = existing[1] if existing else "needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true'"
            if "needs.changes.outputs.full == 'true'" not in condition:
                condition = "needs.changes.outputs.full == 'true' || " + condition
            if path.name == "ci.yml" and name in {"published-consumer", "benchmarks", "race", "fuzz", "quality"}:
                condition = "needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true'"
            if name == "scenario-catalog":
                condition = "needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true' || needs.changes.outputs.docs == 'true' || needs.changes.outputs.examples == 'true' || needs.changes.outputs.languages != '[]'"
        if name in portfolio or name == "shared-service-integrations":
            condition = "needs.changes.outputs.full == 'true'"
        if path.name == "ci-core.yml" and name == "test":
            condition = ("needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true' "
                         "|| needs.changes.outputs.release_powershell == 'true' "
                         "|| contains(fromJSON(needs.changes.outputs.languages), 'go')")
        if path.name == "ci-adapters.yml" and name == "adapters":
            condition = ("needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true' "
                         "|| needs.changes.outputs.adapters == 'true'")
        if path.name == "ci-adapters.yml" and name == "module-security-adapters":
            condition = "needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true'"
        if path.name == "ci-security.yml" and name == "module-security":
            condition = ("needs.changes.outputs.full == 'true' || needs.changes.outputs.core == 'true' "
                         "|| contains(fromJSON(needs.changes.outputs.languages), 'go')")
        if path.name == "ci-labs.yml" and name.endswith("-lab"):
            output = name.removesuffix("-lab") + "_languages"
            condition = (f"needs.changes.outputs.full == 'true' || "
                         f"(needs.changes.outputs.labs == 'true' && needs.changes.outputs.{output} != '[]')")
            job = re.sub(r'--languages (?:[a-z,]+|"\$LAB_LANGUAGES")', '--languages "$LAB_LANGUAGES"', job)
            job = re.sub(r"^      LAB_LANGUAGES:.*\n", "", job, flags=re.M)
            if "    env:\n" not in job:
                job = job.replace("    steps:\n", "    env:\n    steps:\n", 1)
            job = job.replace("    env:\n", f"    env:\n      LAB_LANGUAGES: ${{{{ join(fromJSON(needs.changes.outputs.{output}), ',') }}}}\n", 1)
            job = scoped_steps(job, output)
        if path.name == "ci-examples.yml" and name == "example-sdks":
            job = scoped_steps(job, "example_languages")
        job = re.sub(r"^    (?:needs|if):.*\n", "", job, flags=re.M)
        rendered.append(f"  {name}:\n    needs: changes\n    if: {condition}\n{job}")
    return body.split("\njobs:\n", 1)[0] + "\njobs:\n" + changes + "\n" + "".join(rendered)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    stale = []
    for path in sorted(WORKFLOWS.glob("ci*.yml")):
        updated = render(path)
        if updated != path.read_text(encoding="utf-8"):
            stale.append(path.name)
            if not args.check:
                path.write_text(updated, encoding="utf-8", newline="\n")
    if args.check and stale:
        raise SystemExit("CI routing needs regeneration: " + ", ".join(stale))
    print("CI routing " + ("checked" if args.check else "generated"))


if __name__ == "__main__":
    main()
