function test_correlation05()
root = correlation05_root();
assert(strcmp(praxo.correlation.spec_version(), '0.5.0'));
names = {'correlation.json', 'propagation.json', 'mapping.json'};
total = 0;
for file_index = 1:numel(names)
    path = fullfile(root, 'contract-0.5.0', names{file_index});
    fixture = praxo.correlation.node_to_value(praxo.parse_json(fileread(path)));
    assert(strcmp(fixture.specVersion, '0.5.0'));
    cases = fixture.cases;
    for index = 1:numel(cases)
        item = cases{index};
        actual = execute_case(item);
        expected = item.expect;
        if expected.ok
            failure = '';
            if ~actual.ok
                failure = get_code(actual);
            end
            assert(actual.ok, [names{file_index} '/' item.id ...
                ': expected success but failed with ' failure]);
            assert(strcmp(praxo.correlation.canonical_json(actual.result), ...
                praxo.correlation.canonical_json(expected.result)), ...
                [names{file_index} '/' item.id ': result mismatch']);
        else
            actual_code = get_code(actual);
            assert(~actual.ok, [names{file_index} '/' item.id ...
                ': expected failure ' expected.code]);
            assert(strcmp(actual_code, expected.code), ...
                [names{file_index} '/' item.id ': expected ' expected.code ...
                ' got ' actual_code]);
        end
        total = total + 1;
    end
end
assert(total == 56, ['expected 56 vectors, got ' num2str(total)]);
test_correlation05_cor();
fprintf('test_correlation05 passed vectors=%d cor=24\n', total);
end

function outcome = execute_case(item)
outcome = struct();
try
    result = dispatch(item.op, item.input);
    outcome.ok = true;
    outcome.result = result;
catch error_value
    code = praxo.correlation.error_code(error_value);
    assert(~isempty(code), [item.id ': unexpected error ' ...
        get_message(error_value)]);
    outcome.ok = false;
    outcome.code = code;
end
end

function value = get_code(outcome)
value = 'ok';
if isfield(outcome, 'code')
    value = outcome.code;
end
end

function message = get_message(error_value)
message = '';
if isstruct(error_value) && isfield(error_value, 'message')
    message = error_value.message;
elseif isobject(error_value)
    try
        message = error_value.message;
    catch
        message = '';
    end
end
end

function result = dispatch(op, input)
switch op
    case 'validate'
        result = praxo.correlation.validate_snapshot(input.snapshot, ...
            field_or(input, 'untrusted', false));
    case 'start_run'
        parent = field_or(input, 'parent', []);
        session_id = field_or(input, 'session_id', []);
        host = field_or(input, 'host', struct());
        result = praxo.correlation.start_run(parent, input.run_id, ...
            session_id, host);
    case 'start_action'
        result = praxo.correlation.start_action(input.snapshot, input.action_id);
    case 'start_attempt'
        result = praxo.correlation.start_attempt(input.snapshot, input.attempt_id);
    case 'authorize_retry'
        result = praxo.correlation.authorize_retry(input);
    case 'resume_run'
        result = praxo.correlation.resume_run(input.previous, input.new_run_id, ...
            field_or(input, 'checkpoint_ref', []), ...
            field_or(input, 'relation', 'resume-of'), ...
            field_or(input, 'host_scope_ref', []));
    case 'add_causal_link'
        result = praxo.correlation.add_causal_link(input.snapshot, input.link, ...
            field_or(input, 'untrusted', false));
    case 'add_domain_ref'
        result = praxo.correlation.add_domain_ref(input.snapshot, input.ref, ...
            field_or(input, 'untrusted', false));
    case 'resolve_context'
        result = praxo.correlation.resolve_context( ...
            field_or(input, 'explicit', []), field_or(input, 'ambient', []), ...
            field_or(input, 'untrusted_explicit', false));
    case 'project'
        result = praxo.correlation.project(input.snapshot, ...
            field_or(input, 'include_scope_ref', false), ...
            field_or(input, 'include_domain_refs', false));
    case 'validate_traceparent'
        result = praxo.correlation.validate_traceparent(input);
    case 'format_traceparent'
        result = praxo.correlation.format_traceparent(input.trace_id, ...
            input.span_id, field_or(input, 'flags', '01'));
    case 'validate_tracestate'
        result = praxo.correlation.validate_tracestate(input);
    case 'encode_observation'
        result = praxo.correlation.encode_observation( ...
            field_or(input, 'trace_id', []), field_or(input, 'span_id', []), ...
            field_or(input, 'flags', '01'), field_or(input, 'tracestate', []), ...
            field_or(input, 'traceparent', []));
    case 'decode_observation'
        result = praxo.correlation.decode_observation(input);
    case 'encode_envelope'
        result = praxo.correlation.encode_envelope(input.snapshot);
    case 'decode_envelope'
        result = praxo.correlation.decode_envelope(input);
    case 'encode_worker'
        result = praxo.correlation.encode_worker(input.snapshot);
    case 'decode_worker'
        result = praxo.correlation.decode_worker(input.payload);
    case 'encode_mcp_meta'
        result = praxo.correlation.encode_mcp_meta(input.snapshot);
    case 'decode_mcp_meta'
        result = praxo.correlation.decode_mcp_meta(input);
    case 'adopt_worker_context'
        result = praxo.correlation.adopt_worker_context(input.payload, ...
            input.local_run_id, field_or(input, 'session_id', []), ...
            field_or(input, 'host_scope_ref', []));
    case 'adopt_mcp_context'
        result = praxo.correlation.adopt_mcp_context(input.meta, ...
            input.local_run_id, field_or(input, 'session_id', []), ...
            field_or(input, 'host_scope_ref', []));
    case 'map_ref'
        result = praxo.correlation.map_ref(input.product, input.kind, ...
            input.record, field_or(input, 'trusted', false));
    case 'map_nomivela_evidence'
        result = praxo.correlation.map_nomivela_evidence(input.record);
    case 'map_eidovela_context'
        result = praxo.correlation.map_eidovela_context(input.record, input.profile);
    case 'map_symbivela_record'
        result = praxo.correlation.map_symbivela_record(input.record);
    case 'map_rheovela_record'
        result = praxo.correlation.map_rheovela_record(input.record);
    case 'map_aegivela_record'
        result = praxo.correlation.map_aegivela_record(input.record);
    case 'map_harmovela_envelope'
        result = praxo.correlation.map_harmovela_envelope(input.record);
    case 'map_ontovela_assertion'
        result = praxo.correlation.map_ontovela_assertion(input.record);
    case 'map_ontovela_effect'
        result = praxo.correlation.map_ontovela_effect(input.record);
    case 'map_kelivela_record'
        result = praxo.correlation.map_kelivela_record(input.record);
    otherwise
        error('praxo:correlation05', ['unknown vector op: ' op]);
end
end

function value = field_or(source, name, fallback)
if isstruct(source) && isfield(source, name)
    value = source.(name);
else
    value = fallback;
end
end
