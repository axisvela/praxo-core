import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parent.parent
CORE = ROOT.parent / "matlab-octave-core"

CONSUMER = """function consumer_main()
assert(strcmp(praxo.sdk_version(), '0.13.0'));
assert(strcmp(praxo.spec_version(), '0.3.0'));
state = struct('effects', 0, 'calls', 0);
options = options_for(@allow_policy, @next_model, @record_invoke);
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode), result.errorCode);
assert(strcmp(result.output, 'done'));
assert(state.effects == 1);
state.effects = 0;
state.calls = 0;
options = options_for(@deny_policy, @next_model, @record_invoke);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_POLICY_DENIED'));
assert(strcmp(result.failure.operation, 'policy.authorize'));
assert(state.effects == 0);
fprintf('allow: effects=1\\n');
fprintf('deny: policy rejected; effects=0\\n');
    function options = options_for(policy, model, invoke)
    tool = struct('name', 'record', 'description', 'record', 'invoke', invoke);
    options = praxo.candidate_options(model, 'policy', policy, ...
        'scope', {'record'}, 'tools', {tool});
    end
    function response = next_model(~)
    state.calls = state.calls + 1;
    if state.calls == 1
        call = struct('id', 'c1', 'name', 'record', ...
            'arguments', praxo.parse_json('{}'));
        response = struct('content', '', 'toolCalls', {{call}});
    else
        response = struct('content', 'done');
    end
    end
    function value = record_invoke(~)
    state.effects = state.effects + 1;
    value = praxo.parse_json('"recorded"');
    end
    function decision = allow_policy(~)
    decision = struct('allowed', true, 'reason', 'ok');
    end
    function decision = deny_policy(action)
    if strcmp(action.kind, 'tool.invoke')
        decision = struct('allowed', false, 'reason', 'denied');
    else
        decision = struct('allowed', true, 'reason', 'ok');
    end
    end
end
"""


def stage_package(stage):
    package = stage / "+praxo"
    package.mkdir(parents=True)
    for path in (CORE / "+praxo").glob("*.m"):
        shutil.copyfile(path, package / path.name)
    for path in (ROOT / "+praxo").glob("*.m"):
        shutil.copyfile(path, package / path.name)
    (stage / "consumer_main.m").write_text(CONSUMER, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--octave", default=os.environ.get("OCTAVE", "octave-cli"))
    args = parser.parse_args()
    executable = shutil.which(args.octave)
    if not executable:
        parser.error("Octave CLI not found; set OCTAVE or pass --octave")
    with tempfile.TemporaryDirectory() as base:
        stage = Path(base) / "package"
        stage.mkdir()
        stage_package(stage)
        artifact = Path(base) / "praxo-core-0.13.0.zip"
        with zipfile.ZipFile(artifact, "w") as archive:
            for path in stage.rglob("*"):
                if path.is_file():
                    archive.write(path, path.relative_to(stage))
        isolated = Path(base) / "consumer"
        isolated.mkdir()
        with zipfile.ZipFile(artifact) as archive:
            archive.extractall(isolated)
        environment = os.environ.copy()
        environment.pop("PRAXO_PYTHON", None)
        subprocess.run([executable, "--quiet", "--no-history", "--no-init-file",
                        "--no-site-file", "--path", str(isolated),
                        "--eval", "consumer_main"],
                       cwd=isolated, env=environment, check=True, timeout=120)


if __name__ == "__main__":
    main()
