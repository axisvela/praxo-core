function test_correlation05_cor()
root = correlation05_root();
fixture = praxo.correlation.node_to_value(praxo.parse_json( ...
    fileread(fullfile(root, 'contract-0.5.0', 'cor.json'))));
assert(strcmp(fixture.specVersion, '0.5.0'));
cases = fixture.cases;
assert(numel(cases) == 24);
for index = 1:numel(cases)
    item = cases{index};
    actual = scenario(item.scenario, item.input);
    assert(strcmp(praxo.correlation.canonical_json(actual), ...
        praxo.correlation.canonical_json(item.expect)), ...
        ['COR ' item.id ' mismatch']);
end
end

function result = scenario(name, data)
switch name
    case 'concurrent_runs'
        result = concurrent_runs(data);
    case 'same_action'
        result = same_action(data);
    case 'delegation_fan_in'
        result = delegation_fan_in(data);
    case 'worker_retry_resume'
        result = worker_retry_resume(data);
    case 'human_vs_policy'
        result = human_vs_policy(data);
    case 'effect_unknown'
        result = effect_unknown(data);
    case 'otel_off'
        result = otel_off(data);
    case 'forged_identity'
        result = forged_identity(data);
    case 'duplicate_events'
        result = duplicate_events(data);
    case 'kelivela_cancel'
        result = kelivela_cancel(data);
    case 'cross_language_model'
        result = cross_language_model(data);
    case 'sampling_unknown'
        result = sampling_unknown(data);
    case 'otlp_payload'
        result = struct('status', 'not-run-in-core-model', ...
            'requires', 'adapter lifecycle OTLP collector harness');
    case 'missing_context'
        result = missing_context(data);
    case 'identity_separation'
        result = identity_separation(data);
    case 'epoch_change'
        result = epoch_change(data);
    case 'nomivela_evidence'
        result = nomivela_evidence(data);
    case 'eidovela_profiles'
        result = eidovela_profiles(data);
    case 'ontovela_twin_agent'
        result = ontovela_twin_agent(data);
    case 'bitemporal_versions'
        result = bitemporal_versions(data);
    case 'approval_state_change'
        result = approval_state_change(data);
    case 'state_kind_effect'
        result = state_kind_effect(data);
    case 'world_ingest'
        result = world_ingest(data);
    case 'trace_vs_world'
        result = trace_vs_world(data);
    otherwise
        error('praxo:correlation05', ['unknown COR scenario: ' name]);
end
end

function result = concurrent_runs(data)
rows = data.runs;
run_ids = {};
action_ids = {};
attempt_ids = {};
sessions = {};
for index = 1:numel(rows)
    row = rows{index};
    snap = praxo.correlation.start_run([], row.id, row.session);
    action = praxo.correlation.start_action(snap, row.action);
    attempt = praxo.correlation.start_attempt(action, row.attempt);
    run_ids{end + 1} = attempt.runId;
    action_ids{end + 1} = attempt.actionId;
    attempt_ids{end + 1} = attempt.attemptId;
    sessions{end + 1} = attempt.sessionId;
end
distinct = numel(unique(run_ids)) == numel(run_ids) && ...
    numel(unique(attempt_ids)) == numel(attempt_ids);
result = struct('runIds', {run_ids}, 'actionIds', {action_ids}, ...
    'attemptIds', {attempt_ids}, 'sessions', {sessions}, ...
    'distinct', logical(distinct));
end

function result = same_action(data)
snap = praxo.correlation.start_run([], 'run-1');
action = praxo.correlation.start_action(snap, 'action-1');
first = praxo.correlation.start_attempt(action, 'att-1');
first = praxo.correlation.add_causal_link(first, link('evaluated-by', ...
    'aegivela', 'policyEvaluation', 'eval-1'));
second = praxo.correlation.start_attempt(first, 'att-2');
second = praxo.correlation.add_causal_link(second, link('evaluated-by', ...
    'aegivela', 'policyEvaluation', 'eval-2'));
evaluations = {};
for index = 1:numel(second.causalLinks)
    evaluations{end + 1} = second.causalLinks{index}.target.id;
end
result = struct('actionId', second.actionId, ...
    'attemptIds', {{first.attemptId, second.attemptId}}, ...
    'evaluationIds', {evaluations});
end

function result = delegation_fan_in(data)
root = praxo.correlation.start_run([], data.root);
children = {};
for index = 1:numel(data.children)
    children{end + 1} = praxo.correlation.start_run(root, data.children{index});
end
joined = root;
for index = 1:numel(children)
    joined = praxo.correlation.add_causal_link(joined, ...
        link('links-run', 'praxo-core', 'run', children{index}.runId));
end
parents = {};
roots = {};
joins = {};
for index = 1:numel(children)
    parents{end + 1} = children{index}.parentRunId;
    roots{end + 1} = children{index}.rootRunId;
end
for index = 1:numel(joined.causalLinks)
    joins{end + 1} = joined.causalLinks{index}.target.id;
end
result = struct('parentRunIds', {parents}, 'rootRunIds', {roots}, ...
    'joinTargets', {joins});
end

function result = worker_retry_resume(data)
parent = praxo.correlation.validate_snapshot(struct( ...
    'runId', 'run-parent', 'rootRunId', 'run-parent', ...
    'sessionId', 'sess-1', ...
    'scopeRef', struct('source', 'host', 'type', 'scope', ...
        'id', 'scope-1', 'verified', true), ...
    'attemptId', 'attempt-old'), false);
encoded = praxo.correlation.encode_worker(parent);
adopted = praxo.correlation.adopt_worker_context(encoded, 'run-worker');
attempt = praxo.correlation.start_attempt( ...
    praxo.correlation.start_action(adopted, 'action-worker'), 'att-worker');
resumed = praxo.correlation.resume_run(attempt, 'run-worker-resumed', ...
    struct('source', 'store', 'type', 'checkpoint', 'id', 'ckpt-w'));
link_types = {};
for index = 1:numel(adopted.causalLinks)
    link_types{end + 1} = adopted.causalLinks{index}.type;
end
resumed_types = {};
for index = 1:numel(resumed.causalLinks)
    resumed_types{end + 1} = resumed.causalLinks{index}.type;
end
result = struct('localRun', adopted.runId, 'localRoot', adopted.rootRunId, ...
    'attemptIdPreserved', logical(isfield(adopted, 'attemptId')), ...
    'linkTypes', {link_types}, 'resumedRun', resumed.runId, ...
    'resumedTypes', {resumed_types}, ...
    'oldAttemptVisible', logical(isfield(resumed, 'attemptId')));
end

function result = human_vs_policy(data)
snap = praxo.correlation.start_run([], 'run-1');
snap = praxo.correlation.add_causal_link(snap, ...
    link('authorized-by', 'aegivela', 'policyDecision', 'dec-1'));
snap = praxo.correlation.add_causal_link(snap, ...
    link('approved-by', 'symbivela', 'approval', 'appr-1'));
snap = praxo.correlation.add_causal_link(snap, ...
    link('human-decided-by', 'symbivela', 'humanDecision', 'hd-1'));
link_types = {};
target_types = {};
for index = 1:numel(snap.causalLinks)
    link_types{end + 1} = snap.causalLinks{index}.type;
    target_types{end + 1} = snap.causalLinks{index}.target.type;
end
result = struct('linkTypes', {link_types}, 'targetTypes', {target_types});
end

function result = effect_unknown(data)
unknown = praxo.correlation.authorize_retry(struct('effectCertainty', 'unknown'));
reconciled = praxo.correlation.authorize_retry(struct( ...
    'effectCertainty', 'unknown', 'reconciled', true, ...
    'effectConfirmedAbsent', true));
committed = praxo.correlation.authorize_retry(struct('effectCertainty', 'committed'));
result = struct('unknown', unknown, 'reconciled', reconciled, ...
    'committed', committed);
end

function result = otel_off(data)
missing = failure_code(@() praxo.correlation.decode_observation( ...
    struct('baggage', 'tenant=secret')));
snap = praxo.correlation.start_run([], 'run-1');
snap = praxo.correlation.add_causal_link(snap, ...
    link('observes', 'kelivela', 'receipt', 'r-1'));
result = struct('missingTrace', missing, ...
    'linkCount', numel(snap.causalLinks), 'observationRequired', false);
end

function result = forged_identity(data)
unknown = failure_code(@() praxo.correlation.validate_snapshot( ...
    struct('runId', 'run-1', 'tenantId', 'forged'), false));
missing = failure_code(@() praxo.correlation.decode_observation(struct( ...
    'traceparent', ['00-' repmat('0', 1, 32) '-' repmat('1', 1, 16) '-01'])));
ref = praxo.correlation.validate_ref(struct('source', 'host', ...
    'type', 'scope', 'id', 'scope-1', 'verified', true), {}, true);
decoded = praxo.correlation.decode_observation(struct( ...
    'traceparent', '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01', ...
    'baggage', 'tenant=forged'));
result = struct('unknownField', unknown, 'forgedTrace', missing, ...
    'verified', logical(ref.verified), ...
    'baggageDropped', logical(~isfield(decoded, 'baggage')));
end

function result = duplicate_events(data)
snap = praxo.correlation.start_run([], 'run-1');
link_value = link('observes', 'kelivela', 'receipt', 'r-1');
ref = struct('source', 'ontovela', 'type', 'assertion', 'id', 'a-1');
snap = praxo.correlation.add_causal_link(snap, link_value);
snap = praxo.correlation.add_causal_link(snap, link_value);
snap = praxo.correlation.add_domain_ref(snap, ref);
snap = praxo.correlation.add_domain_ref(snap, ref);
duplicate_links = numel(snap.causalLinks);
duplicate_refs = numel(snap.domainRefs);
snap = praxo.correlation.add_causal_link(snap, ...
    link('observes', 'ontovela', 'assertion', 'a-late'));
result = struct('duplicateLinks', duplicate_links, ...
    'duplicateRefs', duplicate_refs, ...
    'afterLateLink', numel(snap.causalLinks));
end

function result = kelivela_cancel(data)
mapped = praxo.correlation.map_ontovela_effect(struct( ...
    'effectId', 'effect-1', 'stateKind', 'inferred', ...
    'effectCertainty', 'unknown', ...
    'evidenceRef', struct('source', 'kelivela', 'type', 'receipt', ...
        'id', 'rcpt-1'), ...
    'cancelRequested', true, 'cleanupConfirmed', false));
reported = false;
if isfield(mapped, 'cleanupConfirmed')
    reported = logical(mapped.cleanupConfirmed);
end
result = struct('stateKind', mapped.stateKind, ...
    'effectType', mapped.effectRef.type, 'reportedStopped', reported);
end

function result = cross_language_model(data)
first = struct('runId', 'run-1', 'rootRunId', 'run-1', 'sessionId', 's-1');
second = struct('sessionId', 's-1', 'rootRunId', 'run-1', 'runId', 'run-1');
canonical_same = strcmp( ...
    praxo.correlation.canonical_json( ...
        praxo.correlation.validate_snapshot(first, false)), ...
    praxo.correlation.canonical_json( ...
        praxo.correlation.validate_snapshot(second, false)));
projection_same = strcmp( ...
    praxo.correlation.canonical_json(praxo.correlation.project(first)), ...
    praxo.correlation.canonical_json(praxo.correlation.project(second)));
result = struct('canonicalStable', logical(canonical_same), ...
    'projectionStable', logical(projection_same), ...
    'nativeParityClaimed', false);
end

function result = sampling_unknown(data)
unsampled = praxo.correlation.decode_observation(struct( ...
    'traceparent', '00-0123456789abcdef0123456789abcdef-0123456789abcdef-00'));
sampled = praxo.correlation.decode_observation(struct( ...
    'traceparent', '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01'));
retry = praxo.correlation.authorize_retry(struct('effectCertainty', 'unknown'));
result = struct( ...
    'unsampledTraceValid', logical(strcmp(unsampled.traceId, ...
        '0123456789abcdef0123456789abcdef')), ...
    'sampled', {{unsampled.sampled, sampled.sampled}}, ...
    'unknownRetryAllow', logical(retry.allowRetry));
end

function result = missing_context(data)
observation = failure_code(@() praxo.correlation.decode_observation(struct()));
worker = failure_code(@() praxo.correlation.decode_worker( ...
    '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}'));
result = struct('observation', observation, 'worker', worker);
end

function result = identity_separation(data)
first = praxo.correlation.map_eidovela_context(struct( ...
    'issuer', 'https://idp-a.example', 'namespace', 'ns-a', ...
    'subjectRef', struct('id', 'agent-1')), 'v3');
second = praxo.correlation.map_eidovela_context(struct( ...
    'issuer', 'https://idp-b.example', 'namespace', 'ns-b', ...
    'subjectRef', struct('id', 'agent-1')), 'v3');
result = struct( ...
    'distinct', logical(~strcmp(first.principalRef.id, second.principalRef.id)), ...
    'issuers', {{first.issuer, second.issuer}});
end

function result = epoch_change(data)
first = praxo.correlation.map_ref('nomivela', 'registryAgent', ...
    struct('id', 'agent-1', 'version', 'epoch-1'));
second = praxo.correlation.map_ref('nomivela', 'registryAgent', ...
    struct('id', 'agent-1', 'version', 'epoch-2'));
snap = praxo.correlation.start_run([], 'run-1');
action = praxo.correlation.start_action(snap, 'action-1');
first_attempt = praxo.correlation.start_attempt(action, 'att-1');
temp = praxo.correlation.start_attempt(action, 'att-1');
second_attempt = praxo.correlation.start_attempt(temp, 'att-2');
distinct_epoch = 0;
if ~praxo.correlation.corr_helper('ref_key_equal', first, second)
    distinct_epoch = 1;
end
result = struct('distinctEpochRefs', distinct_epoch, ...
    'attempts', {{first_attempt.attemptId, second_attempt.attemptId}});
end

function result = nomivela_evidence(data)
snap = praxo.correlation.start_run([], 'run-1');
one = praxo.correlation.map_nomivela_evidence(struct( ...
    'source', 'registry-a', 'correlationId', 'c-1'));
two = praxo.correlation.map_nomivela_evidence(struct( ...
    'source', 'registry-b', 'correlationId', 'c-1'));
snap = praxo.correlation.add_domain_ref(snap, one);
snap = praxo.correlation.add_domain_ref(snap, two);
distinct = numel(snap.domainRefs);
snap = praxo.correlation.add_domain_ref(snap, one);
result = struct('distinctFacts', distinct, ...
    'redeliveryCount', numel(snap.domainRefs) - 1);
end

function result = eidovela_profiles(data)
v3 = praxo.correlation.map_eidovela_context(struct( ...
    'issuer', 'idp', 'namespace', 'ns-1', ...
    'subjectRef', struct('id', 'user-1')), 'v3');
v2 = praxo.correlation.map_eidovela_context(struct( ...
    'issuer', 'idp', 'subjectRef', struct('id', 'user-1'), ...
    'tenant_id', 'legacy'), 'v2');
rejected = failure_code(@() praxo.correlation.map_eidovela_context(struct( ...
    'issuer', 'idp', 'namespace', 'ns-1', 'tenant_id', 'legacy', ...
    'subjectRef', struct('id', 'user-1')), 'v3'));
result = struct('v3Namespace', v3.namespace, ...
    'v2Namespace', v2.namespace, 'v2RawTenant', v2.rawTenantClaim, ...
    'v3LegacyRejected', rejected);
end

function result = ontovela_twin_agent(data)
twin = praxo.correlation.map_ref('ontovela', 'twin', struct('id', 'agent-1'));
agent = praxo.correlation.map_ref('nomivela', 'registryAgent', ...
    struct('id', 'agent-1'));
observed = failure_code(@() praxo.correlation.map_ontovela_assertion(struct( ...
    'id', 'assert-1', 'source', 'unverified', 'stateKind', 'observed', ...
    'sourceVerified', false, 'sourceClass', 'independent-observer', ...
    'evidenceRef', struct('source', 'kelivela', 'type', 'receipt', ...
        'id', 'r-1'))));
result = struct( ...
    'refsDistinct', logical( ...
        ~praxo.correlation.corr_helper('ref_key_equal', twin, agent)), ...
    'unauthorizedObserved', observed);
end

function result = bitemporal_versions(data)
snap = praxo.correlation.start_run([], 'run-1');
one = struct('source', 'aegivela', 'type', 'policyDecision', ...
    'id', 'dec-1', 'version', '1');
two = struct('source', 'aegivela', 'type', 'policyDecision', ...
    'id', 'dec-1', 'version', '2');
snap = praxo.correlation.add_domain_ref(snap, one);
snap = praxo.correlation.add_domain_ref(snap, two);
versions = {};
for index = 1:numel(snap.domainRefs)
    versions{end + 1} = snap.domainRefs{index}.version;
end
result = struct('distinctVersions', numel(snap.domainRefs), ...
    'versions', {versions});
end

function result = approval_state_change(data)
snap = praxo.correlation.start_run([], 'run-1');
snap = praxo.correlation.add_causal_link(snap, ...
    link('approved-by', 'symbivela', 'approval', 'appr-1'));
stale = praxo.correlation.map_ontovela_assertion(struct( ...
    'id', 'assert-1', 'source', 'sensor', 'stateKind', 'observed', ...
    'basisStatus', 'stale', 'sourceVerified', true, ...
    'sourceClass', 'independent-observer', ...
    'evidenceRef', struct('source', 'kelivela', 'type', 'receipt', ...
        'id', 'r-1')));
snap = praxo.correlation.add_causal_link(snap, ...
    link('evaluated-by', 'aegivela', 'policyEvaluation', 'eval-2'));
link_types = {};
for index = 1:numel(snap.causalLinks)
    link_types{end + 1} = snap.causalLinks{index}.type;
end
result = struct('basisStatus', stale.basisStatus, ...
    'linkTypes', {link_types});
end

function result = state_kind_effect(data)
mapped = praxo.correlation.map_ontovela_effect(struct( ...
    'effectId', 'effect-1', 'stateKind', 'simulated', ...
    'evidenceRef', struct('source', 'kelivela', 'type', 'receipt', ...
        'id', 'r-1')));
retry = praxo.correlation.authorize_retry(struct('effectCertainty', 'unknown'));
result = struct('stateKind', mapped.stateKind, ...
    'effectType', mapped.effectRef.type, ...
    'unknownRetryAllow', logical(retry.allowRetry));
end

function result = world_ingest(data)
mapped = praxo.correlation.map_ontovela_effect(struct( ...
    'effectId', 'effect-1', 'stateKind', 'reported', ...
    'evidenceRef', struct('source', 'kelivela', 'type', 'receipt', ...
        'id', 'r-1')));
snap = praxo.correlation.start_run([], 'run-1');
snap = praxo.correlation.add_domain_ref(snap, mapped.effectRef);
snap = praxo.correlation.add_domain_ref(snap, mapped.effectRef);
effects = numel(snap.domainRefs);
snap = praxo.correlation.add_domain_ref(snap, ...
    struct('source', 'ontovela', 'type', 'assertion', 'id', 'effect:effect-1'));
snap = praxo.correlation.add_domain_ref(snap, ...
    struct('source', 'ontovela', 'type', 'assertion', ...
        'id', 'effect:effect-1:alt'));
result = struct('sameEffectCount', effects, ...
    'assertionCount', numel(snap.domainRefs) - effects);
end

function result = trace_vs_world(data)
decoded = praxo.correlation.decode_observation(struct( ...
    'traceparent', '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01'));
envelope = praxo.correlation.map_harmovela_envelope(struct( ...
    'id', 'env-1', 'source', 'symbivela', ...
    'causation_id', 'env-0', 'correlation_id', 'corr-1'));
trace_links = 0;
if isfield(decoded, 'causalLinks')
    trace_links = numel(decoded.causalLinks);
end
result = struct('traceLinks', trace_links, ...
    'causationLinks', numel(envelope.causalLinks), ...
    'causationType', envelope.causalLinks{1}.type);
end

function item = link(type, source, target_type, id)
item = struct('type', type, 'target', struct('source', source, ...
    'type', target_type, 'id', id));
end

function code = failure_code(callback)
try
    callback();
    code = 'ok';
catch error_value
    code = praxo.correlation.error_code(error_value);
    if isempty(code)
        code = 'unexpected';
    end
end
end
