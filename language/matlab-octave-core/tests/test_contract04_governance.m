function test_contract04_governance()
root = contract04_test_root();
fixture_path = fullfile(root, 'contract-0.4.0', 'governance.json');
assert(strcmp(praxo.spec_version(), '0.4.0'));
assert(strcmp(praxo.sdk_version(), '0.22.0'));
fixture = praxo.parse_json(fileread(fixture_path));
assert(strcmp(get_string(fixture, 'status'), 'active'));
assert(strcmp(get_string(fixture, 'targetSpecVersion'), '0.4.0'));
vectors = praxo.contract04.node('array', get_node(fixture, 'vectors'));
common = {};
for index = 1:numel(vectors)
    scoped = get_string(vectors{index}, 'scope');
    if strcmp(scoped, 'common')
        assert(~praxo.contract04.node('has', vectors{index}, 'requiresSeam'));
        common{end + 1} = vectors{index};
    end
end
assert(numel(common) == 11);
report = praxo.contract04_governance('vectors', fixture_path);
assert(numel(report.passed) == 11 && isempty(report.failures));
assert(numel(report.skipped) == 1 && ...
    strcmp(report.skipped{1}, 'governance.on-tool-call-mutation-denied'));
assert(~any(strcmp(report.passed, report.skipped{1})));
for index = 1:numel(common)
    vector = common{index};
    result = praxo.contract04_governance('vector', vector);
    problems = praxo.contract04_governance('problems', {vector, result});
    assert(isempty(problems), sprintf('%s: %s', get_string(vector, 'id'), ...
        strjoin(problems, '; ')));
    tampered = praxo.contract04.node('copy', vector);
    tampered = praxo.contract04.node('set', tampered, 'expect', ...
        praxo.parse_json('{"error":false,"toolInvocations":99}'));
    problems = praxo.contract04_governance('problems', {tampered, result});
    assert(~isempty(problems), 'tampered expectation was not detected');
end
final_denied = find_vector(common, 'governance.final-reauthorization-denied');
result = praxo.contract04_governance('vector', final_denied);
assert(result.error && strcmp(result.errorCode, 'AGENT_POLICY_DENIED'));
assert(isempty(result.invocations));
unmodified = find_vector(common, 'governance.unmodified-approval-executes-once');
result = praxo.contract04_governance('vector', unmodified);
assert(~result.error && numel(result.invocations) == 1);
assert(isequal(result.events, {'run.started', 'tool.interrupt', ...
    'tool.call', 'run.completed'}));
mutation = find_vector(common, 'governance.approval-callback-mutation-integrity');
result = praxo.contract04_governance('vector', mutation);
assert(~result.error && numel(result.invocations) == 1);
assert(praxo.json_equal(result.invocations{1}.arguments, ...
    praxo.parse_json('{"value":"original"}')));
assert(isequal(result.events, {'run.started', 'tool.interrupt', ...
    'tool.call', 'run.completed'}));
rejected = find_vector(common, 'governance.hitl-reject-zero-effect');
result = praxo.contract04_governance('vector', rejected);
assert(result.error && strcmp(result.errorCode, 'AGENT_APPROVAL_DENIED'));
assert(~isempty(strfind(result.errorMessage, 'denied by approval')));
assert(isempty(result.invocations));
policy_error = find_vector(common, 'governance.policy-backend-error-fails-closed');
result = praxo.contract04_governance('vector', policy_error);
assert(result.error);
assert(any(strcmp(result.errorCode, {'AGENT_POLICY_FAILED', 'POLICY_ERROR'})));
assert(isempty(result.invocations));
edited = find_vector(common, 'governance.hitl-edit-authorized-executes-edited-once');
result = praxo.contract04_governance('vector', edited);
assert(~result.error && numel(result.invocations) == 1);
assert(praxo.json_equal(result.invocations{1}.arguments, ...
    praxo.parse_json('{"value":"edited"}')));
disp('test_contract04_governance passed');
end

function vector = find_vector(vectors, identifier)
for index = 1:numel(vectors)
    if strcmp(get_string(vectors{index}, 'id'), identifier)
        vector = vectors{index};
        return;
    end
end
error('praxo:contract04', ['missing governance vector ' identifier]);
end

function node = get_node(subject, key)
node = praxo.contract04.node('get', subject, key);
end

function value = get_string(subject, key)
value = praxo.contract04.node('string', get_node(subject, key));
end
