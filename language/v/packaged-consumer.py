from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent

CONSUMER = r'''module main

import candidate
import praxo
import x.json2

fn fixture_model(target string) &praxo.Model {
	return praxo.callback_model(fn [target] (request praxo.Request) !praxo.Response {
		last := request.messages[request.messages.len - 1]
		if last.role == praxo.role_tool {
			return praxo.response(praxo.message_assistant('recorded', []praxo.ToolCall{}),
				praxo.usage(0, 0))
		}
		return praxo.response(praxo.message_assistant('', [
			praxo.tool_call('record-1', 'record', {'target': json2.Any(target)}),
		]), praxo.usage(0, 0))
	})
}

fn run_case(target string) (string, int, string) {
	mut tool := praxo.func_tool('record', 'Record a target.')
	tool.invoke = fn (_arguments map[string]json2.Any) json2.Any {
		return json2.Any('recorded')
	}
	mut options := praxo.agent_options(fixture_model(target))
	options.tools = [tool]
	options.policy_action = fn [target] (action praxo.Action) praxo.Decision {
		if action.kind == 'model.generate' {
			return praxo.decision(true, '')
		}
		if action.kind == 'tool.invoke' {
			allowed := action.tool_name == 'record'
				&& (praxo.as_string(action.arguments['target'] or { json2.null }) or { '' }) == 'public'
			return praxo.decision(allowed, 'only public targets are permitted')
		}
		return praxo.decision(false, 'unsupported action')
	}
	governed := candidate.assemble_candidate(options, candidate.candidate_controls([
		'record'], false, false)) or { return '', 0, err.msg() }
	result := governed.run(praxo.session('consumer-${target}', []praxo.Message{}),
		'Record the requested target.') or { return '', tool.calls, err.msg() }
	return result.output, tool.calls, ''
}

fn main() {
	output, calls, failure := run_case('public')
	if failure != '' || output != 'recorded' || calls != 1 {
		eprintln('allow verification failed: output=${output} effects=${calls} error=${failure}')
		exit(1)
	}
	println('allow: recorded; effects=1')

	denied_output, denied_calls, denied_failure := run_case('private')
	if !denied_failure.starts_with('AGENT_POLICY_DENIED') || denied_calls != 0 {
		eprintln('deny verification failed: output=${denied_output} effects=${denied_calls} error=${denied_failure}')
		exit(1)
	}
	println('deny: policy rejected; effects=0')
}
'''


DEFAULT_KELIVELA = Path("D:/profile/code/axis-vela/kelivela-open/sdk/v")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--v", default=os.environ.get("V_BIN", "v"))
    parser.add_argument("--kelivela", default=os.environ.get("KELIVELA_V", str(DEFAULT_KELIVELA)))
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="praxo-v-consumer-") as temp_name:
        temp = Path(temp_name)
        shutil.copytree(ROOT / "praxo", temp / "praxo")
        shutil.copytree(ROOT / "candidate", temp / "candidate")
        source = temp / "consumer.v"
        source.write_text(CONSUMER, encoding="utf-8", newline="\n")
        binary = temp / ("consumer.exe" if os.name == "nt" else "consumer")
        search_path = f"@vlib|{temp}"
        if Path(args.kelivela).is_dir():
            search_path = f"{search_path}|{args.kelivela}"
        build = subprocess.run(
            [args.v, "-path", search_path, "-o", str(binary), str(source)],
            cwd=temp,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=600,
        )
        if build.returncode != 0:
            sys.stderr.write(build.stdout)
            sys.stderr.write(build.stderr)
            print("packaged consumer build failed", file=sys.stderr)
            return 1
        run = subprocess.run(
            [str(binary)],
            cwd=temp,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=120,
        )
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            print("packaged consumer run failed", file=sys.stderr)
            return 1
        if "allow: recorded; effects=1" not in run.stdout:
            print("packaged consumer allow result missing", file=sys.stderr)
            return 1
        if "deny: policy rejected; effects=0" not in run.stdout:
            print("packaged consumer deny result missing", file=sys.stderr)
            return 1
        print("packaged consumer: isolated allow+deny passed")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
