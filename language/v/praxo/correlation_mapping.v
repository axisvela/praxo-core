module praxo

import x.json2

fn c05_text(record map[string]json2.Any, key string) !string {
	if !c05_has(record, key) {
		return error(correlation_invalid_code)
	}
	text := c05_string_of(c05_get(record, key)) or { return error(correlation_invalid_code) }
	if text.len == 0 || text != text.trim_space() || c05_has_control(text) {
		return error(correlation_invalid_code)
	}
	return text
}

fn c05_int_field(record map[string]json2.Any, key string, minimum i64) !i64 {
	if !c05_has(record, key) {
		return error(correlation_invalid_code)
	}
	value := c05_as_int_strict(c05_get(record, key)) or { return error(correlation_invalid_code) }
	if value < minimum {
		return error(correlation_invalid_code)
	}
	return value
}

fn c05_require_bool(record map[string]json2.Any, key string) !bool {
	if !c05_has(record, key) {
		return error(correlation_invalid_code)
	}
	value := c05_bool_of(c05_get(record, key)) or { return error(correlation_invalid_code) }
	return value
}

struct C05SnakeCamel {
	key     string
	value   json2.Any
	present bool
}

fn c05_snake_camel(record map[string]json2.Any, snake string, camel string) !C05SnakeCamel {
	has_snake := c05_has(record, snake)
	has_camel := c05_has(record, camel)
	if has_snake && has_camel {
		if !c05_json_equals(c05_get(record, snake), c05_get(record, camel)) {
			return error(correlation_invalid_code)
		}
	}
	if has_snake {
		return C05SnakeCamel{key: snake, value: c05_get(record, snake), present: true}
	}
	if has_camel {
		return C05SnakeCamel{key: camel, value: c05_get(record, camel), present: true}
	}
	return C05SnakeCamel{key: '', value: json2.null, present: false}
}

fn c05_product_type(product string, kind string) ?string {
	match product {
		'nomivela' {
			match kind {
				'registryAgent' { return 'registryAgent' }
				'namespace' { return 'namespace' }
				'instance' { return 'instance' }
				'evidence' { return 'external' }
				else { return none }
			}
		}
		'eidovela' {
			if kind == 'verifiedContext' {
				return 'principal'
			}
			return none
		}
		'symbivela' {
			if kind == 'approval' { return 'approval' }
			if kind == 'humanDecision' { return 'humanDecision' }
			return none
		}
		'rheovela' {
			if kind == 'process' { return 'process' }
			if kind == 'event' { return 'event' }
			return none
		}
		'aegivela' {
			if kind in ['policyEvaluation', 'policyDecision', 'approval', 'grant'] {
				return kind
			}
			if kind == 'evidence' { return 'external' }
			return none
		}
		'harmovela' {
			if kind == 'envelope' { return 'correlation' }
			if kind == 'event' { return 'event' }
			return none
		}
		'kelivela' {
			if kind == 'sandbox' { return 'sandbox' }
			if kind == 'operation' { return 'operation' }
			return none
		}
		'ontovela' {
			if kind in ['twin', 'assertion', 'snapshot', 'effect', 'receipt'] {
				return kind
			}
			return none
		}
		else { return none }
	}
}

fn c05_map_ref_internal(product_any json2.Any, kind_any json2.Any, record_any json2.Any, trusted bool) !map[string]json2.Any {
	product := c05_string_of(product_any) or { return error(correlation_invalid_code) }
	kind := c05_string_of(kind_any) or { return error(correlation_invalid_code) }
	core_type := c05_product_type(product, kind) or { return error(correlation_invalid_code) }
	record := c05_require_obj(record_any)!
	mut ref := map[string]json2.Any{}
	ref['source'] = json2.Any(product)
	ref['type'] = json2.Any(core_type)
	ref['id'] = json2.Any(c05_text(record, 'id')!)
	if c05_has(record, 'version') {
		ref['version'] = json2.Any(c05_text(record, 'version')!)
	}
	mut verified := false
	if c05_has(record, 'verified') {
		verified = c05_bool_of(c05_get(record, 'verified')) or { return error(correlation_invalid_code) }
	}
	ref['verified'] = json2.Any(if trusted { verified } else { false })
	return c05_validate_ref(json2.Any(ref), [core_type], true, !trusted)!
}

pub fn correlation_map_ref(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	mut trusted := false
	if c05_has(data, 'trusted') {
		trusted = c05_truthy(c05_get(data, 'trusted'))
	}
	ref := c05_map_ref_internal(c05_get_opt(data, 'product'), c05_get_opt(data, 'kind'), c05_get_opt(data, 'record'), trusted)!
	return json2.Any(ref)
}

pub fn correlation_map_nomivela_evidence(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	source := c05_text(record, 'source')!
	correlation_id := c05_text(record, 'correlationId')!
	mut evidence_id := json2.Any('${source}:${correlation_id}')
	if c05_has(record, 'id') {
		id_value := c05_get(record, 'id')
		if c05_truthy(id_value) {
			evidence_id = id_value
		}
	}
	evidence_text := c05_string_of(evidence_id) or { return error(correlation_invalid_code) }
	mut payload := map[string]json2.Any{}
	payload['id'] = json2.Any(evidence_text)
	if c05_has(record, 'version') {
		payload['version'] = c05_clone_json(c05_get(record, 'version'))
	}
	ref := c05_map_ref_internal(json2.Any('nomivela'), json2.Any('evidence'), json2.Any(payload), false)!
	return json2.Any(ref)
}

fn c05_validate_eidovela_instance(value json2.Any) !map[string]json2.Any {
	instance := c05_require_obj(value)!
	mut result := map[string]json2.Any{}
	for key in ['instanceId', 'agentId'] {
		result[key] = json2.Any(c05_text(instance, key)!)
	}
	state := c05_text(instance, 'state')!
	if state !in ['pending', 'active', 'quarantined', 'terminated', 'expired'] {
		return error(correlation_invalid_code)
	}
	result['state'] = json2.Any(state)
	result['generation'] = json2.Any(f64(c05_int_field(instance, 'generation', 1)!))
	result['tokenable'] = json2.Any(c05_require_bool(instance, 'tokenable')!)
	for key in ['namespace', 'workloadRegistrationId', 'workloadId', 'artifactDigest',
		'attestationRef', 'leaseExpiresAt'] {
		if c05_has(instance, key) {
			result[key] = json2.Any(c05_text(instance, key)!)
		}
	}
	return result
}

fn c05_map_eidovela_context(data map[string]json2.Any) !map[string]json2.Any {
	record := c05_require_obj(c05_get(data, 'record'))!
	profile := c05_string_of(c05_get_opt(data, 'profile')) or { return error(correlation_invalid_code) }
	if profile != 'v2' && profile != 'v3' {
		return error(correlation_invalid_code)
	}
	issuer := c05_text(record, 'issuer')!
	mut identity_type := ''
	if c05_has(record, 'identityType') {
		identity_value := c05_string_of(c05_get(record, 'identityType')) or {
			return error(correlation_invalid_code)
		}
		if identity_value !in ['interactive', 'autonomous', 'digitalEmployee', ''] {
			return error(correlation_invalid_code)
		}
		identity_type = identity_value
	}
	mut has_subject := false
	mut subject_id := ''
	if c05_has(record, 'subjectRef') {
		subject := c05_get(record, 'subjectRef')
		if subject is map[string]json2.Any {
			subject_map := subject as map[string]json2.Any
			subject_id = c05_text(subject_map, 'id')!
			has_subject = true
		} else if subject is string {
			subject_id = c05_text(record, 'subjectRef')!
			has_subject = true
		} else if !c05_is_null(subject) {
			return error(correlation_invalid_code)
		}
	}
	mut has_namespace := false
	mut namespace := ''
	if profile == 'v3' {
		if c05_has(record, 'tenant_id') {
			return error(correlation_invalid_code)
		}
		namespace = c05_text(record, 'namespace')!
		has_namespace = true
	}
	if !has_subject {
		mut agent_is_string := false
		if c05_has(record, 'agentId') {
			agent_is_string = c05_get(record, 'agentId') is string
		}
		if profile != 'v3' || identity_type != 'autonomous' || !agent_is_string {
			return error(correlation_invalid_code)
		}
	}
	mut result := map[string]json2.Any{}
	result['profile'] = json2.Any(profile)
	result['issuer'] = json2.Any(issuer)
	result['namespace'] = if has_namespace { json2.Any(namespace) } else { json2.null }
	if has_subject {
		namespace_part := if has_namespace { namespace } else { '-' }
		composite := '${issuer}:${namespace_part}:${subject_id}'
		mut payload := map[string]json2.Any{}
		payload['id'] = json2.Any(composite)
		payload['version'] = json2.Any(profile)
		if c05_has(record, 'verified') {
			payload['verified'] = c05_clone_json(c05_get(record, 'verified'))
		} else {
			payload['verified'] = json2.Any(false)
		}
		principal := c05_map_ref_internal(json2.Any('eidovela'),
			json2.Any('verifiedContext'), json2.Any(payload), false)!
		result['principalRef'] = json2.Any(principal)
	}
	for key in ['agentRef', 'agentId', 'registryClass', 'authorityRootRef', 'sponsorRef'] {
		if c05_has(record, key) {
			result[key] = json2.Any(c05_text(record, key)!)
		}
	}
	if c05_has(record, 'agentClass') {
		agent_class := c05_text(record, 'agentClass')!
		if agent_class !in ['twin', 'service', 'ephemeral'] {
			return error(correlation_invalid_code)
		}
		result['agentClass'] = json2.Any(agent_class)
	}
	if c05_has(record, 'identityType') {
		result['identityType'] = json2.Any(identity_type)
		if identity_type == 'autonomous' && c05_has(record, 'subjectRef') {
			return error(correlation_invalid_code)
		}
	}
	if c05_has(record, 'agentState') {
		state := c05_text(record, 'agentState')!
		if state !in ['draft', 'registered', 'approved', 'active', 'suspended', 'retired'] {
			return error(correlation_invalid_code)
		}
		result['agentState'] = json2.Any(state)
	}
	if c05_has(record, 'identityState') {
		state := c05_text(record, 'identityState')!
		if state !in ['allocated', 'bound', 'active', 'suspended', 'revoked'] {
			return error(correlation_invalid_code)
		}
		result['identityState'] = json2.Any(state)
	}
	for key in ['agentEpoch', 'identityEpoch'] {
		if c05_has(record, key) {
			result[key] = json2.Any(f64(c05_int_field(record, key, 1)!))
		}
	}
	if c05_has(record, 'tokenable') {
		result['tokenable'] = json2.Any(c05_require_bool(record, 'tokenable')!)
	}
	if c05_has(record, 'instance') {
		result['instance'] = json2.Any(c05_validate_eidovela_instance(c05_get(record, 'instance'))!)
	}
	if profile == 'v2' && c05_has(record, 'tenant_id') {
		raw := c05_string_of(c05_get(record, 'tenant_id')) or { return error(correlation_invalid_code) }
		if raw.trim_space() == '' {
			return error(correlation_invalid_code)
		}
		result['rawTenantClaim'] = json2.Any(raw)
	}
	return result
}

pub fn correlation_map_eidovela_context(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	return json2.Any(c05_map_eidovela_context(data)!)
}

fn c05_truthy_chain_last(record map[string]json2.Any, keys []string) json2.Any {
	for index, key in keys {
		value := c05_get_opt(record, key)
		if index == keys.len - 1 {
			return value
		}
		if c05_truthy(value) {
			return value
		}
	}
	return json2.null
}

fn c05_truthy_chain_or(record map[string]json2.Any, keys []string, fallback json2.Any) json2.Any {
	for key in keys {
		value := c05_get_opt(record, key)
		if c05_truthy(value) {
			return value
		}
	}
	return fallback
}

pub fn correlation_map_symbivela_record(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	record := c05_require_obj(c05_get(data, 'record'))!
	kind := c05_string_of(c05_get_opt(record, 'kind')) or { '' }
	source_system := c05_get_opt(record, 'source_system')
	if !c05_is_null(source_system) {
		source_text := c05_string_of(source_system) or { return error(correlation_invalid_code) }
		if source_text != 'aegivela' && source_text != 'symbivela' {
			return error(correlation_invalid_code)
		}
	}
	if kind == 'approval' {
		mut source := 'symbivela'
		if !c05_is_null(source_system) {
			source = c05_string_of(source_system) or { '' }
		}
		mut identifier := json2.Any(json2.null)
		if c05_has(record, 'approval_id') {
			value := c05_get(record, 'approval_id')
			if c05_truthy(value) {
				identifier = value
			}
		}
		if c05_is_null(identifier) {
			if c05_has(record, 'id') {
				identifier = c05_get(record, 'id')
			}
		}
		if source == 'aegivela' {
			if c05_has(record, 'source_ref') {
				value := c05_get(record, 'source_ref')
				if c05_truthy(value) {
					identifier = value
				}
			}
		} else if c05_has(record, 'source_ref') && !c05_is_null(c05_get(record, 'source_ref')) {
			identifier = json2.Any(c05_text(record, 'source_ref')!)
		}
		mut payload := map[string]json2.Any{}
		payload['id'] = identifier
		if c05_has(record, 'version') {
			payload['version'] = c05_clone_json(c05_get(record, 'version'))
		}
		ref := c05_map_ref_internal(json2.Any(source), json2.Any('approval'), json2.Any(payload), false)!
		return json2.Any(ref)
	}
	if kind == 'humanDecision' {
		identifier := c05_truthy_chain_last(record, ['decision_id', 'id'])
		mut payload := map[string]json2.Any{}
		payload['id'] = identifier
		if c05_has(record, 'version') {
			payload['version'] = c05_clone_json(c05_get(record, 'version'))
		}
		ref := c05_map_ref_internal(json2.Any('symbivela'), json2.Any('humanDecision'), json2.Any(payload), false)!
		if c05_has(record, 'context_digest') {
			mut result := map[string]json2.Any{}
			result['ref'] = json2.Any(ref)
			result['contextDigest'] = json2.Any(c05_text(record, 'context_digest')!)
			return json2.Any(result)
		}
		return json2.Any(ref)
	}
	return error(correlation_invalid_code)
}
