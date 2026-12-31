module praxo

import x.json2

fn c05_primary_fallback(record map[string]json2.Any, primary string, secondary string) json2.Any {
	if c05_has(record, primary) {
		return c05_get(record, primary)
	}
	if c05_has(record, secondary) {
		return c05_get(record, secondary)
	}
	return json2.null
}

fn c05_map_rheovela_record(record map[string]json2.Any) !json2.Any {
	kind := c05_string_of(c05_get_opt(record, 'kind')) or { '' }
	if kind == 'process' || kind == 'workItem' || kind == 'work_item' {
		identifier := c05_truthy_chain_last(record, ['stream_id', 'work_item_id', 'id'])
		mut payload := map[string]json2.Any{}
		payload['id'] = identifier
		ref := c05_map_ref_internal(json2.Any('rheovela'), json2.Any('process'),
			json2.Any(payload), false)!
		if c05_has(record, 'wal_time') {
			return error(correlation_invalid_code)
		}
		lamport_value := c05_primary_fallback(record, 'lamport', 'lamport_clock')
		if !c05_is_null(lamport_value) {
			lamport := c05_as_int_strict(lamport_value) or { return error(correlation_invalid_code) }
			if lamport < 0 {
				return error(correlation_invalid_code)
			}
		}
		lease_value := c05_get_opt(record, 'lease')
		if !c05_is_null(lease_value) {
			lease := c05_require_obj(lease_value)!
			for key in ['token', 'fencingToken', 'fencing_token'] {
				if c05_has(lease, key) && !(c05_get(lease, key) is string) {
					return error(correlation_invalid_code)
				}
			}
		}
		mut result := map[string]json2.Any{}
		result['ref'] = json2.Any(ref)
		result['orderingAuthority'] = json2.Any('rheovela')
		if kind == 'workItem' || kind == 'work_item' {
			if c05_has(record, 'work_item_id') {
				result['workItemId'] = json2.Any(c05_text(record, 'work_item_id')!)
			} else {
				result['workItemId'] = json2.Any(c05_text(record, 'id')!)
			}
		}
		return json2.Any(result)
	}
	if kind == 'event' {
		mut payload := map[string]json2.Any{}
		payload['id'] = json2.Any(c05_text(record, 'id')!)
		ref := c05_map_ref_internal(json2.Any('rheovela'), json2.Any('event'),
			json2.Any(payload), false)!
		mut result := map[string]json2.Any{}
		result['ref'] = json2.Any(ref)
		result['orderingAuthority'] = json2.Any('rheovela')
		if c05_has(record, 'stream_id') {
			result['streamId'] = json2.Any(c05_text(record, 'stream_id')!)
		}
		if c05_has(record, 'lamport_clock') || c05_has(record, 'lamport') {
			lamport_value := c05_primary_fallback(record, 'lamport_clock', 'lamport')
			lamport := c05_as_int_strict(lamport_value) or { return error(correlation_invalid_code) }
			if lamport < 0 {
				return error(correlation_invalid_code)
			}
			result['lamportClock'] = json2.Any(f64(lamport))
		}
		if c05_has(record, 'wall_time') {
			result['wallTime'] = json2.Any(c05_text(record, 'wall_time')!)
		}
		return json2.Any(result)
	}
	return error(correlation_invalid_code)
}

pub fn correlation_map_rheovela_record(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	return c05_map_rheovela_record(record)!
}

fn c05_map_aegivela_record(record map[string]json2.Any) !json2.Any {
	kind := c05_text(record, 'kind')!
	if kind !in ['policyEvaluation', 'policyDecision', 'approval', 'grant', 'evidence'] {
		return error(correlation_invalid_code)
	}
	for pair in [['trace_id', 'traceId'], ['evaluation_id', 'evaluationId']] {
		if c05_has(record, pair[0]) && c05_has(record, pair[1]) {
			if !c05_json_equals(c05_get(record, pair[0]), c05_get(record, pair[1])) {
				return error(correlation_invalid_code)
			}
		}
	}
	if c05_has(record, 'trace_id') {
		_ := c05_text(record, 'trace_id')!
	}
	if c05_has(record, 'traceId') {
		_ := c05_text(record, 'traceId')!
	}
	mut identifier := json2.Any(json2.null)
	if kind == 'policyEvaluation' {
		identifier = c05_truthy_chain_last(record, ['evaluationId', 'evaluation_id', 'id'])
	} else {
		identifier = c05_truthy_chain_last(record, ['decisionId', 'id'])
	}
	mut payload := map[string]json2.Any{}
	payload['id'] = identifier
	if c05_has(record, 'version') {
		payload['version'] = c05_clone_json(c05_get(record, 'version'))
	}
	ref := c05_map_ref_internal(json2.Any('aegivela'), json2.Any(kind),
		json2.Any(payload), false)!
	mut result := map[string]json2.Any{}
	result['ref'] = json2.Any(ref)
	if kind == 'policyDecision' {
		evaluation_id := c05_truthy_chain_last(record,
			['policyEvaluationId', 'evaluationId', 'evaluation_id'])
		if !c05_is_null(evaluation_id) {
			mut eval_payload := map[string]json2.Any{}
			eval_payload['id'] = evaluation_id
			evaluation_ref := c05_map_ref_internal(json2.Any('aegivela'),
				json2.Any('policyEvaluation'), json2.Any(eval_payload), false)!
			result['evaluationRef'] = json2.Any(evaluation_ref)
		}
	}
	return json2.Any(result)
}

pub fn correlation_map_aegivela_record(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	return c05_map_aegivela_record(record)!
}

fn c05_map_harmovela_envelope(record map[string]json2.Any) !json2.Any {
	envelope_id := c05_text(record, 'id')!
	_ := c05_text(record, 'source')!
	mut event_payload := map[string]json2.Any{}
	event_payload['id'] = json2.Any(envelope_id)
	event_ref := c05_map_ref_internal(json2.Any('harmovela'), json2.Any('event'),
		json2.Any(event_payload), false)!
	mut result := map[string]json2.Any{}
	result['eventRef'] = json2.Any(event_ref)
	mut links := []json2.Any{}
	result['causalLinks'] = json2.Any(links)
	if c05_has(record, 'correlation_id') {
		mut correlation_ref := map[string]json2.Any{}
		correlation_ref['source'] = json2.Any('harmovela')
		correlation_ref['type'] = json2.Any('correlation')
		correlation_ref['id'] = json2.Any(c05_text(record, 'correlation_id')!)
		correlation_ref['verified'] = json2.Any(false)
		result['correlationRef'] = json2.Any(correlation_ref)
	}
	if c05_has(record, 'causation_id') {
		mut target := map[string]json2.Any{}
		target['source'] = json2.Any('harmovela')
		target['type'] = json2.Any('event')
		target['id'] = json2.Any(c05_text(record, 'causation_id')!)
		target['verified'] = json2.Any(false)
		mut link := map[string]json2.Any{}
		link['type'] = json2.Any('triggered-by')
		link['target'] = json2.Any(target)
		links << json2.Any(link)
		result['causalLinks'] = json2.Any(links)
	}
	for key in ['target', 'topic', 'session_id', 'conversation_id', 'task_id', 'parent_task_id'] {
		if c05_has(record, key) {
			result[key] = json2.Any(c05_text(record, key)!)
		}
	}
	if c05_has(record, 'delivery') {
		delivery := c05_require_obj(c05_get(record, 'delivery'))!
		if c05_has(delivery, 'mode') {
			mode := c05_string_of(c05_get(delivery, 'mode')) or { return error(correlation_invalid_code) }
			if mode !in ['best_effort', 'at_least_once', 'replayable'] {
				return error(correlation_invalid_code)
			}
		}
		if c05_has(delivery, 'sequence') {
			sequence := c05_as_int_strict(c05_get(delivery, 'sequence')) or {
				return error(correlation_invalid_code)
			}
			if sequence < 0 {
				return error(correlation_invalid_code)
			}
		}
		if c05_has(delivery, 'cursor') {
			_ := c05_text(delivery, 'cursor')!
		}
		if c05_has(delivery, 'ack') && !(c05_get(delivery, 'ack') is bool) {
			return error(correlation_invalid_code)
		}
	}
	if c05_has(record, 'source_trust') {
		source_trust := c05_string_of(c05_get(record, 'source_trust')) or {
			return error(correlation_invalid_code)
		}
		if source_trust !in ['verified', 'attested', 'unverified', 'signed'] {
			return error(correlation_invalid_code)
		}
		result['sourceTrust'] = json2.Any(source_trust)
	}
	if c05_has(record, 'evidence_chain') {
		chain := c05_require_arr(c05_get(record, 'evidence_chain'))!
		mut normalized := []json2.Any{}
		for item in chain {
			item_map := c05_require_obj(item)!
			mut normalized_item := map[string]json2.Any{}
			normalized_item['source'] = json2.Any(c05_text(item_map, 'source')!)
			normalized_item['id'] = json2.Any(c05_text(item_map, 'id')!)
			normalized << json2.Any(normalized_item)
		}
		result['evidenceChain'] = json2.Any(normalized)
	}
	return json2.Any(result)
}

pub fn correlation_map_harmovela_envelope(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	return c05_map_harmovela_envelope(record)!
}
