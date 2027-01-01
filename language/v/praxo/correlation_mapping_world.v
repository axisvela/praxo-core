module praxo

import x.json2

fn c05_validate_observed(record map[string]json2.Any) !void {
	source_verified := c05_primary_fallback(record, 'sourceVerified', 'source_verified')
	if !(source_verified is bool) {
		return error(correlation_invalid_code)
	}
	if !(source_verified as bool) {
		return error(correlation_invalid_code)
	}
	source_class := c05_primary_fallback(record, 'sourceClass', 'source_class')
	if !(source_class is string) {
		return error(correlation_invalid_code)
	}
	if (source_class as string) != 'independent-observer' {
		return error(correlation_invalid_code)
	}
	evidence := c05_primary_fallback(record, 'evidenceRef', 'evidence_ref')
	if !(evidence is map[string]json2.Any) {
		return error(correlation_invalid_code)
	}
	evidence_map := evidence as map[string]json2.Any
	if evidence_map.len == 0 {
		return error(correlation_invalid_code)
	}
	_ := c05_validate_ref(evidence, []string{}, false, false)!
}

fn c05_map_ontovela_assertion(record map[string]json2.Any) !json2.Any {
	if !c05_has(record, 'id') || !(c05_get(record, 'id') is string) {
		return error(correlation_invalid_code)
	}
	assertion_id := c05_text(record, 'id')!
	_ := c05_text(record, 'source')!
	state_pair := c05_snake_camel(record, 'state_kind', 'stateKind')!
	if !(state_pair.value is string) {
		return error(correlation_invalid_code)
	}
	state_kind := c05_text(record, state_pair.key)!
	if state_kind !in c05_world_state_kinds {
		return error(correlation_invalid_code)
	}
	basis_pair := c05_snake_camel(record, 'basis_status', 'basisStatus')!
	mut basis_status := 'ready'
	if !c05_is_null(basis_pair.value) {
		basis_status = c05_string_of(basis_pair.value) or { return error(correlation_invalid_code) }
		if basis_status !in c05_world_basis_statuses {
			return error(correlation_invalid_code)
		}
	}
	if basis_status == 'ready' && state_kind !in c05_real_basis_allowed_kinds {
		return error(correlation_invalid_code)
	}
	if state_kind == 'observed' {
		c05_validate_observed(record)!
	}
	mut payload := map[string]json2.Any{}
	payload['id'] = json2.Any(assertion_id)
	ref := c05_map_ref_internal(json2.Any('ontovela'), json2.Any('assertion'),
		json2.Any(payload), false)!
	mut result := map[string]json2.Any{}
	result['assertionRef'] = json2.Any(ref)
	result['stateKind'] = json2.Any(state_kind)
	result['basisStatus'] = json2.Any(basis_status)
	evidence_pair := c05_snake_camel(record, 'evidence_ref', 'evidenceRef')!
	if !c05_is_null(evidence_pair.value) {
		evidence := c05_validate_ref(evidence_pair.value, []string{}, false, true)!
		result['evidenceRef'] = json2.Any(evidence)
	}
	time_pairs := [
		['event_time', 'eventTime', 'eventTime'],
		['system_time', 'systemTime', 'systemTime'],
		['as_of', 'asOf', 'asOf'],
		['as_known', 'asKnown', 'asKnown'],
	]
	for pair in time_pairs {
		time_pair := c05_snake_camel(record, pair[0], pair[1])!
		if !c05_is_null(time_pair.value) {
			if !(time_pair.value is string) {
				return error(correlation_invalid_code)
			}
			result[pair[2]] = time_pair.value
		}
	}
	return json2.Any(result)
}

pub fn correlation_map_ontovela_assertion(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	return c05_map_ontovela_assertion(record)!
}

fn c05_map_ontovela_effect(record map[string]json2.Any) !json2.Any {
	effect_value := c05_primary_fallback(record, 'effectId', 'effect_id')
	if !(effect_value is string) {
		return error(correlation_invalid_code)
	}
	effect_key := if c05_has(record, 'effectId') { 'effectId' } else { 'effect_id' }
	effect_id := c05_text(record, effect_key)!
	state_pair := c05_snake_camel(record, 'state_kind', 'stateKind')!
	if !(state_pair.value is string) {
		return error(correlation_invalid_code)
	}
	state_kind := c05_text(record, state_pair.key)!
	if state_kind !in c05_world_state_kinds {
		return error(correlation_invalid_code)
	}
	if state_kind == 'observed' {
		c05_validate_observed(record)!
	}
	evidence_pair := c05_snake_camel(record, 'evidence_ref', 'evidenceRef')!
	if !(evidence_pair.value is map[string]json2.Any) {
		return error(correlation_invalid_code)
	}
	evidence := c05_validate_ref(evidence_pair.value, []string{}, false, true)!
	mut effect_payload := map[string]json2.Any{}
	effect_payload['id'] = json2.Any(effect_id)
	effect_ref := c05_map_ref_internal(json2.Any('ontovela'), json2.Any('effect'),
		json2.Any(effect_payload), false)!
	assertion_value := c05_truthy_chain_or(record, ['assertionId', 'assertion_id'],
		json2.Any('effect:${effect_id}'))
	assertion_id := c05_string_of(assertion_value) or { return error(correlation_invalid_code) }
	mut assertion_payload := map[string]json2.Any{}
	assertion_payload['id'] = json2.Any(assertion_id)
	assertion_ref := c05_map_ref_internal(json2.Any('ontovela'), json2.Any('assertion'),
		json2.Any(assertion_payload), false)!
	mut result := map[string]json2.Any{}
	result['effectRef'] = json2.Any(effect_ref)
	result['assertionRef'] = json2.Any(assertion_ref)
	result['stateKind'] = json2.Any(state_kind)
	result['evidenceRef'] = json2.Any(evidence)
	time_pairs := [
		['event_time', 'eventTime', 'eventTime'],
		['system_time', 'systemTime', 'systemTime'],
	]
	for pair in time_pairs {
		time_pair := c05_snake_camel(record, pair[0], pair[1])!
		if !c05_is_null(time_pair.value) {
			if !(time_pair.value is string) {
				return error(correlation_invalid_code)
			}
			result[pair[2]] = time_pair.value
		}
	}
	return json2.Any(result)
}

pub fn correlation_map_ontovela_effect(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	return c05_map_ontovela_effect(record)!
}

fn c05_exit_code_zero(record map[string]json2.Any) bool {
	value := c05_primary_fallback(record, 'exitCode', 'exit_code')
	if value is bool {
		return !(value as bool)
	}
	if value is json2.Null {
		return false
	}
	number := praxo.as_f64(value) or { return false }
	return number == 0.0
}

fn c05_map_kelivela_record(record map[string]json2.Any) !json2.Any {
	kind := c05_string_of(c05_get_opt(record, 'kind')) or { '' }
	if kind == 'sandbox' {
		mut payload := map[string]json2.Any{}
		payload['id'] = json2.Any(c05_text(record, 'id')!)
		ref := c05_map_ref_internal(json2.Any('kelivela'), json2.Any('sandbox'),
			json2.Any(payload), false)!
		mut result := map[string]json2.Any{}
		result['ref'] = json2.Any(ref)
		return json2.Any(result)
	}
	if kind != 'operation' {
		return error(correlation_invalid_code)
	}
	mut payload := map[string]json2.Any{}
	payload['id'] = json2.Any(c05_text(record, 'id')!)
	ref := c05_map_ref_internal(json2.Any('kelivela'), json2.Any('operation'),
		json2.Any(payload), false)!
	mut result := map[string]json2.Any{}
	result['ref'] = json2.Any(ref)
	mut state_value := json2.Any(json2.null)
	mut has_state := false
	if c05_has(record, 'state') && !c05_is_null(c05_get(record, 'state')) {
		state_value = c05_get(record, 'state')
		has_state = true
	}
	mut state_text := ''
	if has_state {
		state_text = c05_string_of(state_value) or { return error(correlation_invalid_code) }
		if state_text !in ['queued', 'running', 'cancel_requested', 'outcome_unknown',
			'succeeded', 'failed', 'canceled'] {
			return error(correlation_invalid_code)
		}
		result['state'] = json2.Any(state_text)
	}
	stop_value := c05_primary_fallback(record, 'stopEvidence', 'stop_evidence')
	mut has_stop := false
	mut stop_text := ''
	if !c05_is_null(stop_value) {
		stop_text = c05_string_of(stop_value) or { return error(correlation_invalid_code) }
		if stop_text.len == 0 {
			return error(correlation_invalid_code)
		}
		has_stop = true
		result['stopEvidence'] = json2.Any(stop_text)
	}
	effect_value := c05_primary_fallback(record, 'effectCertainty', 'effect_certainty')
	mut has_effect := false
	mut certainty_text := ''
	if !c05_is_null(effect_value) {
		certainty_text = c05_string_of(effect_value) or { return error(correlation_invalid_code) }
		if certainty_text !in c05_effect_certainties {
			return error(correlation_invalid_code)
		}
		has_effect = true
		result['effectCertainty'] = json2.Any(certainty_text)
	}
	if has_state || has_stop || has_effect {
		if !c05_has(result, 'effectCertainty') {
			if state_text == 'queued'
				|| (state_text == 'canceled' && stop_text == 'not_started') {
				certainty_text = 'not-started'
			} else if state_text == 'outcome_unknown' {
				certainty_text = 'unknown'
			} else if state_text == 'succeeded' && c05_exit_code_zero(record) {
				certainty_text = 'committed'
			} else {
				certainty_text = 'unknown'
			}
			result['effectCertainty'] = json2.Any(certainty_text)
		}
		if state_text == 'outcome_unknown' {
			if certainty_text != 'unknown' {
				return error(correlation_invalid_code)
			}
			result['outcomeUnknown'] = json2.Any(true)
			result['retryAuthorized'] = json2.Any(false)
		}
		if certainty_text == 'unknown' {
			result['retryAuthorized'] = json2.Any(false)
		}
	}
	return json2.Any(result)
}

pub fn correlation_map_kelivela_record(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	return c05_map_kelivela_record(record)!
}
