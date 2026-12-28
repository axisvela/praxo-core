function test_correlation()
global PRAXO_CORRELATION_TEST
assert(isempty(praxo.current_correlation()));
PRAXO_CORRELATION_TEST = struct('step', 0, 'parent_seen', [], ...
    'parent_after', [], 'child_seen', [], 'error_seen', [], ...
    'policy_seen', {{}}, 'tool_seen', {{}}, 'stream_seen', {{}});
tools = {struct('name', 'echo', 'invoke', @correlation_tool)};
options = struct('policy', @correlation_policy, ...
    'onStream', @correlation_stream, 'sessionId', 'parent-session');
result = praxo.agent_run('go', @correlation_model, tools, options);
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
assert(isempty(praxo.current_correlation()));
parent = PRAXO_CORRELATION_TEST.parent_seen;
assert(isstruct(parent));
assert(strcmp(parent.runId, result.runId));
assert(strcmp(parent.rootRunId, result.runId));
assert(isempty(parent.parentRunId));
assert(strcmp(parent.sessionId, 'parent-session'));
assert(isequal(PRAXO_CORRELATION_TEST.parent_after, parent));
assert(~isempty(PRAXO_CORRELATION_TEST.policy_seen));
for i = 1:numel(PRAXO_CORRELATION_TEST.policy_seen)
    assert(isequal(PRAXO_CORRELATION_TEST.policy_seen{i}, parent));
end
assert(~isempty(PRAXO_CORRELATION_TEST.tool_seen));
for i = 1:numel(PRAXO_CORRELATION_TEST.tool_seen)
    assert(isequal(PRAXO_CORRELATION_TEST.tool_seen{i}, parent));
end
assert(~isempty(PRAXO_CORRELATION_TEST.stream_seen));
for i = 1:numel(PRAXO_CORRELATION_TEST.stream_seen)
    assert(isequal(PRAXO_CORRELATION_TEST.stream_seen{i}, parent));
end
child = PRAXO_CORRELATION_TEST.child_seen;
assert(isstruct(child));
assert(~isempty(child.runId) && ~strcmp(child.runId, parent.runId));
assert(strcmp(child.rootRunId, parent.runId));
assert(strcmp(child.parentRunId, parent.runId));
assert(strcmp(child.sessionId, 'child-session'));

failed = praxo.agent_run('go', @correlation_error_model, {}, ...
    struct('sessionId', 'error-session'));
assert(strcmp(failed.errorCode, 'MODEL_ERROR'));
assert(isstruct(PRAXO_CORRELATION_TEST.error_seen));
assert(isempty(praxo.current_correlation()));

thrown = false;
try
    praxo.agent_run('go', @correlation_done_model, {}, ...
        struct('policy', @correlation_throwing_policy, 'sessionId', 'policy-error'));
catch err
    thrown = true;
    assert(strcmp(err.identifier, 'test:policy'));
end
assert(thrown);
assert(isstruct(PRAXO_CORRELATION_TEST.error_seen));
assert(isempty(praxo.current_correlation()));

first = praxo.agent_run('go', @correlation_done_model, {}, struct('sessionId', 'unique'));
second = praxo.agent_run('go', @correlation_done_model, {}, struct('sessionId', 'unique'));
assert(~strcmp(first.runId, second.runId));
disp('test_correlation passed');
end

function response = correlation_model(request)
global PRAXO_CORRELATION_TEST
PRAXO_CORRELATION_TEST.step = PRAXO_CORRELATION_TEST.step + 1;
if PRAXO_CORRELATION_TEST.step == 1
    PRAXO_CORRELATION_TEST.parent_seen = praxo.current_correlation();
    child = praxo.agent_run('child', @correlation_child_model, {}, ...
        struct('sessionId', 'child-session'));
    assert(isempty(child.errorCode) && strcmp(child.output, 'child'));
    PRAXO_CORRELATION_TEST.parent_after = praxo.current_correlation();
    call = struct('id', 'c1', 'name', 'echo', 'arguments', praxo.parse_json('{}'));
    response = struct('content', '', 'toolCalls', {{call}});
else
    response = struct('content', 'done');
end
end

function response = correlation_child_model(request)
global PRAXO_CORRELATION_TEST
PRAXO_CORRELATION_TEST.child_seen = praxo.current_correlation();
response = struct('content', 'child');
end

function response = correlation_done_model(request)
response = struct('content', 'done');
end

function response = correlation_error_model(request)
global PRAXO_CORRELATION_TEST
PRAXO_CORRELATION_TEST.error_seen = praxo.current_correlation();
error('test:model', 'boom');
response = struct('content', 'unreachable');
end

function result = correlation_policy(action)
global PRAXO_CORRELATION_TEST
PRAXO_CORRELATION_TEST.policy_seen{end + 1} = praxo.current_correlation();
result = true;
end

function result = correlation_throwing_policy(action)
global PRAXO_CORRELATION_TEST
PRAXO_CORRELATION_TEST.error_seen = praxo.current_correlation();
error('test:policy', 'boom');
result = true;
end

function value = correlation_tool(arguments)
global PRAXO_CORRELATION_TEST
PRAXO_CORRELATION_TEST.tool_seen{end + 1} = praxo.current_correlation();
value = arguments;
end

function correlation_stream(part)
global PRAXO_CORRELATION_TEST
PRAXO_CORRELATION_TEST.stream_seen{end + 1} = praxo.current_correlation();
end
