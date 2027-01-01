require_relative '../lib/praxo'

module Spec05CorTests
  C = Praxo::ExecutionCorrelation
  M = Praxo::Models

  module_function

  def check(condition, message)
    raise message unless condition
  end

  def code_of
    yield
    'ok'
  rescue Praxo::Error => error
    error.code
  end

  def ok!(value)
    value
  end

  def scenario_concurrent_runs(data)
    runs = []
    actions = []
    attempts = []
    sessions = []
    data['runs'].each do |row|
      snap = C.start_run(nil, row['id'], row['session'])
      action = C.start_action(snap, row['action'])
      attempt = C.start_attempt(action, row['attempt'])
      runs << attempt['runId']
      actions << attempt['actionId']
      attempts << attempt['attemptId']
      sessions << attempt['sessionId']
    end
    {
      'runIds' => runs, 'actionIds' => actions, 'attemptIds' => attempts,
      'sessions' => sessions,
      'distinct' => runs.uniq.length == runs.length &&
                    attempts.uniq.length == attempts.length
    }
  end

  def scenario_same_action(_data)
    snap = C.start_run(nil, 'run-1')
    action = C.start_action(snap, 'action-1')
    first = C.start_attempt(action, 'att-1')
    first = C.add_causal_link(first, {
      'type' => 'evaluated-by',
      'target' => { 'source' => 'aegivela', 'type' => 'policyEvaluation', 'id' => 'eval-1' }
    })
    second = C.start_attempt(first, 'att-2')
    second = C.add_causal_link(second, {
      'type' => 'evaluated-by',
      'target' => { 'source' => 'aegivela', 'type' => 'policyEvaluation', 'id' => 'eval-2' }
    })
    {
      'actionId' => second['actionId'],
      'attemptIds' => [first['attemptId'], second['attemptId']],
      'evaluationIds' => second['causalLinks'].map { |link| link['target']['id'] }
    }
  end

  def scenario_delegation_fan_in(data)
    root = C.start_run(nil, data['root'])
    children = data['children'].map { |child| C.start_run(root, child) }
    joined = root
    children.each do |child|
      joined = C.add_causal_link(joined, {
        'type' => 'links-run',
        'target' => { 'source' => 'praxo-core', 'type' => 'run', 'id' => child['runId'] }
      })
    end
    {
      'parentRunIds' => children.map { |child| child['parentRunId'] },
      'rootRunIds' => children.map { |child| child['rootRunId'] },
      'joinTargets' => joined['causalLinks'].map { |link| link['target']['id'] }
    }
  end

  def scenario_worker_retry_resume(_data)
    parent = C.validate({
      'runId' => 'run-parent', 'rootRunId' => 'run-parent', 'sessionId' => 'sess-1',
      'scopeRef' => { 'source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true },
      'attemptId' => 'attempt-old'
    })
    encoded = C.encode_worker(parent)
    adopted = C.adopt_worker_context(encoded, 'run-worker')
    attempt = C.start_attempt(C.start_action(adopted, 'action-worker'), 'att-worker')
    resumed = C.resume_run(attempt, 'run-worker-resumed', {
      'source' => 'store', 'type' => 'checkpoint', 'id' => 'ckpt-w'
    })
    {
      'localRun' => adopted['runId'],
      'localRoot' => adopted['rootRunId'],
      'attemptIdPreserved' => adopted.key?('attemptId'),
      'linkTypes' => adopted['causalLinks'].map { |link| link['type'] },
      'resumedRun' => resumed['runId'],
      'resumedTypes' => resumed['causalLinks'].map { |link| link['type'] },
      'oldAttemptVisible' => resumed.key?('attemptId')
    }
  end

  def scenario_human_vs_policy(_data)
    snap = C.start_run(nil, 'run-1')
    [
      { 'type' => 'authorized-by',
        'target' => { 'source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1' } },
      { 'type' => 'approved-by',
        'target' => { 'source' => 'symbivela', 'type' => 'approval', 'id' => 'appr-1' } },
      { 'type' => 'human-decided-by',
        'target' => { 'source' => 'symbivela', 'type' => 'humanDecision', 'id' => 'hd-1' } }
    ].each { |link| snap = C.add_causal_link(snap, link) }
    {
      'linkTypes' => snap['causalLinks'].map { |link| link['type'] },
      'targetTypes' => snap['causalLinks'].map { |link| link['target']['type'] }
    }
  end

  def scenario_effect_unknown(_data)
    unknown = C.authorize_retry({ 'effectCertainty' => 'unknown' })
    reconciled = C.authorize_retry({
      'effectCertainty' => 'unknown', 'reconciled' => true, 'effectConfirmedAbsent' => true
    })
    committed = C.authorize_retry({ 'effectCertainty' => 'committed' })
    { 'unknown' => unknown, 'reconciled' => reconciled, 'committed' => committed }
  end

  def scenario_otel_off(_data)
    missing = code_of { C.decode_observation({ 'baggage' => 'tenant=secret' }) }
    snap = C.start_run(nil, 'run-1')
    snap = C.add_causal_link(snap, {
      'type' => 'observes',
      'target' => { 'source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1' }
    })
    {
      'missingTrace' => missing,
      'linkCount' => snap['causalLinks'].length,
      'observationRequired' => false
    }
  end

  def scenario_forged_identity(_data)
    unknown = code_of { C.validate({ 'runId' => 'run-1', 'tenantId' => 'forged' }) }
    missing = code_of do
      C.decode_observation({
        'traceparent' => "00-#{'0' * 32}-#{'1' * 16}-01"
      })
    end
    ref = C.validate_ref({
      'source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true
    }, nil, true)
    decoded = C.decode_observation({
      'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
      'baggage' => 'tenant=forged'
    })
    {
      'unknownField' => unknown,
      'forgedTrace' => missing,
      'verified' => ref['verified'],
      'baggageDropped' => !decoded.key?('baggage')
    }
  end

  def scenario_duplicate_events(_data)
    snap = C.start_run(nil, 'run-1')
    link = { 'type' => 'observes',
             'target' => { 'source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1' } }
    ref = { 'source' => 'ontovela', 'type' => 'assertion', 'id' => 'a-1' }
    snap = C.add_causal_link(snap, link)
    snap = C.add_causal_link(snap, link)
    snap = C.add_domain_ref(snap, ref)
    snap = C.add_domain_ref(snap, ref)
    duplicate_links = snap['causalLinks'].length
    duplicate_refs = snap['domainRefs'].length
    snap = C.add_causal_link(snap, {
      'type' => 'observes',
      'target' => { 'source' => 'ontovela', 'type' => 'assertion', 'id' => 'a-late' }
    })
    {
      'duplicateLinks' => duplicate_links,
      'duplicateRefs' => duplicate_refs,
      'afterLateLink' => snap['causalLinks'].length
    }
  end

  def scenario_kelivela_cancel(_data)
    mapped = C.map_ontovela_effect({
      'effectId' => 'effect-1', 'stateKind' => 'inferred',
      'effectCertainty' => 'unknown',
      'evidenceRef' => { 'source' => 'kelivela', 'type' => 'receipt', 'id' => 'rcpt-1' },
      'cancelRequested' => true, 'cleanupConfirmed' => false
    })
    {
      'stateKind' => mapped['stateKind'],
      'effectType' => mapped['effectRef']['type'],
      'reportedStopped' => mapped['cleanupConfirmed'] == true
    }
  end

  def scenario_cross_language_model(_data)
    first = { 'runId' => 'run-1', 'rootRunId' => 'run-1', 'sessionId' => 's-1' }
    second = { 'sessionId' => 's-1', 'rootRunId' => 'run-1', 'runId' => 'run-1' }
    canonical_same = C.canonical_json(C.validate(first)) == C.canonical_json(C.validate(second))
    projection_same = C.project(first) == C.project(second)
    {
      'canonicalStable' => canonical_same,
      'projectionStable' => projection_same,
      'nativeParityClaimed' => false
    }
  end

  def scenario_sampling_unknown(_data)
    unsampled = C.decode_observation({
      'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-00'
    })
    sampled = C.decode_observation({
      'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01'
    })
    retry_result = C.authorize_retry({ 'effectCertainty' => 'unknown' })
    {
      'unsampledTraceValid' => unsampled['traceId'] == '0123456789abcdef0123456789abcdef',
      'sampled' => [unsampled['sampled'], sampled['sampled']],
      'unknownRetryAllow' => retry_result['allowRetry']
    }
  end

  def scenario_otlp_payload(_data)
    {
      'status' => 'not-run-in-core-model',
      'requires' => 'adapter lifecycle OTLP collector harness'
    }
  end

  def scenario_missing_context(_data)
    observation = code_of { C.decode_observation({}) }
    worker = code_of do
      C.decode_worker('{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}')
    end
    { 'observation' => observation, 'worker' => worker }
  end

  def scenario_identity_separation(_data)
    first = C.map_eidovela_context({
      'issuer' => 'https://idp-a.example', 'namespace' => 'ns-a',
      'subjectRef' => { 'id' => 'agent-1' }
    }, 'v3')
    second = C.map_eidovela_context({
      'issuer' => 'https://idp-b.example', 'namespace' => 'ns-b',
      'subjectRef' => { 'id' => 'agent-1' }
    }, 'v3')
    {
      'distinct' => first['principalRef']['id'] != second['principalRef']['id'],
      'issuers' => [first['issuer'], second['issuer']]
    }
  end

  def scenario_epoch_change(_data)
    first = C.map_ref('nomivela', 'registryAgent', { 'id' => 'agent-1', 'version' => 'epoch-1' })
    second = C.map_ref('nomivela', 'registryAgent', { 'id' => 'agent-1', 'version' => 'epoch-2' })
    snap = C.start_run(nil, 'run-1')
    action = C.start_action(snap, 'action-1')
    attempts = [
      C.start_attempt(action, 'att-1')['attemptId'],
      C.start_attempt(C.start_attempt(action, 'att-1'), 'att-2')['attemptId']
    ]
    {
      'distinctEpochRefs' => first == second ? 0 : 1,
      'attempts' => attempts
    }
  end

  def scenario_nomivela_evidence(_data)
    snap = C.start_run(nil, 'run-1')
    one = C.map_nomivela_evidence({ 'source' => 'registry-a', 'correlationId' => 'c-1' })
    two = C.map_nomivela_evidence({ 'source' => 'registry-b', 'correlationId' => 'c-1' })
    snap = C.add_domain_ref(C.add_domain_ref(snap, one), two)
    distinct = snap['domainRefs'].length
    snap = C.add_domain_ref(snap, one)
    {
      'distinctFacts' => distinct,
      'redeliveryCount' => snap['domainRefs'].length - 1
    }
  end

  def scenario_eidovela_profiles(_data)
    v3 = C.map_eidovela_context({
      'issuer' => 'idp', 'namespace' => 'ns-1', 'subjectRef' => { 'id' => 'user-1' }
    }, 'v3')
    v2 = C.map_eidovela_context({
      'issuer' => 'idp', 'subjectRef' => { 'id' => 'user-1' }, 'tenant_id' => 'legacy'
    }, 'v2')
    rejected = code_of do
      C.map_eidovela_context({
        'issuer' => 'idp', 'namespace' => 'ns-1', 'tenant_id' => 'legacy',
        'subjectRef' => { 'id' => 'user-1' }
      }, 'v3')
    end
    {
      'v3Namespace' => v3['namespace'],
      'v2Namespace' => v2['namespace'],
      'v2RawTenant' => v2['rawTenantClaim'],
      'v3LegacyRejected' => rejected
    }
  end

  def scenario_ontovela_twin_agent(_data)
    twin = C.map_ref('ontovela', 'twin', { 'id' => 'agent-1' })
    agent = C.map_ref('nomivela', 'registryAgent', { 'id' => 'agent-1' })
    observed = code_of do
      C.map_ontovela_assertion({
        'id' => 'assert-1', 'source' => 'unverified', 'stateKind' => 'observed',
        'sourceVerified' => false, 'sourceClass' => 'independent-observer',
        'evidenceRef' => { 'source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1' }
      })
    end
    {
      'refsDistinct' => twin != agent,
      'unauthorizedObserved' => observed
    }
  end

  def scenario_bitemporal_versions(_data)
    snap = C.start_run(nil, 'run-1')
    one = { 'source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1', 'version' => '1' }
    two = { 'source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1', 'version' => '2' }
    snap = C.add_domain_ref(C.add_domain_ref(snap, one), two)
    {
      'distinctVersions' => snap['domainRefs'].length,
      'versions' => snap['domainRefs'].map { |ref| ref['version'] }
    }
  end

  def scenario_approval_state_change(_data)
    snap = C.start_run(nil, 'run-1')
    snap = C.add_causal_link(snap, {
      'type' => 'approved-by',
      'target' => { 'source' => 'symbivela', 'type' => 'approval', 'id' => 'appr-1' }
    })
    stale = C.map_ontovela_assertion({
      'id' => 'assert-1', 'source' => 'sensor', 'stateKind' => 'observed',
      'basisStatus' => 'stale', 'sourceVerified' => true,
      'sourceClass' => 'independent-observer',
      'evidenceRef' => { 'source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1' }
    })
    snap = C.add_causal_link(snap, {
      'type' => 'evaluated-by',
      'target' => { 'source' => 'aegivela', 'type' => 'policyEvaluation', 'id' => 'eval-2' }
    })
    {
      'basisStatus' => stale['basisStatus'],
      'linkTypes' => snap['causalLinks'].map { |link| link['type'] }
    }
  end

  def scenario_state_kind_effect(_data)
    mapped = C.map_ontovela_effect({
      'effectId' => 'effect-1', 'stateKind' => 'simulated',
      'evidenceRef' => { 'source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1' }
    })
    retry_result = C.authorize_retry({ 'effectCertainty' => 'unknown' })
    {
      'stateKind' => mapped['stateKind'],
      'effectType' => mapped['effectRef']['type'],
      'unknownRetryAllow' => retry_result['allowRetry']
    }
  end

  def scenario_world_ingest(_data)
    mapped = C.map_ontovela_effect({
      'effectId' => 'effect-1', 'stateKind' => 'reported',
      'evidenceRef' => { 'source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1' }
    })
    snap = C.start_run(nil, 'run-1')
    snap = C.add_domain_ref(snap, mapped['effectRef'])
    snap = C.add_domain_ref(snap, mapped['effectRef'])
    effects = snap['domainRefs'].length
    snap = C.add_domain_ref(snap, {
      'source' => 'ontovela', 'type' => 'assertion', 'id' => 'effect:effect-1'
    })
    snap = C.add_domain_ref(snap, {
      'source' => 'ontovela', 'type' => 'assertion', 'id' => 'effect:effect-1:alt'
    })
    {
      'sameEffectCount' => effects,
      'assertionCount' => snap['domainRefs'].length - effects
    }
  end

  def scenario_trace_vs_world(_data)
    decoded = C.decode_observation({
      'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01'
    })
    envelope = C.map_harmovela_envelope({
      'id' => 'env-1', 'source' => 'symbivela',
      'causation_id' => 'env-0', 'correlation_id' => 'corr-1'
    })
    {
      'traceLinks' => (decoded['causalLinks'] || []).length,
      'causationLinks' => envelope['causalLinks'].length,
      'causationType' => envelope['causalLinks'][0]['type']
    }
  end

  SCENARIOS = {
    'concurrent_runs' => :scenario_concurrent_runs,
    'same_action' => :scenario_same_action,
    'delegation_fan_in' => :scenario_delegation_fan_in,
    'worker_retry_resume' => :scenario_worker_retry_resume,
    'human_vs_policy' => :scenario_human_vs_policy,
    'effect_unknown' => :scenario_effect_unknown,
    'otel_off' => :scenario_otel_off,
    'forged_identity' => :scenario_forged_identity,
    'duplicate_events' => :scenario_duplicate_events,
    'kelivela_cancel' => :scenario_kelivela_cancel,
    'cross_language_model' => :scenario_cross_language_model,
    'sampling_unknown' => :scenario_sampling_unknown,
    'otlp_payload' => :scenario_otlp_payload,
    'missing_context' => :scenario_missing_context,
    'identity_separation' => :scenario_identity_separation,
    'epoch_change' => :scenario_epoch_change,
    'nomivela_evidence' => :scenario_nomivela_evidence,
    'eidovela_profiles' => :scenario_eidovela_profiles,
    'ontovela_twin_agent' => :scenario_ontovela_twin_agent,
    'bitemporal_versions' => :scenario_bitemporal_versions,
    'approval_state_change' => :scenario_approval_state_change,
    'state_kind_effect' => :scenario_state_kind_effect,
    'world_ingest' => :scenario_world_ingest,
    'trace_vs_world' => :scenario_trace_vs_world
  }.freeze

  def run(fixture)
    check(fixture['specVersion'] == '0.5.0', 'cor specVersion mismatch')
    cases = fixture['cases']
    check(cases.is_a?(Array) && !cases.empty?, 'cor cases missing')
    cases.each do |item|
      method = SCENARIOS[item['scenario']]
      raise "unknown cor scenario #{item['scenario']}" if method.nil?
      actual = send(method, item['input'] || {})
      check(actual == item['expect'],
            "cor/#{item['id']} expected #{item['expect'].inspect} got #{actual.inspect}")
    end
    cases.length
  end
end
