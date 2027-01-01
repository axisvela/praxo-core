module spec05suite

import praxo
import x.json2

fn cor_concurrent_runs(data json2.Any) json2.Any {
	rows := s05_arr(data, 'runs')
	mut run_ids := []json2.Any{}
	mut action_ids := []json2.Any{}
	mut attempt_ids := []json2.Any{}
	mut sessions := []json2.Any{}
	mut run_seen := map[string]bool{}
	mut attempt_seen := map[string]bool{}
	mut distinct := true
	for row in rows {
		run_input := s05_str(row, 'id')
		session := s05_str(row, 'session')
		action_name := s05_str(row, 'action')
		attempt_name := s05_str(row, 'attempt')
		snap := s05_start_run(json2.null, run_input, json2.Any(session))
		action := s05_start_action(snap, action_name)
		attempt := s05_start_attempt(action, attempt_name)
		run_id := s05_str(attempt, 'runId')
		action_id := s05_str(attempt, 'actionId')
		attempt_id := s05_str(attempt, 'attemptId')
		session_value := s05_str(attempt, 'sessionId')
		run_ids << json2.Any(run_id)
		action_ids << json2.Any(action_id)
		attempt_ids << json2.Any(attempt_id)
		sessions << json2.Any(session_value)
		if run_id in run_seen || attempt_id in attempt_seen {
			distinct = false
		}
		run_seen[run_id] = true
		attempt_seen[attempt_id] = true
	}
	return s05_obj({
		'runIds':     json2.Any(run_ids)
		'actionIds':  json2.Any(action_ids)
		'attemptIds': json2.Any(attempt_ids)
		'sessions':   json2.Any(sessions)
		'distinct':   json2.Any(distinct)
	})
}

fn cor_same_action(_data json2.Any) json2.Any {
	snap := s05_start_run(json2.null, 'run-1', json2.null)
	action := s05_start_action(snap, 'action-1')
	mut first := s05_start_attempt(action, 'att-1')
	first_link := s05_obj({
		'type':   json2.Any('evaluated-by')
		'target': s05_ref('aegivela', 'policyEvaluation', 'eval-1')
	})
	first = s05_add_causal_link(first, first_link)
	mut second := s05_start_attempt(first, 'att-2')
	second_link := s05_obj({
		'type':   json2.Any('evaluated-by')
		'target': s05_ref('aegivela', 'policyEvaluation', 'eval-2')
	})
	second = s05_add_causal_link(second, second_link)
	mut evaluation_ids := []json2.Any{}
	for link in s05_arr(second, 'causalLinks') {
		target := praxo.get(link, 'target') or { json2.null }
		evaluation_ids << json2.Any(s05_str(target, 'id'))
	}
	return s05_obj({
		'actionId':      json2.Any(s05_str(second, 'actionId'))
		'attemptIds':    json2.Any([json2.Any(s05_str(first, 'attemptId')), json2.Any(s05_str(second, 'attemptId'))])
		'evaluationIds': json2.Any(evaluation_ids)
	})
}

fn cor_delegation_fan_in(data json2.Any) json2.Any {
	root_id := s05_str(data, 'root')
	children_ids := s05_arr(data, 'children')
	root := s05_start_run(json2.null, root_id, json2.null)
	mut children := []json2.Any{}
	for child_name in children_ids {
		name := praxo.as_string(child_name) or { '' }
		children << s05_start_run(root, name, json2.null)
	}
	mut joined := root
	for child in children {
		link := s05_obj({
			'type':   json2.Any('links-run')
			'target': s05_ref('praxo-core', 'run', s05_str(child, 'runId'))
		})
		joined = s05_add_causal_link(joined, link)
	}
	mut parent_ids := []json2.Any{}
	mut root_ids := []json2.Any{}
	for child in children {
		parent_ids << json2.Any(s05_str(child, 'parentRunId'))
		root_ids << json2.Any(s05_str(child, 'rootRunId'))
	}
	mut join_targets := []json2.Any{}
	for link in s05_arr(joined, 'causalLinks') {
		target := praxo.get(link, 'target') or { json2.null }
		join_targets << json2.Any(s05_str(target, 'id'))
	}
	return s05_obj({
		'parentRunIds': json2.Any(parent_ids)
		'rootRunIds':   json2.Any(root_ids)
		'joinTargets':  json2.Any(join_targets)
	})
}

fn cor_worker_retry_resume(_data json2.Any) json2.Any {
	parent_input := s05_obj({
		'runId':     json2.Any('run-parent')
		'rootRunId': json2.Any('run-parent')
		'sessionId': json2.Any('sess-1')
		'scopeRef':  s05_ref_verified('host', 'scope', 'scope-1', true)
		'attemptId': json2.Any('attempt-old')
	})
	parent := s05_validate(parent_input)
	encoded := s05_encode_worker(parent)
	adopted := s05_adopt_worker(encoded, 'run-worker')
	action := s05_start_action(adopted, 'action-worker')
	attempt := s05_start_attempt(action, 'att-worker')
	checkpoint := s05_ref('store', 'checkpoint', 'ckpt-w')
	resumed := s05_resume_run(attempt, 'run-worker-resumed', checkpoint)
	link_types := s05_link_types(s05_arr(adopted, 'causalLinks'))
	resumed_types := s05_link_types(s05_arr(resumed, 'causalLinks'))
	return s05_obj({
		'localRun':           json2.Any(s05_str(adopted, 'runId'))
		'localRoot':          json2.Any(s05_str(adopted, 'rootRunId'))
		'attemptIdPreserved': json2.Any(s05_has_key(adopted, 'attemptId'))
		'linkTypes':          json2.Any(link_types)
		'resumedRun':         json2.Any(s05_str(resumed, 'runId'))
		'resumedTypes':       json2.Any(resumed_types)
		'oldAttemptVisible':  json2.Any(s05_has_key(resumed, 'attemptId'))
	})
}

fn cor_human_vs_policy(_data json2.Any) json2.Any {
	mut snap := s05_start_run(json2.null, 'run-1', json2.null)
	links := [
		s05_obj({
			'type':   json2.Any('authorized-by')
			'target': s05_ref('aegivela', 'policyDecision', 'dec-1')
		}),
		s05_obj({
			'type':   json2.Any('approved-by')
			'target': s05_ref('symbivela', 'approval', 'appr-1')
		}),
		s05_obj({
			'type':   json2.Any('human-decided-by')
			'target': s05_ref('symbivela', 'humanDecision', 'hd-1')
		}),
	]
	for link in links {
		snap = s05_add_causal_link(snap, link)
	}
	causal := s05_arr(snap, 'causalLinks')
	return s05_obj({
		'linkTypes':   json2.Any(s05_link_types(causal))
		'targetTypes': json2.Any(s05_link_target_types(causal))
	})
}

fn cor_effect_unknown(_data json2.Any) json2.Any {
	unknown_input := s05_obj({
		'effectCertainty': json2.Any('unknown')
	})
	reconciled_input := s05_obj({
		'effectCertainty':       json2.Any('unknown')
		'reconciled':            json2.Any(true)
		'effectConfirmedAbsent': json2.Any(true)
	})
	committed_input := s05_obj({
		'effectCertainty': json2.Any('committed')
	})
	return s05_obj({
		'unknown':    s05_authorize_retry(unknown_input)
		'reconciled': s05_authorize_retry(reconciled_input)
		'committed':  s05_authorize_retry(committed_input)
	})
}

fn cor_otel_off(_data json2.Any) json2.Any {
	baggage_headers := s05_obj({
		'baggage': json2.Any('tenant=secret')
	})
	missing := s05_decode_observation_code(baggage_headers)
	mut snap := s05_start_run(json2.null, 'run-1', json2.null)
	link := s05_obj({
		'type':   json2.Any('observes')
		'target': s05_ref('kelivela', 'receipt', 'r-1')
	})
	snap = s05_add_causal_link(snap, link)
	return s05_obj({
		'missingTrace':        json2.Any(missing)
		'linkCount':           json2.Any(f64(s05_arr(snap, 'causalLinks').len))
		'observationRequired': json2.Any(false)
	})
}

fn cor_forged_identity(_data json2.Any) json2.Any {
	unknown_input := s05_obj({
		'runId':   json2.Any('run-1')
		'tenantId': json2.Any('forged')
	})
	unknown := s05_validate_code(unknown_input)
	trace_input := s05_obj({
		'traceparent': json2.Any('00-00000000000000000000000000000000-1111111111111111-01')
	})
	forged_trace := s05_decode_observation_code(trace_input)
	ref_input := s05_obj({
		'source':   json2.Any('host')
		'type':     json2.Any('scope')
		'id':       json2.Any('scope-1')
		'verified': json2.Any(true)
	})
	ref := s05_validate_ref(ref_input, true)
	decoded_input := s05_obj({
		'traceparent': json2.Any('00-0123456789abcdef0123456789abcdef-0123456789abcdef-01')
		'baggage':     json2.Any('tenant=forged')
	})
	decoded := s05_decode_observation(decoded_input)
	return s05_obj({
		'unknownField':   json2.Any(unknown)
		'forgedTrace':    json2.Any(forged_trace)
		'verified':       json2.Any(praxo.get_bool(ref, 'verified', true))
		'baggageDropped': json2.Any(!s05_has_key(decoded, 'baggage'))
	})
}

fn cor_duplicate_events(_data json2.Any) json2.Any {
	mut snap := s05_start_run(json2.null, 'run-1', json2.null)
	link := s05_obj({
		'type':   json2.Any('observes')
		'target': s05_ref('kelivela', 'receipt', 'r-1')
	})
	ref := s05_ref('ontovela', 'assertion', 'a-1')
	snap = s05_add_causal_link(snap, link)
	snap = s05_add_causal_link(snap, link)
	snap = s05_add_domain_ref(snap, ref)
	snap = s05_add_domain_ref(snap, ref)
	duplicate_links := s05_arr(snap, 'causalLinks').len
	duplicate_refs := s05_arr(snap, 'domainRefs').len
	late_link := s05_obj({
		'type':   json2.Any('observes')
		'target': s05_ref('ontovela', 'assertion', 'a-late')
	})
	snap = s05_add_causal_link(snap, late_link)
	return s05_obj({
		'duplicateLinks': json2.Any(f64(duplicate_links))
		'duplicateRefs':  json2.Any(f64(duplicate_refs))
		'afterLateLink':  json2.Any(f64(s05_arr(snap, 'causalLinks').len))
	})
}

fn cor_kelivela_cancel(_data json2.Any) json2.Any {
	record := s05_obj({
		'effectId':         json2.Any('effect-1')
		'stateKind':        json2.Any('inferred')
		'effectCertainty':  json2.Any('unknown')
		'evidenceRef':      s05_ref('kelivela', 'receipt', 'rcpt-1')
		'cancelRequested':  json2.Any(true)
		'cleanupConfirmed': json2.Any(false)
	})
	mapped := s05_map_ontovela_effect(record)
	effect_ref := praxo.get(mapped, 'effectRef') or { json2.null }
	return s05_obj({
		'stateKind':      json2.Any(s05_str(mapped, 'stateKind'))
		'effectType':     json2.Any(s05_str(effect_ref, 'type'))
		'reportedStopped': json2.Any(praxo.get_bool(mapped, 'cleanupConfirmed', false))
	})
}

fn cor_cross_language_model(_data json2.Any) json2.Any {
	first := s05_obj({
		'runId':     json2.Any('run-1')
		'rootRunId': json2.Any('run-1')
		'sessionId': json2.Any('s-1')
	})
	second := s05_obj({
		'sessionId': json2.Any('s-1')
		'rootRunId': json2.Any('run-1')
		'runId':     json2.Any('run-1')
	})
	first_valid := s05_validate(first)
	second_valid := s05_validate(second)
	canonical_same := s05_encode_worker(first_valid) == s05_encode_worker(second_valid)
	projection_same := praxo.json_equals(s05_project(first), s05_project(second))
	return s05_obj({
		'canonicalStable':      json2.Any(canonical_same)
		'projectionStable':     json2.Any(projection_same)
		'nativeParityClaimed':  json2.Any(false)
	})
}

fn cor_sampling_unknown(_data json2.Any) json2.Any {
	unsampled_input := s05_obj({
		'traceparent': json2.Any('00-0123456789abcdef0123456789abcdef-0123456789abcdef-00')
	})
	sampled_input := s05_obj({
		'traceparent': json2.Any('00-0123456789abcdef0123456789abcdef-0123456789abcdef-01')
	})
	unsampled := s05_decode_observation(unsampled_input)
	sampled := s05_decode_observation(sampled_input)
	retry := s05_authorize_retry(s05_obj({
		'effectCertainty': json2.Any('unknown')
	}))
	return s05_obj({
		'unsampledTraceValid': json2.Any(s05_str(unsampled, 'traceId') == '0123456789abcdef0123456789abcdef')
		'sampled':             json2.Any([json2.Any(praxo.get_bool(unsampled, 'sampled', false)), json2.Any(praxo.get_bool(sampled, 'sampled', false))])
		'unknownRetryAllow':   json2.Any(praxo.get_bool(retry, 'allowRetry', false))
	})
}
