module praxo

import x.json2

fn c05_clone_obj(source map[string]json2.Any) map[string]json2.Any {
	cloned := c05_clone_json(json2.Any(source))
	return cloned as map[string]json2.Any
}

fn c05_bool_field_value(raw map[string]json2.Any, key string) bool {
	if !c05_has(raw, key) {
		return false
	}
	value := c05_get(raw, key)
	if value is bool {
		return value as bool
	}
	return false
}

fn c05_resolve_context(input json2.Any) !map[string]json2.Any {
	data := c05_require_obj(input)!
	explicit := c05_optional_field(data, 'explicit')
	ambient := c05_optional_field(data, 'ambient')
	mut untrusted_explicit := false
	if c05_has(data, 'untrusted_explicit') {
		untrusted_explicit = c05_truthy(c05_get(data, 'untrusted_explicit'))
	}
	if c05_is_null(explicit) && c05_is_null(ambient) {
		return error(correlation_invalid_code)
	}
	mut has_ambient := false
	mut ambient_map := map[string]json2.Any{}
	if !c05_is_null(ambient) {
		ambient_map = c05_validate_snapshot(ambient, false)!
		has_ambient = true
	}
	mut has_explicit := false
	mut explicit_map := map[string]json2.Any{}
	if !c05_is_null(explicit) {
		explicit_map = c05_validate_snapshot(explicit, untrusted_explicit)!
		has_explicit = true
	}
	if !has_explicit {
		return c05_clone_obj(ambient_map)
	}
	if !has_ambient {
		return c05_clone_obj(explicit_map)
	}
	a := c05_clone_obj(ambient_map)
	e := c05_clone_obj(explicit_map)
	for key in ['runId', 'rootRunId', 'sessionId', 'parentRunId'] {
		if c05_has(a, key) && c05_has(e, key) {
			av := c05_get(a, key)
			ev := c05_get(e, key)
			if c05_truthy(av) && c05_truthy(ev) {
				if !c05_json_equals(av, ev) {
					return error(correlation_conflict_code)
				}
			}
		}
	}
	ref_fields := ['scopeRef', 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef']
	for key in ref_fields {
		if c05_has(a, key) && c05_has(e, key) {
			am := c05_require_obj(c05_get(a, key))!
			em := c05_require_obj(c05_get(e, key))!
			if c05_ref_key(am) != c05_ref_key(em) {
				return error(correlation_conflict_code)
			}
		}
	}
	mut merged := c05_clone_obj(a)
	for key in ['runId', 'rootRunId', 'sessionId', 'parentRunId'] {
		if !c05_has(merged, key) && c05_has(e, key) {
			merged[key] = c05_clone_json(c05_get(e, key))
		}
	}
	for key in ['actionId', 'attemptId'] {
		if c05_has(e, key) {
			merged[key] = c05_clone_json(c05_get(e, key))
		}
	}
	for key in ref_fields {
		if c05_has(a, key) && c05_has(e, key) {
			am := c05_require_obj(c05_get(a, key))!
			em := c05_require_obj(c05_get(e, key))!
			mut merged_ref := c05_clone_obj(em)
			a_verified := c05_bool_field_value(am, 'verified')
			e_verified := c05_bool_field_value(em, 'verified')
			merged_ref['verified'] = json2.Any(a_verified && e_verified)
			merged[key] = json2.Any(merged_ref)
		} else if c05_has(e, key) {
			merged[key] = c05_clone_json(c05_get(e, key))
		}
	}
	mut domain_order := []string{}
	mut domain_by_key := map[string]map[string]json2.Any{}
	if c05_has(a, 'domainRefs') {
		for item in c05_require_arr(c05_get(a, 'domainRefs'))! {
			ref := c05_require_obj(item)!
			key := c05_ref_key(ref)
			if key !in domain_by_key {
				domain_order << key
			}
			domain_by_key[key] = c05_clone_obj(ref)
		}
	}
	if c05_has(e, 'domainRefs') {
		for item in c05_require_arr(c05_get(e, 'domainRefs'))! {
			ref := c05_require_obj(item)!
			key := c05_ref_key(ref)
			if key in domain_by_key {
				mut existing := c05_clone_obj(domain_by_key[key] or { map[string]json2.Any{} })
				existing_verified := c05_bool_field_value(existing, 'verified')
				ref_verified := c05_bool_field_value(ref, 'verified')
				existing['verified'] = json2.Any(existing_verified || ref_verified)
				domain_by_key[key] = c05_clone_obj(existing)
			} else {
				domain_order << key
				domain_by_key[key] = c05_clone_obj(ref)
			}
		}
	}
	if domain_order.len > 0 {
		mut refs := []json2.Any{cap: domain_order.len}
		for key in domain_order {
			refs << json2.Any(domain_by_key[key])
		}
		merged['domainRefs'] = json2.Any(refs)
	}
	mut link_order := []string{}
	mut links_by_key := map[string]json2.Any{}
	if c05_has(a, 'causalLinks') {
		for item in c05_require_arr(c05_get(a, 'causalLinks'))! {
			link := c05_require_obj(item)!
			key := c05_link_key(link)
			if key !in links_by_key {
				link_order << key
			}
			links_by_key[key] = c05_clone_json(item)
		}
	}
	if c05_has(e, 'causalLinks') {
		for item in c05_require_arr(c05_get(e, 'causalLinks'))! {
			link := c05_require_obj(item)!
			key := c05_link_key(link)
			if key !in links_by_key {
				link_order << key
			}
			links_by_key[key] = c05_clone_json(item)
		}
	}
	if link_order.len > 0 {
		mut links := []json2.Any{cap: link_order.len}
		for key in link_order {
			links << (links_by_key[key] or { json2.null })
		}
		merged['causalLinks'] = json2.Any(links)
	}
	return c05_validate_snapshot(json2.Any(merged), false)!
}

pub fn correlation_resolve_context(input json2.Any) !json2.Any {
	return json2.Any(c05_resolve_context(input)!)
}

pub fn correlation_project(input json2.Any) !json2.Any {
	data := c05_require_obj(input)!
	snapshot := c05_validate_snapshot(c05_get(data, 'snapshot'), false)!
	mut include_scope_ref := false
	if c05_has(data, 'include_scope_ref') {
		include_scope_ref = c05_truthy(c05_get(data, 'include_scope_ref'))
	}
	mut include_domain_refs := false
	if c05_has(data, 'include_domain_refs') {
		include_domain_refs = c05_truthy(c05_get(data, 'include_domain_refs'))
	}
	mut result := map[string]json2.Any{}
	result['specVersion'] = json2.Any(correlation_spec_version)
	for key in c05_string_fields {
		if c05_has(snapshot, key) {
			result[key] = c05_clone_json(c05_get(snapshot, key))
		}
	}
	for key in ['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] {
		if c05_has(snapshot, key) {
			ref := c05_require_obj(c05_get(snapshot, key))!
			result[key] = json2.Any(c05_project_ref(ref))
		}
	}
	if include_scope_ref && c05_has(snapshot, 'scopeRef') {
		ref := c05_require_obj(c05_get(snapshot, 'scopeRef'))!
		result['scopeRef'] = json2.Any(c05_project_ref(ref))
	}
	if include_domain_refs && c05_has(snapshot, 'domainRefs') {
		mut refs := []json2.Any{}
		for item in c05_require_arr(c05_get(snapshot, 'domainRefs'))! {
			ref := c05_require_obj(item)!
			refs << json2.Any(c05_project_ref(ref))
		}
		result['domainRefs'] = json2.Any(refs)
	}
	if c05_has(snapshot, 'causalLinks') {
		mut links := []json2.Any{}
		for item in c05_require_arr(c05_get(snapshot, 'causalLinks'))! {
			link := c05_require_obj(item)!
			target := c05_require_obj(c05_get(link, 'target'))!
			mut projected := map[string]json2.Any{}
			projected['type'] = c05_clone_json(c05_get(link, 'type'))
			projected['target'] = json2.Any(c05_project_ref(target))
			links << json2.Any(projected)
		}
		result['causalLinks'] = json2.Any(links)
	}
	return json2.Any(result)
}
