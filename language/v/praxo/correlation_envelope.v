module praxo

import x.json2

fn c05_snapshot_input(input json2.Any) json2.Any {
	if input is map[string]json2.Any {
		raw := input as map[string]json2.Any
		if c05_has(raw, 'snapshot') {
			return c05_get(raw, 'snapshot')
		}
	}
	return input
}

fn c05_encode_envelope(snapshot json2.Any) !map[string]json2.Any {
	validated := c05_validate_snapshot(snapshot, false)!
	if !c05_has(validated, 'runId') || !c05_has(validated, 'rootRunId') {
		return error(correlation_invalid_code)
	}
	mut envelope := map[string]json2.Any{}
	envelope['kind'] = json2.Any(c05_propagation_kind)
	envelope['version'] = json2.Any(c05_propagation_version)
	envelope['runId'] = c05_clone_json(c05_get(validated, 'runId'))
	envelope['rootRunId'] = c05_clone_json(c05_get(validated, 'rootRunId'))
	if c05_has(validated, 'sessionId') {
		envelope['sessionId'] = c05_clone_json(c05_get(validated, 'sessionId'))
	}
	for key in ['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] {
		if c05_has(validated, key) {
			ref := c05_require_obj(c05_get(validated, key))!
			envelope[key] = json2.Any(c05_project_ref(ref))
		}
	}
	if c05_has(validated, 'domainRefs') {
		items := c05_require_arr(c05_get(validated, 'domainRefs'))!
		if items.len > c05_max_worker_envelope_domain_refs {
			return error(correlation_invalid_code)
		}
		mut refs := []json2.Any{}
		for item in items {
			ref := c05_require_obj(item)!
			refs << json2.Any(c05_project_ref(ref))
		}
		envelope['domainRefs'] = json2.Any(refs)
	}
	if c05_has(validated, 'causalLinks') {
		items := c05_require_arr(c05_get(validated, 'causalLinks'))!
		if items.len > c05_max_propagation_causal_links {
			return error(correlation_invalid_code)
		}
		mut links := []json2.Any{}
		for item in items {
			link := c05_require_obj(item)!
			target := c05_require_obj(c05_get(link, 'target'))!
			mut projected := map[string]json2.Any{}
			projected['type'] = c05_clone_json(c05_get(link, 'type'))
			projected['target'] = json2.Any(c05_project_ref(target))
			links << json2.Any(projected)
		}
		envelope['causalLinks'] = json2.Any(links)
	}
	if c05_byte_len(json2.Any(envelope)) > c05_max_envelope_bytes {
		return error(correlation_invalid_code)
	}
	return envelope
}

pub fn correlation_encode_envelope(input json2.Any) !json2.Any {
	return json2.Any(c05_encode_envelope(c05_snapshot_input(input))!)
}

fn c05_decode_envelope(value json2.Any) !map[string]json2.Any {
	raw := c05_require_obj(value)!
	for key, _ in raw {
		if key !in c05_envelope_keys {
			return error(correlation_invalid_code)
		}
	}
	kind := c05_string_of(c05_get(raw, 'kind')) or { return error(correlation_invalid_code) }
	version := c05_string_of(c05_get(raw, 'version')) or { return error(correlation_invalid_code) }
	if kind != c05_propagation_kind || version != c05_propagation_version {
		return error(correlation_invalid_code)
	}
	if c05_byte_len(value) > c05_max_envelope_bytes {
		return error(correlation_invalid_code)
	}
	mut snapshot := map[string]json2.Any{}
	for key in ['runId', 'rootRunId', 'sessionId'] {
		if c05_has(raw, key) {
			snapshot[key] = c05_clone_json(c05_get(raw, key))
		}
	}
	if !c05_has(snapshot, 'runId') || !c05_has(snapshot, 'rootRunId') {
		return error(correlation_invalid_code)
	}
	for key in ['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] {
		if c05_has(raw, key) {
			snapshot[key] = c05_clone_json(c05_get(raw, key))
		}
	}
	if c05_has(raw, 'domainRefs') {
		items := c05_require_arr(c05_get(raw, 'domainRefs'))!
		if items.len > c05_max_worker_envelope_domain_refs {
			return error(correlation_invalid_code)
		}
		snapshot['domainRefs'] = c05_clone_json(json2.Any(items))
	}
	if c05_has(raw, 'causalLinks') {
		items := c05_require_arr(c05_get(raw, 'causalLinks'))!
		if items.len > c05_max_propagation_causal_links {
			return error(correlation_invalid_code)
		}
		snapshot['causalLinks'] = c05_clone_json(json2.Any(items))
	}
	validated := c05_validate_snapshot(json2.Any(snapshot), true)!
	return validated
}

pub fn correlation_decode_envelope(input json2.Any) !json2.Any {
	return json2.Any(c05_decode_envelope(input)!)
}

pub fn correlation_encode_worker(input json2.Any) !json2.Any {
	envelope := c05_encode_envelope(c05_snapshot_input(input))!
	encoded := c05_canonical_json(json2.Any(envelope))
	if encoded.len > c05_max_envelope_bytes {
		return error(correlation_invalid_code)
	}
	return json2.Any(encoded)
}

fn c05_decode_worker_payload(payload json2.Any) !map[string]json2.Any {
	text := c05_string_of(payload) or { return error(correlation_invalid_code) }
	if text.len > c05_max_envelope_bytes {
		return error(correlation_invalid_code)
	}
	parsed := praxo.parse_json(text) or { return error(correlation_invalid_code) }
	envelope := c05_decode_envelope(parsed)!
	return envelope
}

pub fn correlation_decode_worker(input json2.Any) !json2.Any {
	mut payload := input
	if input is map[string]json2.Any {
		raw := input as map[string]json2.Any
		if c05_has(raw, 'payload') {
			payload = c05_get(raw, 'payload')
		}
	}
	return json2.Any(c05_decode_worker_payload(payload)!)
}

pub fn correlation_encode_mcp_meta(input json2.Any) !json2.Any {
	envelope := c05_encode_envelope(c05_snapshot_input(input))!
	mut result := map[string]json2.Any{}
	result[c05_mcp_meta_key] = json2.Any(envelope)
	return json2.Any(result)
}

fn c05_decode_mcp_meta(meta json2.Any) !map[string]json2.Any {
	raw := c05_require_obj(meta)!
	if c05_mcp_meta_key !in raw {
		return error(correlation_invalid_code)
	}
	return c05_decode_envelope(c05_get(raw, c05_mcp_meta_key))!
}

pub fn correlation_decode_mcp_meta(input json2.Any) !json2.Any {
	return json2.Any(c05_decode_mcp_meta(input)!)
}

fn c05_adopt_parts(incoming_any json2.Any, local_run_id_any json2.Any, session_value json2.Any, scope_value json2.Any) !map[string]json2.Any {
	incoming := c05_validate_snapshot(incoming_any, true)!
	if !c05_has(incoming, 'runId') {
		return error(correlation_invalid_code)
	}
	incoming_run_id := c05_string_of(c05_get(incoming, 'runId')) or { '' }
	run_id := c05_valid_id(local_run_id_any)!
	if run_id == incoming_run_id {
		return error(correlation_invalid_code)
	}
	mut result := map[string]json2.Any{}
	result['runId'] = json2.Any(run_id)
	result['rootRunId'] = json2.Any(run_id)
	if !c05_is_null(session_value) {
		result['sessionId'] = c05_clone_json(session_value)
	} else if c05_has(incoming, 'sessionId') {
		result['sessionId'] = c05_clone_json(c05_get(incoming, 'sessionId'))
	}
	for key in ['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] {
		if c05_has(incoming, key) {
			ref := c05_require_obj(c05_get(incoming, key))!
			mut projected := c05_project_ref(ref)
			projected['verified'] = json2.Any(false)
			result[key] = json2.Any(projected)
		}
	}
	if !c05_is_null(scope_value) {
		result['scopeRef'] = json2.Any(c05_validate_ref(scope_value, ['scope'], true, false)!)
	}
	if c05_has(incoming, 'domainRefs') {
		mut refs := []json2.Any{}
		for item in c05_require_arr(c05_get(incoming, 'domainRefs'))! {
			if refs.len >= c05_max_worker_envelope_domain_refs {
				break
			}
			ref := c05_require_obj(item)!
			mut projected := c05_project_ref(ref)
			projected['verified'] = json2.Any(false)
			refs << json2.Any(projected)
		}
		result['domainRefs'] = json2.Any(refs)
	}
	mut links := []json2.Any{}
	if c05_has(incoming, 'causalLinks') {
		for item in c05_require_arr(c05_get(incoming, 'causalLinks'))! {
			link := c05_require_obj(item)!
			target := c05_require_obj(c05_get(link, 'target'))!
			mut projected_target := c05_project_ref(target)
			projected_target['verified'] = json2.Any(false)
			mut projected_link := map[string]json2.Any{}
			projected_link['type'] = c05_clone_json(c05_get(link, 'type'))
			projected_link['target'] = json2.Any(projected_target)
			links << json2.Any(projected_link)
		}
	}
	mut new_target := map[string]json2.Any{}
	new_target['source'] = json2.Any('praxo-core')
	new_target['type'] = json2.Any('run')
	new_target['id'] = json2.Any(incoming_run_id)
	new_target['verified'] = json2.Any(false)
	mut new_link := map[string]json2.Any{}
	new_link['type'] = json2.Any('links-run')
	new_link['target'] = json2.Any(new_target)
	new_key := c05_link_key(new_link)
	mut exists := false
	for item in links {
		existing := c05_require_obj(item)!
		if c05_link_key(existing) == new_key {
			exists = true
			break
		}
	}
	if !exists {
		links << json2.Any(new_link)
	}
	if links.len > 0 {
		if links.len > c05_max_causal_links {
			return error(correlation_invalid_code)
		}
		result['causalLinks'] = json2.Any(links)
	}
	return c05_validate_snapshot(json2.Any(result), false)!
}

pub fn correlation_adopt_context(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	mut incoming := json2.Any(json2.null)
	if c05_has(data, 'incoming') {
		incoming = c05_get(data, 'incoming')
	} else if c05_has(data, 'context') {
		incoming = c05_get(data, 'context')
	}
	local_run_id := c05_get_opt(data, 'local_run_id')
	session_value := c05_optional_field(data, 'session_id')
	scope_value := c05_optional_field(data, 'host_scope_ref')
	return json2.Any(c05_adopt_parts(incoming, local_run_id, session_value, scope_value)!)
}

pub fn correlation_adopt_worker_context(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	payload := c05_get_opt(data, 'payload')
	decoded := c05_decode_worker_payload(payload)!
	local_run_id := c05_get_opt(data, 'local_run_id')
	session_value := c05_optional_field(data, 'session_id')
	scope_value := c05_optional_field(data, 'host_scope_ref')
	return json2.Any(c05_adopt_parts(json2.Any(decoded), local_run_id, session_value, scope_value)!)
}

pub fn correlation_adopt_mcp_context(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	decoded := c05_decode_mcp_meta(c05_get_opt(data, 'meta'))!
	local_run_id := c05_get_opt(data, 'local_run_id')
	session_value := c05_optional_field(data, 'session_id')
	scope_value := c05_optional_field(data, 'host_scope_ref')
	return json2.Any(c05_adopt_parts(json2.Any(decoded), local_run_id, session_value, scope_value)!)
}
