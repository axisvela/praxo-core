module spec05suite

import os
import praxo
import x.json2

fn cor_scenario(name string, data json2.Any) json2.Any {
	match name {
		'concurrent_runs' { return cor_concurrent_runs(data) }
		'same_action' { return cor_same_action(data) }
		'delegation_fan_in' { return cor_delegation_fan_in(data) }
		'worker_retry_resume' { return cor_worker_retry_resume(data) }
		'human_vs_policy' { return cor_human_vs_policy(data) }
		'effect_unknown' { return cor_effect_unknown(data) }
		'otel_off' { return cor_otel_off(data) }
		'forged_identity' { return cor_forged_identity(data) }
		'duplicate_events' { return cor_duplicate_events(data) }
		'kelivela_cancel' { return cor_kelivela_cancel(data) }
		'cross_language_model' { return cor_cross_language_model(data) }
		'sampling_unknown' { return cor_sampling_unknown(data) }
		'otlp_payload' { return cor_otlp_payload(data) }
		'missing_context' { return cor_missing_context(data) }
		'identity_separation' { return cor_identity_separation(data) }
		'epoch_change' { return cor_epoch_change(data) }
		'nomivela_evidence' { return cor_nomivela_evidence(data) }
		'eidovela_profiles' { return cor_eidovela_profiles(data) }
		'ontovela_twin_agent' { return cor_ontovela_twin_agent(data) }
		'bitemporal_versions' { return cor_bitemporal_versions(data) }
		'approval_state_change' { return cor_approval_state_change(data) }
		'state_kind_effect' { return cor_state_kind_effect(data) }
		'world_ingest' { return cor_world_ingest(data) }
		'trace_vs_world' { return cor_trace_vs_world(data) }
		else { panic('SPEC05 unknown cor scenario: ' + name) }
	}
}

fn s05_run_cor() int {
	root := spec_root05()
	text := os.read_file(root + '/contract-0.5.0/cor.json') or { panic(err) }
	fixture := praxo.parse_json(text) or { panic(err) }
	check05((praxo.get_string(fixture, 'specVersion') or { '' }) == '0.5.0', 'cor specVersion')
	cases := praxo.get_array(fixture, 'cases')
	check05(cases.len > 0, 'cor cases not empty')
	mut total := 0
	for case_value in cases {
		case_id := praxo.get_string(case_value, 'id') or { '?' }
		scenario := praxo.get_string(case_value, 'scenario') or { panic('missing scenario') }
		mut data := praxo.get(case_value, 'input') or { json2.null }
		if data is json2.Null {
			data = s05_obj({})
		}
		expected := praxo.get(case_value, 'expect') or { panic('missing expect') }
		actual := cor_scenario(scenario, data)
		if !praxo.json_equals(actual, expected) {
			panic('SPEC05 cor ${case_id} mismatch: actual=${praxo.encode_json(actual)} expected=${praxo.encode_json(expected)}')
		}
		total++
	}
	return total
}

pub fn run_all05() {
	check05(praxo.correlation_spec_version == '0.5.0', 'spec version')
	check05(praxo.correlation_invalid_code == 'AGENT_CORRELATION_INVALID', 'invalid code')
	check05(praxo.correlation_conflict_code == 'AGENT_CORRELATION_CONFLICT', 'conflict code')
	vector_count := s05_run_vectors()
	check05(vector_count == 56, 'vector count')
	cor_count := s05_run_cor()
	check05(cor_count == 24, 'cor scenario count')
	run_lifecycle05()
	println('SPEC05 V vectors=${vector_count} cor=${cor_count}')
	println('SPEC05-V-PASS vectors=56 cor=24 token=spec05-v-all-suites-passed')
}
