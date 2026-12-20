import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent

SOURCES = [
    "candidate-validate.cob", "candidate-model.cob", "candidate-run.cob",
    "candidate-errors.cob", "candidate-project.cob", "execution.cob",
]

CONSUMER = r"""       >>source format free
identification division.
program-id. packaged-consumer.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "inputs.cpy".
01 pstate redefines px-user-data.
   05 ps-mode binary-long.
   05 ps-model-count binary-long.
copy "candidate.cpy".
procedure division.
    initialize px-options px-session px-prompt px-result
    initialize px-candidate-controls px-candidate-failure
    move low-values to px-user-data
    move "pack-model" to px-model-program
    move "pack-policy" to px-policy-program
    move "go" to px-prompt-text
    move 2 to px-prompt-length
    move 1 to px-cand-scope-provided
    move 0 to px-cand-scope-count
    move 0 to ps-mode
    call "praxo-run-candidate" using px-options px-candidate-controls
        px-session px-prompt px-result px-candidate-failure px-user-data
    end-call
    if px-result-error not = spaces
        display "FAIL allow error: " trim(px-result-error)
        move 1 to return-code
        stop run
    end-if
    if px-result-output(1:7) not = "allowed"
        display "FAIL allow output"
        move 1 to return-code
        stop run
    end-if
    if ps-model-count not = 1
        display "FAIL allow model access"
        move 1 to return-code
        stop run
    end-if
    initialize px-result px-candidate-failure
    move low-values to px-user-data
    move 1 to ps-mode
    call "praxo-run-candidate" using px-options px-candidate-controls
        px-session px-prompt px-result px-candidate-failure px-user-data
    end-call
    if px-cand-code not = "AGENT_POLICY_DENIED"
        display "FAIL deny code: " trim(px-cand-code)
        move 1 to return-code
        stop run
    end-if
    if ps-model-count not = 0
        display "FAIL deny model access"
        move 1 to return-code
        stop run
    end-if
    display "PACKAGED COBOL CONSUMER ALLOW+DENY OK"
    stop run.
end program packaged-consumer.

identification division.
program-id. pack-model recursive.
data division.
linkage section.
copy "callbacks.cpy".
copy "inputs.cpy".
01 pstate redefines px-user-data.
   05 ps-mode binary-long.
   05 ps-model-count binary-long.
procedure division using px-session px-response px-user-data px-status.
    add 1 to ps-model-count
    move "allowed" to px-answer
    move 7 to px-answer-length
    goback.
end program pack-model.

identification division.
program-id. pack-policy recursive.
data division.
linkage section.
copy "callbacks.cpy".
copy "inputs.cpy".
01 pstate redefines px-user-data.
   05 ps-mode binary-long.
   05 ps-model-count binary-long.
procedure division using px-action px-user-data px-status.
    if ps-mode = 1
        move "AGENT_POLICY_DENIED" to px-status
    end-if
    goback.
end program pack-policy.
"""


def resolve_compiler(value):
    found = shutil.which(value)
    if found:
        return Path(found).resolve()
    candidate = Path(value)
    if candidate.is_file():
        return candidate.resolve()
    return None


def environment(compiler, workspace):
    env = os.environ.copy()
    env["PATH"] = str(compiler.parent) + os.pathsep + env.get("PATH", "")
    toolchain = compiler.parent.parent
    if (toolchain / "config" / "default.conf").is_file():
        env.setdefault("COB_CONFIG_DIR", str(toolchain / "config"))
        env.setdefault("COB_COPY_DIR", str(toolchain / "copy"))
    env["TMP"] = str(workspace)
    env["TEMP"] = str(workspace)
    env.pop("COB_INCLUDE_PATH", None)
    return env


def run(command, cwd, env):
    completed = subprocess.run(
        command, cwd=cwd, env=env, check=False, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, timeout=300,
    )
    if completed.returncode != 0:
        print((completed.stdout or "") + (completed.stderr or ""))
        raise SystemExit("packaged consumer command failed: "
                         + " ".join(str(part) for part in command))
    return completed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=os.environ.get("COBC", "cobc"))
    parser.add_argument("--keep", action="store_true")
    args = parser.parse_args()
    compiler = resolve_compiler(args.compiler)
    if compiler is None:
        print("BLOCKED: GnuCOBOL compiler not found for packaged consumer")
        return 0
    workspace = Path(tempfile.mkdtemp(prefix="praxo-cobol-consumer-"))
    try:
        staged_copy = workspace / "copy"
        staged_src = workspace / "src"
        shutil.copytree(ROOT / "copy", staged_copy)
        shutil.copytree(ROOT / "src", staged_src)
        consumer = workspace / "consumer.cob"
        consumer.write_text(CONSUMER, encoding="utf-8")
        combined = workspace / "consumer-combined.cob"
        parts = [consumer.read_text(encoding="utf-8")]
        for name in SOURCES:
            parts.append((staged_src / name).read_text(encoding="utf-8"))
        combined.write_text("\n".join(parts), encoding="utf-8")
        executable = workspace / ("consumer.exe" if os.name == "nt" else "consumer")
        env = environment(compiler, workspace)
        build = run(
            [str(compiler), "-x", "-free", "-I", str(staged_copy),
             "-o", str(executable), str(combined)],
            workspace, env,
        )
        result = run([str(executable)], workspace, env)
        output = ((build.stdout or "") + (build.stderr or "")
                  + (result.stdout or "") + (result.stderr or ""))
        print(output.strip())
        if "PACKAGED COBOL CONSUMER ALLOW+DENY OK" not in output:
            raise SystemExit("packaged consumer did not complete allow+deny")
        print("packaged consumer: allow ok; deny ok; isolated artifact "
              + str(staged_copy))
    finally:
        if args.keep:
            print("packaged consumer workspace: " + str(workspace))
        else:
            shutil.rmtree(workspace, ignore_errors=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
