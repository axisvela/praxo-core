module spec05suite

import os
import praxo
import x.json2

fn check05(condition bool, message string) {
	if !condition {
		panic('SPEC05 check failed: ' + message)
	}
}

fn spec_root05() string {
	configured := os.getenv('PRAXO_SPEC_ROOT')
	if configured != '' {
		if os.exists(configured + '/contract-0.5.0/correlation.json') {
			return configured
		}
		if os.exists(configured + '/spec/contract-0.5.0/correlation.json') {
			return configured + '/spec'
		}
		panic('configured PRAXO_SPEC_ROOT missing contract-0.5.0: ${configured}')
	}
	mut current := os.getwd()
	for _ in 0 .. 10 {
		if os.exists(current + '/spec/contract-0.5.0/correlation.json') {
			return current + '/spec'
		}
		if os.exists(current + '/contract-0.5.0/correlation.json') {
			return current
		}
		parent := os.dir(current)
		if parent == current {
			break
		}
		current = parent
	}
	panic('active 0.5.0 spec fixtures not found from ${os.getwd()}')
}

fn s05_fail(code string) json2.Any {
	mut out := map[string]json2.Any{}
	out['ok'] = json2.Any(false)
	out['code'] = json2.Any(code)
	return json2.Any(out)
}

type S05Op = fn (json2.Any) !json2.Any

fn s05_invoke(op S05Op, input json2.Any) json2.Any {
	mut out := map[string]json2.Any{}
	value := op(input) or {
		out['ok'] = json2.Any(false)
		out['code'] = json2.Any(err.msg())
		return json2.Any(out)
	}
	out['ok'] = json2.Any(true)
	out['result'] = value
	return json2.Any(out)
}

fn s05_dispatch_case(op string, input json2.Any) json2.Any {
	match op {
		'validate' { return s05_invoke(praxo.correlation_validate, input) }
		'start_run' { return s05_invoke(praxo.correlation_start_run, input) }
		'start_action' { return s05_invoke(praxo.correlation_start_action, input) }
		'start_attempt' { return s05_invoke(praxo.correlation_start_attempt, input) }
		'authorize_retry' { return s05_invoke(praxo.correlation_authorize_retry, input) }
		'resume_run' { return s05_invoke(praxo.correlation_resume_run, input) }
		'add_causal_link' { return s05_invoke(praxo.correlation_add_causal_link, input) }
		'add_domain_ref' { return s05_invoke(praxo.correlation_add_domain_ref, input) }
		'resolve_context' { return s05_invoke(praxo.correlation_resolve_context, input) }
		'project' { return s05_invoke(praxo.correlation_project, input) }
		'validate_traceparent' { return s05_invoke(praxo.correlation_validate_traceparent, input) }
		'format_traceparent' { return s05_invoke(praxo.correlation_format_traceparent, input) }
		'validate_tracestate' { return s05_invoke(praxo.correlation_validate_tracestate, input) }
		'encode_observation' { return s05_invoke(praxo.correlation_encode_observation, input) }
		'decode_observation' { return s05_invoke(praxo.correlation_decode_observation, input) }
		'encode_envelope' { return s05_invoke(praxo.correlation_encode_envelope, input) }
		'decode_envelope' { return s05_invoke(praxo.correlation_decode_envelope, input) }
		'encode_worker' { return s05_invoke(praxo.correlation_encode_worker, input) }
		'decode_worker' { return s05_invoke(praxo.correlation_decode_worker, input) }
		'encode_mcp_meta' { return s05_invoke(praxo.correlation_encode_mcp_meta, input) }
		'decode_mcp_meta' { return s05_invoke(praxo.correlation_decode_mcp_meta, input) }
		'adopt_worker_context' { return s05_invoke(praxo.correlation_adopt_worker_context, input) }
		'adopt_mcp_context' { return s05_invoke(praxo.correlation_adopt_mcp_context, input) }
		'map_ref' { return s05_invoke(praxo.correlation_map_ref, input) }
		'map_nomivela_evidence' { return s05_invoke(praxo.correlation_map_nomivela_evidence, input) }
		'map_eidovela_context' { return s05_invoke(praxo.correlation_map_eidovela_context, input) }
		'map_symbivela_record' { return s05_invoke(praxo.correlation_map_symbivela_record, input) }
		'map_rheovela_record' { return s05_invoke(praxo.correlation_map_rheovela_record, input) }
		'map_aegivela_record' { return s05_invoke(praxo.correlation_map_aegivela_record, input) }
		'map_harmovela_envelope' { return s05_invoke(praxo.correlation_map_harmovela_envelope, input) }
		'map_ontovela_assertion' { return s05_invoke(praxo.correlation_map_ontovela_assertion, input) }
		'map_ontovela_effect' { return s05_invoke(praxo.correlation_map_ontovela_effect, input) }
		'map_kelivela_record' { return s05_invoke(praxo.correlation_map_kelivela_record, input) }
		else { panic('SPEC05 unknown vector op: ' + op) }
	}
}

fn s05_run_vectors() int {
	root := spec_root05()
	files := [
		'contract-0.5.0/correlation.json',
		'contract-0.5.0/propagation.json',
		'contract-0.5.0/mapping.json',
	]
	mut total := 0
	for relative in files {
		text := os.read_file(root + '/' + relative) or { panic(err) }
		fixture := praxo.parse_json(text) or { panic(err) }
		version := praxo.get_string(fixture, 'specVersion') or { '' }
		check05(version == '0.5.0', 'vector specVersion ' + relative)
		cases := praxo.get_array(fixture, 'cases')
		check05(cases.len > 0, 'cases not empty ' + relative)
		for case_value in cases {
			case_map := praxo.as_object(case_value)
			_ = case_map
			case_id := praxo.get_string(case_value, 'id') or { '?' }
			op := praxo.get_string(case_value, 'op') or { panic('missing op') }
			input := praxo.get(case_value, 'input') or { json2.null }
			expected := praxo.get(case_value, 'expect') or { panic('missing expect') }
			actual := s05_dispatch_case(op, input)
			if !praxo.json_equals(actual, expected) {
				panic('SPEC05 vector ${case_id} mismatch: actual=${praxo.encode_json(actual)} expected=${praxo.encode_json(expected)}')
			}
			total++
		}
	}
	return total
}
