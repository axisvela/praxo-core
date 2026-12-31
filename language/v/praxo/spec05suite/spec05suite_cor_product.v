module spec05suite

import praxo
import x.json2

fn cor_otlp_payload(_data json2.Any) json2.Any {
	return s05_obj({
		'status':   json2.Any('not-run-in-core-model')
		'requires': json2.Any('adapter lifecycle OTLP collector harness')
	})
}

fn cor_missing_context(_data json2.Any) json2.Any {
	observation := s05_decode_observation_code(s05_obj({}))
	payload := '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}'
	worker := s05_decode_worker_code(payload)
	return s05_obj({
		'observation': json2.Any(observation)
		'worker':      json2.Any(worker)
	})
}

fn cor_identity_separation(_data json2.Any) json2.Any {
	first_record := s05_obj({
		'issuer':     json2.Any('https://idp-a.example')
		'namespace':  json2.Any('ns-a')
		'subjectRef': s05_obj({'id': json2.Any('agent-1')})
	})
	second_record := s05_obj({
		'issuer':     json2.Any('https://idp-b.example')
		'namespace':  json2.Any('ns-b')
		'subjectRef': s05_obj({'id': json2.Any('agent-1')})
	})
	first := s05_map_eidovela_context(first_record, 'v3')
	second := s05_map_eidovela_context(second_record, 'v3')
	first_ref := praxo.get(first, 'principalRef') or { json2.null }
	second_ref := praxo.get(second, 'principalRef') or { json2.null }
	return s05_obj({
		'distinct': json2.Any(s05_str(first_ref, 'id') != s05_str(second_ref, 'id'))
		'issuers':  json2.Any([json2.Any(s05_str(first, 'issuer')), json2.Any(s05_str(second, 'issuer'))])
	})
}

fn cor_epoch_change(_data json2.Any) json2.Any {
	first := s05_map_ref('nomivela', 'registryAgent', s05_obj({
		'id':      json2.Any('agent-1')
		'version': json2.Any('epoch-1')
	}))
	second := s05_map_ref('nomivela', 'registryAgent', s05_obj({
		'id':      json2.Any('agent-1')
		'version': json2.Any('epoch-2')
	}))
	distinct_epochs := if s05_ref_key_string(first) != s05_ref_key_string(second) { 1 } else { 0 }
	snap := s05_start_run(json2.null, 'run-1', json2.null)
	action := s05_start_action(snap, 'action-1')
	first_attempt := s05_start_attempt(action, 'att-1')
	second_attempt := s05_start_attempt(first_attempt, 'att-2')
	return s05_obj({
		'distinctEpochRefs': json2.Any(f64(distinct_epochs))
		'attempts':          json2.Any([json2.Any(s05_str(first_attempt, 'attemptId')), json2.Any(s05_str(second_attempt, 'attemptId'))])
	})
}

fn cor_nomivela_evidence(_data json2.Any) json2.Any {
	mut snap := s05_start_run(json2.null, 'run-1', json2.null)
	one := s05_map_nomivela_evidence(s05_obj({
		'source':        json2.Any('registry-a')
		'correlationId': json2.Any('c-1')
	}))
	two := s05_map_nomivela_evidence(s05_obj({
		'source':        json2.Any('registry-b')
		'correlationId': json2.Any('c-1')
	}))
	snap = s05_add_domain_ref(s05_add_domain_ref(snap, one), two)
	distinct := s05_arr(snap, 'domainRefs').len
	snap = s05_add_domain_ref(snap, one)
	return s05_obj({
		'distinctFacts':   json2.Any(f64(distinct))
		'redeliveryCount': json2.Any(f64(s05_arr(snap, 'domainRefs').len - 1))
	})
}

fn cor_eidovela_profiles(_data json2.Any) json2.Any {
	v3_record := s05_obj({
		'issuer':     json2.Any('idp')
		'namespace':  json2.Any('ns-1')
		'subjectRef': s05_obj({'id': json2.Any('user-1')})
	})
	v3 := s05_map_eidovela_context(v3_record, 'v3')
	v2_record := s05_obj({
		'issuer':     json2.Any('idp')
		'subjectRef': s05_obj({'id': json2.Any('user-1')})
		'tenant_id':  json2.Any('legacy')
	})
	v2 := s05_map_eidovela_context(v2_record, 'v2')
	rejected_record := s05_obj({
		'issuer':     json2.Any('idp')
		'namespace':  json2.Any('ns-1')
		'tenant_id':  json2.Any('legacy')
		'subjectRef': s05_obj({'id': json2.Any('user-1')})
	})
	rejected := s05_map_eidovela_code(rejected_record, 'v3')
	namespace_any := praxo.get(v2, 'namespace') or { json2.null }
	raw_tenant := s05_str(v2, 'rawTenantClaim')
	return s05_obj({
		'v3Namespace':      json2.Any(s05_str(v3, 'namespace'))
		'v2Namespace':      namespace_any
		'v2RawTenant':      json2.Any(raw_tenant)
		'v3LegacyRejected': json2.Any(rejected)
	})
}

fn cor_ontovela_twin_agent(_data json2.Any) json2.Any {
	twin := s05_map_ref('ontovela', 'twin', s05_obj({'id': json2.Any('agent-1')}))
	agent := s05_map_ref('nomivela', 'registryAgent', s05_obj({'id': json2.Any('agent-1')}))
	observed_record := s05_obj({
		'id':             json2.Any('assert-1')
		'source':         json2.Any('unverified')
		'stateKind':      json2.Any('observed')
		'sourceVerified': json2.Any(false)
		'sourceClass':    json2.Any('independent-observer')
		'evidenceRef':    s05_ref('kelivela', 'receipt', 'r-1')
	})
	observed := s05_map_ontovela_assertion_code(observed_record)
	return s05_obj({
		'refsDistinct':        json2.Any(s05_ref_key_string(twin) != s05_ref_key_string(agent))
		'unauthorizedObserved': json2.Any(observed)
	})
}

fn cor_bitemporal_versions(_data json2.Any) json2.Any {
	mut snap := s05_start_run(json2.null, 'run-1', json2.null)
	one := s05_obj({
		'source':  json2.Any('aegivela')
		'type':    json2.Any('policyDecision')
		'id':      json2.Any('dec-1')
		'version': json2.Any('1')
	})
	two := s05_obj({
		'source':  json2.Any('aegivela')
		'type':    json2.Any('policyDecision')
		'id':      json2.Any('dec-1')
		'version': json2.Any('2')
	})
	snap = s05_add_domain_ref(s05_add_domain_ref(snap, one), two)
	mut versions := []json2.Any{}
	for ref in s05_arr(snap, 'domainRefs') {
		versions << json2.Any(s05_str(ref, 'version'))
	}
	return s05_obj({
		'distinctVersions': json2.Any(f64(s05_arr(snap, 'domainRefs').len))
		'versions':         json2.Any(versions)
	})
}

fn cor_approval_state_change(_data json2.Any) json2.Any {
	mut snap := s05_start_run(json2.null, 'run-1', json2.null)
	approval_link := s05_obj({
		'type':   json2.Any('approved-by')
		'target': s05_ref('symbivela', 'approval', 'appr-1')
	})
	snap = s05_add_causal_link(snap, approval_link)
	stale_record := s05_obj({
		'id':             json2.Any('assert-1')
		'source':         json2.Any('sensor')
		'stateKind':      json2.Any('observed')
		'basisStatus':    json2.Any('stale')
		'sourceVerified': json2.Any(true)
		'sourceClass':    json2.Any('independent-observer')
		'evidenceRef':    s05_ref('kelivela', 'receipt', 'r-1')
	})
	stale := s05_map_ontovela_assertion(stale_record)
	evaluation_link := s05_obj({
		'type':   json2.Any('evaluated-by')
		'target': s05_ref('aegivela', 'policyEvaluation', 'eval-2')
	})
	snap = s05_add_causal_link(snap, evaluation_link)
	return s05_obj({
		'basisStatus': json2.Any(s05_str(stale, 'basisStatus'))
		'linkTypes':   json2.Any(s05_link_types(s05_arr(snap, 'causalLinks')))
	})
}

fn cor_state_kind_effect(_data json2.Any) json2.Any {
	mapped := s05_map_ontovela_effect(s05_obj({
		'effectId':    json2.Any('effect-1')
		'stateKind':   json2.Any('simulated')
		'evidenceRef': s05_ref('kelivela', 'receipt', 'r-1')
	}))
	retry := s05_authorize_retry(s05_obj({
		'effectCertainty': json2.Any('unknown')
	}))
	effect_ref := praxo.get(mapped, 'effectRef') or { json2.null }
	return s05_obj({
		'stateKind':         json2.Any(s05_str(mapped, 'stateKind'))
		'effectType':        json2.Any(s05_str(effect_ref, 'type'))
		'unknownRetryAllow': json2.Any(praxo.get_bool(retry, 'allowRetry', false))
	})
}

fn cor_world_ingest(_data json2.Any) json2.Any {
	mapped := s05_map_ontovela_effect(s05_obj({
		'effectId':    json2.Any('effect-1')
		'stateKind':   json2.Any('reported')
		'evidenceRef': s05_ref('kelivela', 'receipt', 'r-1')
	}))
	effect_ref := praxo.get(mapped, 'effectRef') or { json2.null }
	mut snap := s05_start_run(json2.null, 'run-1', json2.null)
	snap = s05_add_domain_ref(snap, effect_ref)
	snap = s05_add_domain_ref(snap, effect_ref)
	effects := s05_arr(snap, 'domainRefs').len
	snap = s05_add_domain_ref(snap, s05_ref('ontovela', 'assertion', 'effect:effect-1'))
	snap = s05_add_domain_ref(snap, s05_ref('ontovela', 'assertion', 'effect:effect-1:alt'))
	return s05_obj({
		'sameEffectCount': json2.Any(f64(effects))
		'assertionCount':  json2.Any(f64(s05_arr(snap, 'domainRefs').len - effects))
	})
}

fn cor_trace_vs_world(_data json2.Any) json2.Any {
	headers := s05_obj({
		'traceparent': json2.Any('00-0123456789abcdef0123456789abcdef-0123456789abcdef-01')
	})
	decoded := s05_decode_observation(headers)
	envelope := s05_map_harmovela_envelope(s05_obj({
		'id':             json2.Any('env-1')
		'source':         json2.Any('symbivela')
		'causation_id':   json2.Any('env-0')
		'correlation_id': json2.Any('corr-1')
	}))
	links := s05_arr(envelope, 'causalLinks')
	mut causation_type := ''
	if links.len > 0 {
		causation_type = s05_str(links[0], 'type')
	}
	return s05_obj({
		'traceLinks':     json2.Any(f64(s05_arr(decoded, 'causalLinks').len))
		'causationLinks': json2.Any(f64(links.len))
		'causationType':  json2.Any(causation_type)
	})
}
