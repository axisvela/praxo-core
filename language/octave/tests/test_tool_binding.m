function test_tool_binding()
test_named_scope_binding();
test_all_registered_binding();
test_registry_specs_sorted();
disp('test_tool_binding passed');
end

function test_named_scope_binding()
[model, seen] = echo_request_model('echo');
calls = containers.Map();
calls('original') = 0;
calls('replacement') = 0;
original = praxo.tool('echo', 'Original echo', ...
    @(args) counted(calls, 'original', 'original'));
replacement = praxo.tool('echo', 'Replacement echo', ...
    @(args) counted(calls, 'replacement', 'replacement'));
options = praxo.agent_options(model);
options.policy = @(action) struct('allowed', true, 'reason', 'ok');
options.tools = {original};
agent = praxo.candidate_agent(options, ...
    praxo.execution_controls('toolScope', {'echo'}));
options.tools = {replacement};
agent.options.tools = {replacement};
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'));
assert(calls('original') == 1 && calls('replacement') == 0, ...
    'named scope must invoke the assembled tool instance');
tools = seen('request').tools;
assert(numel(tools) == 1 && strcmp(tools{1}.name, 'echo'));
assert(strcmp(tools{1}.description, 'Original echo'), ...
    'named scope must keep the assembled tool spec');
end

function test_all_registered_binding()
[model, seen] = echo_request_model('echo');
calls = containers.Map();
calls('original') = 0;
calls('replacement') = 0;
calls('late') = 0;
original = praxo.tool('echo', 'Original echo', ...
    @(args) counted(calls, 'original', 'original'));
replacement = praxo.tool('echo', 'Replacement echo', ...
    @(args) counted(calls, 'replacement', 'replacement'));
late = praxo.tool('late', 'Late echo', ...
    @(args) counted(calls, 'late', 'late'));
options = praxo.agent_options(model);
options.policy = @(action) struct('allowed', true, 'reason', 'ok');
options.tools = {original};
agent = praxo.candidate_agent(options, ...
    praxo.execution_controls('allowAllRegisteredTools', true));
agent.options.tools = {replacement, late};
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'));
assert(calls('original') == 1 && calls('replacement') == 0 && ...
    calls('late') == 0, ...
    'all-registered assembly must bind tool instances and reject new names');
tools = seen('request').tools;
assert(numel(tools) == 1 && strcmp(tools{1}.name, 'echo'));
assert(strcmp(tools{1}.description, 'Original echo'));
end

function test_registry_specs_sorted()
[model, seen] = plain_request_model();
tool_b = praxo.tool('b', 'Tool B', ...
    @(args) praxo.json_make_string('b'));
tool_a = praxo.tool('a', 'Tool A', ...
    @(args) praxo.json_make_string('a'));
options = praxo.agent_options(model);
options.policy = @(action) struct('allowed', true, 'reason', 'ok');
options.tools = {tool_b, tool_a};
agent = praxo.candidate_agent(options, ...
    praxo.execution_controls('allowAllRegisteredTools', true));
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'));
names = cellfun(@(spec) spec.name, seen('request').tools, ...
    'UniformOutput', false);
assert(isequal(names, {'a', 'b'}), ...
    'advertised specs must be sorted by name');
end

function value = counted(calls, key, result)
calls(key) = calls(key) + 1;
value = praxo.json_make_string(result);
end

function [model, seen] = echo_request_model(call_name)
step = 0;
seen = containers.Map();
model = @next;
    function response = next(request)
    seen('request') = request;
    step = step + 1;
    if step == 1
        call = struct('id', 'c1', 'name', call_name, ...
            'arguments', praxo.parse_json('{}'));
        response = struct('content', '', 'toolCalls', {{call}});
    else
        response = struct('content', 'done');
    end
    end
end

function [model, seen] = plain_request_model()
seen = containers.Map();
model = @next;
    function response = next(request)
    seen('request') = request;
    response = struct('content', 'done');
    end
end
