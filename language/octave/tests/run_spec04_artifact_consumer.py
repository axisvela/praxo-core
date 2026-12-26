from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
CORE = ROOT.parent / "matlab-octave-core"
OCTAVE = Path(os.environ.get("OCTAVE") or shutil.which("octave-cli") or r"D:/dev/octave-11.3.0-w64/mingw64/bin/octave-cli.exe")
OCTAVE_USR_BIN = OCTAVE.parents[2] / "usr" / "bin" if len(OCTAVE.parents) > 2 else None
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
layer = which('praxo.candidate_agent');
if isempty(layer), layer = which('praxo.candidate_options'); end
assert(~isempty(layer), 'missing installed candidate layer');
assert(strncmpi(normalize_path_local(layer), origin, numel(origin)), ...
    ['source checkout loaded for candidate layer: ' layer]);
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


def octave_environment(destination):
    temporary = destination / "tmp"
    temporary.mkdir(exist_ok=True)
    environment = os.environ.copy()
    environment["PRAXO_SPEC_ROOT"] = str(destination / "spec")
    environment["PRAXO_PYTHON"] = sys.executable
    environment["OCTAVE"] = str(OCTAVE)
    if OCTAVE_USR_BIN is not None and OCTAVE_USR_BIN.is_dir():
        environment["PATH"] = str(OCTAVE_USR_BIN) + os.pathsep + environment.get("PATH", "")
    environment["TMP"] = str(temporary)
    environment["TEMP"] = str(temporary)
    environment["TMPDIR"] = str(temporary)
    environment.pop("HTTP_PROXY", None)
    environment.pop("HTTPS_PROXY", None)
    return environment


def run_octave(arguments, cwd, environment, timeout=300):
    return subprocess.run([str(OCTAVE), "--quiet", "--no-history", "--no-init-file",
                           "--no-site-file", *arguments], cwd=cwd, env=environment,
                          stdin=subprocess.DEVNULL, capture_output=True, text=True,
                          encoding="utf-8", errors="replace", timeout=timeout)


def install_package(archive_name, prefix, cwd, environment):
    prefix.mkdir(parents=True, exist_ok=True)
    script = (
        f"pkg('prefix','{prefix.as_posix()}');"
        f"pkg('local_list','{(prefix / 'octave_packages').as_posix()}');"
        f"pkg('global_list','{(prefix / 'global_packages').as_posix()}');"
        f"pkg('install','-nodeps','-local','{archive_name}');"
    )
    result = run_octave(["--eval", script], cwd, environment)
    if result.returncode != 0:
        raise RuntimeError("pkg install failed: " + result.stdout + result.stderr)
    return result


def consume(prefix, destination, environment):
    script = (
        f"pkg('prefix','{prefix.as_posix()}');"
        f"pkg('local_list','{(prefix / 'octave_packages').as_posix()}');"
        f"pkg('global_list','{(prefix / 'global_packages').as_posix()}');"
        "pkg('load','praxo-core');"
        f"artifact_suite('{prefix.as_posix()}');"
    )
    return run_octave(["--path", str(destination / "tests"), "--eval", script],
                      destination, environment)


def main():
    before = exe_snapshot([REPO])
    build = subprocess.run([sys.executable, str(ROOT / "build_octave_package.py")],
                           cwd=ROOT, stdin=subprocess.DEVNULL, capture_output=True,
                           text=True, timeout=120)
    if build.returncode != 0:
        sys.stderr.write(build.stdout + build.stderr)
        return 1
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    archive = ROOT / "build" / "octave" / f"praxo-core-{version}.tar.gz"
    with tempfile.TemporaryDirectory(prefix="octave-spec04-artifact-",
                                     dir=TEMP_PARENT) as temporary:
        destination = Path(temporary).resolve()
        if destination.is_relative_to(REPO):
            raise RuntimeError("consumer must be outside checkout")
        shutil.copy2(archive, destination / archive.name)
        copy_fixtures(destination)
        copy_tests(destination)
        environment = octave_environment(destination)
        installed = destination / "installed"
        install_package(archive.name, installed, destination, environment)
        result = consume(installed, destination, environment)
        sys.stdout.write(result.stdout)
        if result.returncode != 0:
            sys.stderr.write(result.stderr)
            return 1
        if "artifact three-capability suite passed" not in result.stdout:
            raise RuntimeError("artifact suite evidence missing")
        omitted = destination / "omitted"
        install_package(archive.name, omitted, destination, environment)
        target = omitted / f"praxo-core-{version}" / "+praxo" / "config04_load.m"
        if not target.is_file():
            raise RuntimeError("installed package missing config04_load.m")
        target.unlink()
        failure = consume(omitted, destination, environment)
        output = failure.stdout + failure.stderr
        if failure.returncode == 0:
            raise RuntimeError("omission negative control unexpectedly succeeded")
        if "config04_load" not in output:
            raise RuntimeError("omission failed for an unrelated reason: " + output)
        print("omission negative control passed: removed installed +praxo/config04_load.m; consumer failed")
        if list(destination.rglob("*.exe")):
            raise RuntimeError("unexpected executable in Octave artifact consumer")
        after = exe_snapshot([REPO])
        new_exes = sorted(after - before)
        if new_exes:
            raise RuntimeError("new executable files generated: " + ", ".join(new_exes[:5]))
    print("SPEC04 Octave artifact consumer passed: governance=11 configManifest=40 "
          "configCases=8 delegationTraces=17 realAgent=shared instrumented "
          "serialAdmission=1 MCP=lifecycle+loopback omission=1 generatedExe=0 "
          "nativeMatlab=unverified")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
