import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent


def resolve(env_name, default, suffixes=()):
    value = os.environ.get(env_name, default)
    found = shutil.which(value)
    if found:
        return found
    candidate = Path(value)
    if candidate.is_file():
        return str(candidate)
    for suffix in suffixes:
        path = Path(default + suffix)
        if path.is_file():
            return str(path)
    return None


def run_command(command, cwd):
    if os.name == "nt" and command[0].lower().endswith((".cmd", ".bat")):
        command = ["cmd", "/d", "/c"] + command
    return subprocess.run(command, cwd=cwd, check=True)


CONSUMER = r"""
-module(praxo_consumer).

-export([run/0]).

allow(_Action) ->
    #{allowed => true, reason => <<>>}.

deny(_Action) ->
    #{allowed => false, reason => <<"denied">>}.

session() ->
    praxo_models:session(<<"packaged-consumer">>).

model(_Request) ->
    put(model_accessed, true),
    {ok, praxo_models:response(praxo_models:message_assistant(<<"allowed">>)),
        praxo_agent:failing_model()}.

run() ->
    io:format("MODULE_PATH=~s~n", [code:which(praxo_candidate)]),
    put(model_accessed, false),
    Allow = praxo_candidate:set_scope(
        (praxo_candidate:new_options(fun model/1))#{policy => fun allow/1},
        []
    ),
    {ok, AllowResult, _} = praxo_candidate:run(Allow, session(), <<"go">>),
    <<"allowed">> = maps:get(output, AllowResult),
    true = get(model_accessed),
    put(model_accessed, false),
    Deny = praxo_candidate:set_scope(
        (praxo_candidate:new_options(fun model/1))#{policy => fun deny/1},
        []
    ),
    {error, DenyFailure, _} = praxo_candidate:run(Deny, session(), <<"go">>),
    <<"AGENT_POLICY_DENIED">> = maps:get(code, DenyFailure),
    false = get(model_accessed),
    io:format("packaged consumer allow+deny ok~n").
"""


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--keep", action="store_true")
    args = parser.parse_args()
    erl = resolve("ERL", "erl")
    erlc = resolve("ERLC", "erlc")
    rebar3 = resolve("REBAR3", "rebar3", (".cmd", ".bat"))
    if not erl or not erlc or not rebar3:
        raise SystemExit("erl, erlc and rebar3 are required on PATH or via ERL, ERLC and REBAR3")
    run_command([rebar3, "compile"], ROOT)
    staged = ROOT / "_build" / "default" / "lib" / "praxo_core" / "ebin"
    if not staged.is_dir():
        raise SystemExit("missing rebar3 build output: " + str(staged))
    workspace = Path(tempfile.mkdtemp(prefix="praxo-erlang-consumer-"))
    try:
        deploy = workspace / "deploy" / "praxo_core"
        shutil.copytree(staged, deploy / "ebin")
        source = workspace / "praxo_consumer.erl"
        source.write_text(CONSUMER, encoding="utf-8")
        consumer_ebin = workspace / "consumer" / "ebin"
        consumer_ebin.mkdir(parents=True)
        subprocess.run([erlc, "-o", str(consumer_ebin), str(source)], cwd=workspace, check=True)
        environment = dict(os.environ)
        environment.pop("ERL_LIBS", None)
        result = subprocess.run(
            [
                erl,
                "-noshell",
                "-pa",
                str(deploy / "ebin"),
                "-pa",
                str(consumer_ebin),
                "-eval",
                "praxo_consumer:run().",
                "-s",
                "init",
                "stop",
            ],
            cwd=workspace,
            env=environment,
            check=True,
            capture_output=True,
            text=True,
            timeout=120,
        )
        output = (result.stdout or "") + (result.stderr or "")
        print(output.strip())
        if "packaged consumer allow+deny ok" not in output:
            raise SystemExit("packaged consumer did not complete allow+deny")
        module_path = None
        for line in output.splitlines():
            if line.startswith("MODULE_PATH="):
                module_path = line.split("=", 1)[1].strip()
        if module_path is None:
            raise SystemExit("packaged consumer did not report the loaded module path")
        if not Path(module_path).resolve().is_relative_to(workspace.resolve()):
            raise SystemExit("packaged consumer loaded a module outside the staged artifact: " + module_path)
        print("packaged consumer: allow ok; deny ok; isolated artifact " + str(deploy / "ebin"))
    finally:
        if args.keep:
            print("packaged consumer workspace: " + str(workspace))
        else:
            shutil.rmtree(workspace, ignore_errors=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
