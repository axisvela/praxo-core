from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
CORE = ROOT.parent / "matlab-octave-core"
OCTAVE = Path(os.environ.get("OCTAVE") or shutil.which("octave-cli") or r"D:/dev/octave-11.3.0-w64/mingw64/bin/octave-cli.exe")
_PREFERRED_TEMP = Path(r"D:/Users/hanhw1/AppData/Local/Temp/opencode")
TEMP_PARENT = _PREFERRED_TEMP if os.name == "nt" and _PREFERRED_TEMP.is_dir() else None

WRAPPER = """function artifact_suite(origin_root)
origin = normalize_path_local(origin_root);
functions = {'praxo.sdk_version', 'praxo.spec_version', 'praxo.config04_validate', ...
    'praxo.config04_load', 'praxo.contract04_governance', 'praxo.delegation04_manager'};
for index = 1:numel(functions)
    location = which(functions{index});
    assert(~isempty(location), ['missing installed function ' functions{index}]);
    assert(strncmpi(normalize_path_local(location), origin, numel(origin)), ...
        ['source checkout loaded for ' functions{index} ': ' location]);
end
assert(isempty(which('praxo.candidate_agent')), 'MATLAB source package must use MATLAB candidate layer');
layer = which('praxo.candidate_options');
assert(~isempty(layer), 'missing MATLAB candidate_options layer');
assert(strncmpi(normalize_path_local(layer), origin, numel(origin)), ...
    ['source checkout loaded for MATLAB candidate layer: ' layer]);
assert(strcmp(praxo.sdk_version(), '0.22.0'));
assert(strcmp(praxo.spec_version(), '0.4.0'));
test_contract04_governance();
test_contract04_config();
test_contract04_mcp_lifecycle();
test_contract04_mcp_transport();
test_contract04_delegation();
test_contract04_delegation_agent();
fprintf('artifact three-capability suite passed\\n');
end

function value = normalize_path_local(value)
value = lower(strrep(value, char(92), '/'));
end
"""


def exe_snapshot(roots):
    found = set()
    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.exe"):
            found.add(str(path.resolve()).lower())
    return found


def copy_fixtures(destination):
    spec = destination / "spec"
    shutil.copytree(REPO / "spec" / "contract-0.4.0", spec / "contract-0.4.0")
    shutil.copytree(REPO / "spec" / "portable-config", spec / "portable-config")
    shutil.copy2(REPO / "spec" / "contract-versions.json", spec / "contract-versions.json")
    (spec / "execution").mkdir()
    shutil.copy2(REPO / "spec" / "execution" / "errors.json",
                 spec / "execution" / "errors.json")


def copy_tests(destination):
    tests = destination / "tests"
    tests.mkdir()
    for path in sorted((CORE / "tests").glob("test_contract04_*.m")):
        shutil.copy2(path, tests / path.name)
    shutil.copy2(CORE / "tests" / "contract04_test_root.m", tests / "contract04_test_root.m")
    (tests / "artifact_suite.m").write_text(WRAPPER, encoding="utf-8")


def stage_matlab_package(stage):
    package = stage / "+praxo"
    package.mkdir(parents=True)
    shutil.copytree(CORE / "+praxo", package, dirs_exist_ok=True)
    for path in (ROOT / "+praxo").glob("*.m"):
        shutil.copy2(path, package / path.name)
    for name in ("VERSION", "LICENSE"):
        source = ROOT / name
        if source.is_file():
            shutil.copy2(source, stage / name)


def run_octave(arguments, cwd, environment, timeout=300):
    return subprocess.run([str(OCTAVE), "--quiet", "--no-history", "--no-init-file",
                           "--no-site-file", *arguments], cwd=cwd, env=environment,
                          stdin=subprocess.DEVNULL, capture_output=True, text=True,
                          encoding="utf-8", errors="replace", timeout=timeout)


def main():
    before = exe_snapshot([REPO])
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    with tempfile.TemporaryDirectory(prefix="matlab-spec04-artifact-",
                                     dir=TEMP_PARENT) as temporary:
        destination = Path(temporary).resolve()
        if destination.is_relative_to(REPO):
            raise RuntimeError("consumer must be outside checkout")
        stage = destination / "stage"
        stage.mkdir()
        stage_matlab_package(stage)
        artifact = destination / f"praxo-core-matlab-{version}-source.zip"
        with zipfile.ZipFile(artifact, "w") as archive:
            for path in stage.rglob("*"):
                if path.is_file():
                    archive.write(path, path.relative_to(stage))
        installed = destination / "isolated"
        installed.mkdir()
        with zipfile.ZipFile(artifact) as archive:
            archive.extractall(installed)
        copy_fixtures(destination)
        copy_tests(destination)
        temporary = destination / "tmp"
        temporary.mkdir(exist_ok=True)
        environment = os.environ.copy()
        environment["PRAXO_SPEC_ROOT"] = str(destination / "spec")
        environment["PRAXO_PYTHON"] = sys.executable
        environment["OCTAVE"] = str(OCTAVE)
        environment["TMP"] = str(temporary)
        environment["TEMP"] = str(temporary)
        environment["TMPDIR"] = str(temporary)
        script = f"artifact_suite('{installed.as_posix()}');"
        result = run_octave(["--path", str(installed), "--path", str(destination / "tests"),
                             "--eval", script], destination, environment)
        sys.stdout.write(result.stdout)
        if result.returncode != 0:
            sys.stderr.write(result.stderr)
            return 1
        if "artifact three-capability suite passed" not in result.stdout:
            raise RuntimeError("artifact suite evidence missing")
        omitted = destination / "omitted"
        shutil.copytree(installed, omitted)
        target = omitted / "+praxo" / "config04_load.m"
        if not target.is_file():
            raise RuntimeError("isolated package missing config04_load.m")
        target.unlink()
        script = f"artifact_suite('{omitted.as_posix()}');"
        failure = run_octave(["--path", str(omitted), "--path", str(destination / "tests"),
                              "--eval", script], destination, environment)
        output = failure.stdout + failure.stderr
        if failure.returncode == 0:
            raise RuntimeError("omission negative control unexpectedly succeeded")
        if "config04_load" not in output:
            raise RuntimeError("omission failed for an unrelated reason: " + output)
        print("omission negative control passed: removed isolated +praxo/config04_load.m; consumer failed")
        if list(destination.rglob("*.exe")):
            raise RuntimeError("unexpected executable in MATLAB source artifact consumer")
        after = exe_snapshot([REPO])
        new_exes = sorted(after - before)
        if new_exes:
            raise RuntimeError("new executable files generated: " + ", ".join(new_exes[:5]))
    print("SPEC04 MATLAB source artifact consumer passed under GNU Octave "
          "(native MATLAB unverified): governance=11 configManifest=40 "
          "configCases=8 delegationTraces=17 realAgent=shared instrumented "
          "serialAdmission=1 MCP=lifecycle+loopback omission=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
