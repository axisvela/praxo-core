module spec05suite

import praxo
import x.json2

fn s05_has_key(value json2.Any, key string) bool {
	if value is map[string]json2.Any {
		raw := value as map[string]json2.Any
		return key in raw
	}
	return false
}

fn s05_str(value json2.Any, key string) string {
	return praxo.get_string(value, key) or { '' }
}

fn s05_arr(value json2.Any, key string) []json2.Any {
	return praxo.get_array(value, key)
}

fn s05_obj(m map[string]json2.Any) json2.Any {
	return json2.Any(m)
}

fn s05_ref(source string, rtype string, id string) json2.Any {
	return s05_obj({
		'source': json2.Any(source)
		'type':   json2.Any(rtype)
		'id':     json2.Any(id)
	})
}

fn s05_ref_verified(source string, rtype string, id string, verified bool) json2.Any {
	return s05_obj({
		'source':   json2.Any(source)
		'type':     json2.Any(rtype)
		'id':       json2.Any(id)
		'verified': json2.Any(verified)
	})
}

fn s05_validate(snapshot json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	return praxo.correlation_validate(json2.Any(input)) or {
		panic('SPEC05 validate failed: ' + err.msg())
	}
}

fn s05_validate_code(snapshot json2.Any) string {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	_ := praxo.correlation_validate(json2.Any(input)) or { return err.msg() }
	return 'ok'
}

fn s05_validate_ref(ref json2.Any, untrusted bool) json2.Any {
	mut input := map[string]json2.Any{}
	input['ref'] = ref
	input['untrusted'] = json2.Any(untrusted)
	return praxo.correlation_validate_ref(json2.Any(input)) or {
		panic('SPEC05 validate_ref failed: ' + err.msg())
	}
}

fn s05_start_run(parent json2.Any, run_id string, session json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['parent'] = parent
	input['run_id'] = json2.Any(run_id)
	if !(session is json2.Null) {
		input['session_id'] = session
	}
	return praxo.correlation_start_run(json2.Any(input)) or {
		panic('SPEC05 start_run failed: ' + err.msg())
	}
}

fn s05_start_action(snapshot json2.Any, action_id string) json2.Any {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	input['action_id'] = json2.Any(action_id)
	return praxo.correlation_start_action(json2.Any(input)) or {
		panic('SPEC05 start_action failed: ' + err.msg())
	}
}

fn s05_start_attempt(snapshot json2.Any, attempt_id string) json2.Any {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	input['attempt_id'] = json2.Any(attempt_id)
	return praxo.correlation_start_attempt(json2.Any(input)) or {
		panic('SPEC05 start_attempt failed: ' + err.msg())
	}
}

fn s05_authorize_retry(data json2.Any) json2.Any {
	return praxo.correlation_authorize_retry(data) or {
		panic('SPEC05 authorize_retry failed: ' + err.msg())
	}
}

fn s05_resume_run(previous json2.Any, new_run_id string, checkpoint json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['previous'] = previous
	input['new_run_id'] = json2.Any(new_run_id)
	if !(checkpoint is json2.Null) {
		input['checkpoint_ref'] = checkpoint
	}
	return praxo.correlation_resume_run(json2.Any(input)) or {
		panic('SPEC05 resume_run failed: ' + err.msg())
	}
}

fn s05_add_causal_link(snapshot json2.Any, link json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	input['link'] = link
	return praxo.correlation_add_causal_link(json2.Any(input)) or {
		panic('SPEC05 add_causal_link failed: ' + err.msg())
	}
}

fn s05_add_domain_ref(snapshot json2.Any, ref json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	input['ref'] = ref
	return praxo.correlation_add_domain_ref(json2.Any(input)) or {
		panic('SPEC05 add_domain_ref failed: ' + err.msg())
	}
}

fn s05_project(snapshot json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	return praxo.correlation_project(json2.Any(input)) or {
		panic('SPEC05 project failed: ' + err.msg())
	}
}

fn s05_encode_worker(snapshot json2.Any) string {
	mut input := map[string]json2.Any{}
	input['snapshot'] = snapshot
	value := praxo.correlation_encode_worker(json2.Any(input)) or {
		panic('SPEC05 encode_worker failed: ' + err.msg())
	}
	return praxo.as_string(value) or { '' }
}

fn s05_decode_observation(headers json2.Any) json2.Any {
	return praxo.correlation_decode_observation(headers) or {
		panic('SPEC05 decode_observation failed: ' + err.msg())
	}
}

fn s05_decode_observation_code(headers json2.Any) string {
	_ := praxo.correlation_decode_observation(headers) or { return err.msg() }
	return 'ok'
}

fn s05_decode_worker_code(payload string) string {
	_ := praxo.correlation_decode_worker(json2.Any(payload)) or { return err.msg() }
	return 'ok'
}

fn s05_adopt_worker(payload string, local_run_id string) json2.Any {
	mut input := map[string]json2.Any{}
	input['payload'] = json2.Any(payload)
	input['local_run_id'] = json2.Any(local_run_id)
	return praxo.correlation_adopt_worker_context(json2.Any(input)) or {
		panic('SPEC05 adopt_worker_context failed: ' + err.msg())
	}
}

fn s05_map_ref(product string, kind string, record json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['product'] = json2.Any(product)
	input['kind'] = json2.Any(kind)
	input['record'] = record
	return praxo.correlation_map_ref(json2.Any(input)) or {
		panic('SPEC05 map_ref failed: ' + err.msg())
	}
}

fn s05_map_nomivela_evidence(record json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['record'] = record
	return praxo.correlation_map_nomivela_evidence(json2.Any(input)) or {
		panic('SPEC05 map_nomivela_evidence failed: ' + err.msg())
	}
}

fn s05_map_eidovela_context(record json2.Any, profile string) json2.Any {
	mut input := map[string]json2.Any{}
	input['record'] = record
	input['profile'] = json2.Any(profile)
	return praxo.correlation_map_eidovela_context(json2.Any(input)) or {
		panic('SPEC05 map_eidovela_context failed: ' + err.msg())
	}
}

fn s05_map_eidovela_code(record json2.Any, profile string) string {
	mut input := map[string]json2.Any{}
	input['record'] = record
	input['profile'] = json2.Any(profile)
	_ := praxo.correlation_map_eidovela_context(json2.Any(input)) or { return err.msg() }
	return 'ok'
}

fn s05_map_ontovela_assertion(record json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['record'] = record
	return praxo.correlation_map_ontovela_assertion(json2.Any(input)) or {
		panic('SPEC05 map_ontovela_assertion failed: ' + err.msg())
	}
}

fn s05_map_ontovela_assertion_code(record json2.Any) string {
	mut input := map[string]json2.Any{}
	input['record'] = record
	_ := praxo.correlation_map_ontovela_assertion(json2.Any(input)) or { return err.msg() }
	return 'ok'
}

fn s05_map_ontovela_effect(record json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['record'] = record
	return praxo.correlation_map_ontovela_effect(json2.Any(input)) or {
		panic('SPEC05 map_ontovela_effect failed: ' + err.msg())
	}
}

fn s05_map_harmovela_envelope(record json2.Any) json2.Any {
	mut input := map[string]json2.Any{}
	input['record'] = record
	return praxo.correlation_map_harmovela_envelope(json2.Any(input)) or {
		panic('SPEC05 map_harmovela_envelope failed: ' + err.msg())
	}
}

fn s05_ref_key_string(ref json2.Any) string {
	source := s05_str(ref, 'source')
	rtype := s05_str(ref, 'type')
	id := s05_str(ref, 'id')
	version := s05_str(ref, 'version')
	return '${source.len}:${source}|${rtype.len}:${rtype}|${id.len}:${id}|${version.len}:${version}'
}

fn s05_link_types(links []json2.Any) []json2.Any {
	mut out := []json2.Any{cap: links.len}
	for link in links {
		out << json2.Any(s05_str(link, 'type'))
	}
	return out
}

fn s05_link_target_types(links []json2.Any) []json2.Any {
	mut out := []json2.Any{cap: links.len}
	for link in links {
		target := praxo.get(link, 'target') or { json2.null }
		out << json2.Any(s05_str(target, 'type'))
	}
	return out
}
