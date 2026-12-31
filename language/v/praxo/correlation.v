module praxo

import x.json2

fn c05_edge_allowed(ltype string) ?[]string {
	match ltype {
		'triggered-by' { return ['event', 'operation', 'process'] }
		'retry-of' { return ['run', 'operation'] }
		'resume-of' { return ['run', 'checkpoint'] }
		'compensates' { return ['effect', 'operation'] }
		'authorized-by' { return ['policyDecision'] }
		'approved-by' { return ['approval'] }
		'human-decided-by' { return ['humanDecision'] }
		'evaluated-by' { return ['policyEvaluation'] }
		'observes' { return ['effect', 'receipt', 'assertion'] }
		'links-run' { return ['run'] }
		else { return none }
	}
}

fn c05_field_ref_types(key string) []string {
	match key {
		'scopeRef' { return ['scope'] }
		'correlationRef' { return ['correlation'] }
		'sessionRef' { return ['session'] }
		'processRef' { return ['process'] }
		'checkpointRef' { return ['checkpoint'] }
		else { return [] }
	}
}

fn c05_validate_ref(value json2.Any, expected_types []string, restricted bool, untrusted bool) !map[string]json2.Any {
	raw := c05_require_obj(value)!
	allowed := ['source', 'type', 'id', 'version', 'verified']
	for key, _ in raw {
		if key !in allowed {
			return error(correlation_invalid_code)
		}
	}
	source := c05_string_of(c05_get(raw, 'source')) or { return error(correlation_invalid_code) }
	if !c05_ref_source_valid(source) {
		return error(correlation_invalid_code)
	}
	rtype := c05_string_of(c05_get(raw, 'type')) or { return error(correlation_invalid_code) }
	if !c05_ref_type_valid(rtype) || rtype !in c05_ref_types {
		return error(correlation_invalid_code)
	}
	if restricted && rtype !in expected_types {
		return error(correlation_invalid_code)
	}
	rid := c05_string_of(c05_get(raw, 'id')) or { return error(correlation_invalid_code) }
	if rid.len == 0 || rid != rid.trim_space() || c05_char_len(rid) > c05_max_ref_id_length
		|| c05_has_control(rid) {
		return error(correlation_invalid_code)
	}
	mut result := map[string]json2.Any{}
	result['source'] = json2.Any(source)
	result['type'] = json2.Any(rtype)
	result['id'] = json2.Any(rid)
	if c05_has(raw, 'version') {
		version := c05_string_of(c05_get(raw, 'version')) or { return error(correlation_invalid_code) }
		if version.len == 0 || c05_char_len(version) > c05_max_ref_version_length
			|| c05_has_control(version) {
			return error(correlation_invalid_code)
		}
		result['version'] = json2.Any(version)
	}
	mut verified := false
	if c05_has(raw, 'verified') {
		verified = c05_bool_of(c05_get(raw, 'verified')) or { return error(correlation_invalid_code) }
	}
	result['verified'] = json2.Any(if untrusted { false } else { verified })
	return result
}

fn c05_validate_link(value json2.Any, untrusted bool) !map[string]json2.Any {
	raw := c05_require_obj(value)!
	if raw.len != 2 || !c05_has(raw, 'type') || !c05_has(raw, 'target') {
		return error(correlation_invalid_code)
	}
	ltype := c05_string_of(c05_get(raw, 'type')) or { return error(correlation_invalid_code) }
	allowed := c05_edge_allowed(ltype) or { return error(correlation_invalid_code) }
	target := c05_validate_ref(c05_get(raw, 'target'), allowed, true, untrusted)!
	mut result := map[string]json2.Any{}
	result['type'] = json2.Any(ltype)
	result['target'] = json2.Any(target)
	return result
}

fn c05_project_ref(ref map[string]json2.Any) map[string]json2.Any {
	mut result := map[string]json2.Any{}
	result['source'] = json2.Any(c05_string_of(c05_get_opt(ref, 'source')) or { '' })
	result['type'] = json2.Any(c05_string_of(c05_get_opt(ref, 'type')) or { '' })
	result['id'] = json2.Any(c05_string_of(c05_get_opt(ref, 'id')) or { '' })
	if c05_has(ref, 'version') {
		result['version'] = json2.Any(c05_string_of(c05_get(ref, 'version')) or { '' })
	}
	return result
}

fn c05_validate_snapshot(value json2.Any, untrusted bool) !map[string]json2.Any {
	raw := c05_require_obj(value)!
	for key, _ in raw {
		if key !in c05_snapshot_fields {
			return error(correlation_invalid_code)
		}
	}
	mut result := map[string]json2.Any{}
	for key in c05_string_fields {
		if !c05_has(raw, key) {
			continue
		}
		item := c05_get(raw, key)
		if key == 'sessionId' {
			text := c05_string_of(item) or { return error(correlation_invalid_code) }
			if text.len == 0 || c05_char_len(text) > c05_max_session_id_length
				|| text != text.trim_space() || c05_has_control(text) {
				return error(correlation_invalid_code)
			}
			result[key] = json2.Any(text)
		} else {
			result[key] = json2.Any(c05_valid_id(item)!)
		}
	}
	if c05_has(result, 'runId') && c05_has(result, 'parentRunId') {
		run_text := c05_string_of(c05_get(result, 'runId')) or { '' }
		parent_text := c05_string_of(c05_get(result, 'parentRunId')) or { '' }
		if run_text == parent_text {
			return error(correlation_invalid_code)
		}
	}
	ref_keys := ['scopeRef', 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef']
	for key in ref_keys {
		if !c05_has(raw, key) {
			continue
		}
		item := c05_get(raw, key)
		if c05_is_null(item) {
			return error(correlation_invalid_code)
		}
		validated := c05_validate_ref(item, c05_field_ref_types(key), true, untrusted)!
		result[key] = json2.Any(validated)
	}
	if c05_has(raw, 'domainRefs') {
		items := c05_require_arr(c05_get(raw, 'domainRefs'))!
		if items.len > c05_max_domain_refs {
			return error(correlation_invalid_code)
		}
		mut seen := map[string]bool{}
		mut merged := []json2.Any{}
		for item in items {
			ref := c05_validate_ref(item, []string{}, false, untrusted)!
			key := c05_ref_key(ref)
			if key in seen {
				continue
			}
			seen[key] = true
			merged << json2.Any(ref)
		}
		if merged.len > 0 {
			result['domainRefs'] = json2.Any(merged)
		}
	}
	if c05_has(raw, 'causalLinks') {
		items := c05_require_arr(c05_get(raw, 'causalLinks'))!
		if items.len > c05_max_causal_links {
			return error(correlation_invalid_code)
		}
		mut seen := map[string]bool{}
		mut merged := []json2.Any{}
		for item in items {
			link := c05_validate_link(item, untrusted)!
			key := c05_link_key(link)
			if key in seen {
				continue
			}
			seen[key] = true
			merged << json2.Any(link)
		}
		if merged.len > 0 {
			result['causalLinks'] = json2.Any(merged)
		}
	}
	if c05_byte_len(json2.Any(result)) > c05_max_snapshot_bytes {
		return error(correlation_invalid_code)
	}
	return result
}

pub fn correlation_validate(input json2.Any) !json2.Any {
	mut snapshot := input
	mut untrusted := false
	if input is map[string]json2.Any {
		raw := input as map[string]json2.Any
		if c05_has(raw, 'snapshot') {
			snapshot = c05_get(raw, 'snapshot')
			if c05_has(raw, 'untrusted') {
				untrusted = c05_truthy(c05_get(raw, 'untrusted'))
			}
		}
	}
	return json2.Any(c05_validate_snapshot(snapshot, untrusted)!)
}

pub fn correlation_validate_ref(input json2.Any) !json2.Any {
	mut value := input
	mut restricted := false
	mut expected := []string{}
	mut untrusted := false
	if input is map[string]json2.Any {
		raw := input as map[string]json2.Any
		if c05_has(raw, 'ref') {
			value = c05_get(raw, 'ref')
			if c05_has(raw, 'expected_types') && !c05_is_null(c05_get(raw, 'expected_types')) {
				items := c05_require_arr(c05_get(raw, 'expected_types'))!
				restricted = true
				for item in items {
					expected << (c05_string_of(item) or { return error(correlation_invalid_code) })
				}
			}
			if c05_has(raw, 'untrusted') {
				untrusted = c05_truthy(c05_get(raw, 'untrusted'))
			}
		}
	}
	return json2.Any(c05_validate_ref(value, expected, restricted, untrusted)!)
}

pub fn correlation_validate_link(input json2.Any) !json2.Any {
	mut value := input
	mut untrusted := false
	if input is map[string]json2.Any {
		raw := input as map[string]json2.Any
		if c05_has(raw, 'link') {
			value = c05_get(raw, 'link')
			if c05_has(raw, 'untrusted') {
				untrusted = c05_truthy(c05_get(raw, 'untrusted'))
			}
		}
	}
	return json2.Any(c05_validate_link(value, untrusted)!)
}

fn c05_start_run(input json2.Any) !map[string]json2.Any {
	data := c05_require_obj(input)!
	run_id := c05_valid_id(c05_get(data, 'run_id'))!
	session_value := c05_optional_field(data, 'session_id')
	mut host := map[string]json2.Any{}
	if c05_has(data, 'host') {
		host_any := c05_get(data, 'host')
		if c05_truthy(host_any) {
			host = c05_require_obj(host_any)!
		}
	}
	allowed_host := ['scopeRef', 'correlationRef', 'sessionRef', 'processRef']
	for key, _ in host {
		if key !in allowed_host {
			return error(correlation_invalid_code)
		}
	}
	mut host_refs := map[string]map[string]json2.Any{}
	for key in allowed_host {
		if c05_has(host, key) {
			host_refs[key] = c05_validate_ref(c05_get(host, key), c05_field_ref_types(key), true, false)!
		}
	}
	mut result := map[string]json2.Any{}
	parent_any := c05_optional_field(data, 'parent')
	if c05_is_null(parent_any) {
		result['runId'] = json2.Any(run_id)
		result['rootRunId'] = json2.Any(run_id)
		if !c05_is_null(session_value) {
			result['sessionId'] = c05_clone_json(session_value)
		}
	} else {
		parent := c05_validate_snapshot(parent_any, false)!
		if !c05_has(parent, 'runId') {
			return error(correlation_invalid_code)
		}
		parent_run_id := c05_string_of(c05_get(parent, 'runId')) or { '' }
		if parent_run_id == run_id {
			return error(correlation_invalid_code)
		}
		mut root_id := parent_run_id
		if c05_has(parent, 'rootRunId') {
			root_text := c05_string_of(c05_get(parent, 'rootRunId')) or { '' }
			if root_text.len > 0 {
				root_id = root_text
			}
		}
		result['runId'] = json2.Any(run_id)
		result['rootRunId'] = json2.Any(root_id)
		result['parentRunId'] = json2.Any(parent_run_id)
		for key in ['scopeRef', 'correlationRef', 'processRef', 'sessionRef'] {
			if c05_has(parent, key) {
				result[key] = c05_clone_json(c05_get(parent, key))
			}
		}
		if c05_is_null(session_value) && c05_has(parent, 'sessionId') {
			result['sessionId'] = c05_clone_json(c05_get(parent, 'sessionId'))
		}
		if !c05_is_null(session_value) {
			result['sessionId'] = c05_clone_json(session_value)
		}
	}
	for key, ref in host_refs {
		result[key] = json2.Any(ref)
	}
	return c05_validate_snapshot(json2.Any(result), false)!
}

pub fn correlation_start_run(input json2.Any) !json2.Any {
	return json2.Any(c05_start_run(input)!)
}

pub fn correlation_start_action(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	mut snapshot := c05_validate_snapshot(c05_get(data, 'snapshot'), false)!
	action_id := c05_valid_id(c05_get(data, 'action_id'))!
	snapshot['actionId'] = json2.Any(action_id)
	snapshot.delete('attemptId')
	return json2.Any(c05_validate_snapshot(json2.Any(snapshot), false)!)
}

pub fn correlation_start_attempt(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	mut snapshot := c05_validate_snapshot(c05_get(data, 'snapshot'), false)!
	if !c05_has(snapshot, 'actionId') {
		return error(correlation_invalid_code)
	}
	attempt_id := c05_valid_id(c05_get(data, 'attempt_id'))!
	if c05_has(snapshot, 'attemptId') {
		existing := c05_string_of(c05_get(snapshot, 'attemptId')) or { '' }
		if existing == attempt_id {
			return error(correlation_invalid_code)
		}
	}
	snapshot['attemptId'] = json2.Any(attempt_id)
	return json2.Any(c05_validate_snapshot(json2.Any(snapshot), false)!)
}

pub fn correlation_authorize_retry(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	certainty := c05_string_of(c05_get(data, 'effectCertainty')) or { return error(correlation_invalid_code) }
	if certainty !in c05_effect_certainties {
		return error(correlation_invalid_code)
	}
	for key in ['idempotent', 'hasIdempotencyKey', 'reconciled', 'effectConfirmedAbsent'] {
		if c05_has(data, key) && !(c05_get(data, key) is bool) {
			return error(correlation_invalid_code)
		}
	}
	idempotent := c05_has(data, 'idempotent') && (c05_get(data, 'idempotent') as bool)
	has_key := c05_has(data, 'hasIdempotencyKey') && (c05_get(data, 'hasIdempotencyKey') as bool)
	reconciled := c05_has(data, 'reconciled') && (c05_get(data, 'reconciled') as bool)
	absent := c05_has(data, 'effectConfirmedAbsent') && (c05_get(data, 'effectConfirmedAbsent') as bool)
	mut allow := false
	mut reason := 'unknown-effect-no-idempotency'
	if certainty == 'committed' {
		allow = false
		reason = 'committed-effect'
	} else if certainty == 'not-started' || certainty == 'proven-no-effect' {
		allow = true
		reason = 'no-effect-evidence'
	} else if reconciled && absent {
		allow = true
		reason = 'reconciled-absent'
	} else if idempotent && has_key {
		allow = true
		reason = 'idempotency-key'
	}
	mut result := map[string]json2.Any{}
	result['allowRetry'] = json2.Any(allow)
	result['reason'] = json2.Any(reason)
	return json2.Any(result)
}

pub fn correlation_resume_run(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	previous := c05_validate_snapshot(c05_get(data, 'previous'), false)!
	if !c05_has(previous, 'runId') {
		return error(correlation_invalid_code)
	}
	previous_run_id := c05_string_of(c05_get(previous, 'runId')) or { '' }
	new_run_id := c05_valid_id(c05_get(data, 'new_run_id'))!
	if new_run_id == previous_run_id {
		return error(correlation_invalid_code)
	}
	mut relation := 'resume-of'
	if c05_has(data, 'relation') {
		relation = c05_string_of(c05_get(data, 'relation')) or { return error(correlation_invalid_code) }
	}
	if relation != 'resume-of' && relation != 'retry-of' {
		return error(correlation_invalid_code)
	}
	checkpoint_value := c05_optional_field(data, 'checkpoint_ref')
	scope_value := c05_optional_field(data, 'host_scope_ref')
	mut result := map[string]json2.Any{}
	result['runId'] = json2.Any(new_run_id)
	result['rootRunId'] = json2.Any(new_run_id)
	mut links := []json2.Any{}
	mut run_target := map[string]json2.Any{}
	run_target['source'] = json2.Any('praxo-core')
	run_target['type'] = json2.Any('run')
	run_target['id'] = json2.Any(previous_run_id)
	run_target['verified'] = json2.Any(true)
	mut first_link := map[string]json2.Any{}
	first_link['type'] = json2.Any(relation)
	first_link['target'] = json2.Any(run_target)
	links << json2.Any(first_link)
	if !c05_is_null(checkpoint_value) {
		cref := c05_validate_ref(checkpoint_value, ['checkpoint'], true, false)!
		result['checkpointRef'] = json2.Any(cref)
		mut link := map[string]json2.Any{}
		link['type'] = json2.Any(relation)
		link['target'] = json2.Any(c05_clone_json(json2.Any(cref)))
		links << json2.Any(link)
	}
	result['causalLinks'] = json2.Any(links)
	for key in ['sessionId', 'correlationRef', 'processRef'] {
		if c05_has(previous, key) {
			result[key] = c05_clone_json(c05_get(previous, key))
		}
	}
	if !c05_is_null(scope_value) {
		result['scopeRef'] = json2.Any(c05_validate_ref(scope_value, ['scope'], true, false)!)
	}
	return json2.Any(c05_validate_snapshot(json2.Any(result), false)!)
}

pub fn correlation_add_causal_link(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	mut snapshot := c05_validate_snapshot(c05_get(data, 'snapshot'), false)!
	mut untrusted := false
	if c05_has(data, 'untrusted') {
		untrusted = c05_truthy(c05_get(data, 'untrusted'))
	}
	item := c05_validate_link(c05_get(data, 'link'), untrusted)!
	mut links := []json2.Any{}
	if c05_has(snapshot, 'causalLinks') {
		links = c05_require_arr(c05_get(snapshot, 'causalLinks'))!.clone()
	}
	key := c05_link_key(item)
	for existing in links {
		existing_map := c05_require_obj(existing)!
		if c05_link_key(existing_map) == key {
			return json2.Any(c05_validate_snapshot(json2.Any(snapshot), false)!)
		}
	}
	if links.len >= c05_max_causal_links {
		return error(correlation_invalid_code)
	}
	links << json2.Any(item)
	snapshot['causalLinks'] = json2.Any(links)
	return json2.Any(c05_validate_snapshot(json2.Any(snapshot), false)!)
}

pub fn correlation_add_domain_ref(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	mut snapshot := c05_validate_snapshot(c05_get(data, 'snapshot'), false)!
	mut untrusted := false
	if c05_has(data, 'untrusted') {
		untrusted = c05_truthy(c05_get(data, 'untrusted'))
	}
	item := c05_validate_ref(c05_get(data, 'ref'), []string{}, false, untrusted)!
	key := c05_ref_key(item)
	mut refs := []json2.Any{}
	if c05_has(snapshot, 'domainRefs') {
		refs = c05_require_arr(c05_get(snapshot, 'domainRefs'))!.clone()
	}
	for index, existing in refs {
		existing_map := c05_require_obj(existing)!
		if c05_ref_key(existing_map) == key {
			mut merged := existing_map.clone()
			existing_verified := c05_has(existing_map, 'verified') && (c05_get(existing_map, 'verified') as bool)
			item_verified := c05_has(item, 'verified') && (c05_get(item, 'verified') as bool)
			merged['verified'] = json2.Any(existing_verified && item_verified)
			refs[index] = json2.Any(merged)
			snapshot['domainRefs'] = json2.Any(refs)
			return json2.Any(c05_validate_snapshot(json2.Any(snapshot), false)!)
		}
	}
	if refs.len >= c05_max_domain_refs {
		return error(correlation_invalid_code)
	}
	refs << json2.Any(item)
	snapshot['domainRefs'] = json2.Any(refs)
	return json2.Any(c05_validate_snapshot(json2.Any(snapshot), false)!)
}
