function tool_binding_tests()
test_named_scope_binding();
test_runner_binding();
test_all_tools_binding();
test_registry_specs_sorted();
test_on_stream_projections();
disp('tool_binding_tests passed');
end

function test_on_stream_projections()
[model, read_request] = plain_request_model();
parts = containers.Map('KeyType', 'double', 'ValueType', 'any');
count = containers.Map('KeyType', 'char', 'ValueType', 'double');
count('n') = 0;
options = praxo.candidate_options(model, 'allowNoPolicy', true, ...
    'scope', {}, 'onStream', @(part) record_stream_part(parts, count, part));
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
assert(count('n') == 3);
assert(strcmp(parts(1).kind, 'values'));
assert(strcmp(parts(1).data.prompt, 'go'));
assert(strcmp(parts(2).kind, 'messages'));
assert(strcmp(parts(3).kind, 'checkpoint'));
assert(strcmp(parts(3).data.output, 'done'));
request = read_request();
assert(~isempty(request));
options.onStream = @(part) error('native:stream', 'stream down');
identifier = '';
try
    praxo.candidate_run(options, 'go');
catch err
    identifier = err.identifier;
end
assert(strcmp(identifier, 'praxo:candidate:STREAM_DELIVERY_FAILED:stream_deliver'));
end

function record_stream_part(parts, count, part)
next = count('n') + 1;
count('n') = next;
parts(next) = part;
end

function test_named_scope_binding()
original_calls = 0;
replacement_calls = 0;
[model, read_request] = echo_request_model('echo');
original = binding_tool('echo', 'Original echo', @invoke_original);
replacement = binding_tool('echo', 'Replacement echo', @invoke_replacement);
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'scope', {'echo'}, 'tools', {original});
options.tools = {replacement};
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode), result.errorCode);
assert(strcmp(result.output, 'done'));
assert(original_calls == 1 && replacement_calls == 0, ...
    'named scope must invoke the assembled tool instance');
request = read_request();
assert(numel(request.tools) == 1);
assert(strcmp(request.tools{1}.name, 'echo'));
assert(strcmp(request.tools{1}.description, 'Original echo'), ...
    'named scope must keep the assembled tool spec');

    function value = invoke_original(~)
    original_calls = original_calls + 1;
    value = praxo.json_make_string('original');
    end

    function value = invoke_replacement(~)
    replacement_calls = replacement_calls + 1;
    value = praxo.json_make_string('replacement');
    end
end

function test_runner_binding()
original_calls = 0;
replacement_calls = 0;
[model, read_request] = echo_request_model('echo');
original = binding_tool('echo', 'Original echo', @invoke_original);
replacement = binding_tool('echo', 'Replacement echo', @invoke_replacement);
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'scope', {'echo'}, 'tools', {original});
runner = praxo.candidate_runner(options);
options.tools = {replacement};
result = runner('go');
assert(isempty(result.errorCode), result.errorCode);
assert(strcmp(result.output, 'done'));
assert(original_calls == 1 && replacement_calls == 0, ...
    'runner must invoke the assembled tool instance');
request = read_request();
assert(numel(request.tools) == 1);
assert(strcmp(request.tools{1}.description, 'Original echo'), ...
    'runner must keep the assembled tool spec');

    function value = invoke_original(~)
    original_calls = original_calls + 1;
    value = praxo.json_make_string('original');
    end

    function value = invoke_replacement(~)
    replacement_calls = replacement_calls + 1;
    value = praxo.json_make_string('replacement');
    end
end

function test_all_tools_binding()
original_calls = 0;
replacement_calls = 0;
late_calls = 0;
[model, read_request] = echo_request_model('echo');
original = binding_tool('echo', 'Original echo', @invoke_original);
replacement = binding_tool('echo', 'Replacement echo', @invoke_replacement);
late = binding_tool('late', 'Late echo', @invoke_late);
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'allowAllTools', true, 'tools', {original});
options.tools = {replacement, late};
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode), result.errorCode);
assert(strcmp(result.output, 'done'));
assert(original_calls == 1 && replacement_calls == 0 && late_calls == 0, ...
    'all-tools assembly must bind tool instances and reject new names');
request = read_request();
assert(numel(request.tools) == 1);
assert(strcmp(request.tools{1}.name, 'echo'));
assert(strcmp(request.tools{1}.description, 'Original echo'));

    function value = invoke_original(~)
    original_calls = original_calls + 1;
    value = praxo.json_make_string('original');
    end

    function value = invoke_replacement(~)
    replacement_calls = replacement_calls + 1;
    value = praxo.json_make_string('replacement');
    end

    function value = invoke_late(~)
    late_calls = late_calls + 1;
    value = praxo.json_make_string('late');
    end
end

function test_registry_specs_sorted()
[model, read_request] = plain_request_model();
tool_b = binding_tool('b', 'Tool B', @(arguments) praxo.json_make_string('b'));
tool_a = binding_tool('a', 'Tool A', @(arguments) praxo.json_make_string('a'));
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'allowAllTools', true, 'tools', {tool_b, tool_a});
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode), result.errorCode);
names = cellfun(@(spec) spec.name, read_request().tools, 'UniformOutput', false);
assert(isequal(names, {'a', 'b'}), 'advertised specs must be sorted by name');
end

function tool = binding_tool(name, description, invoke)
tool = struct('name', name, 'description', description, 'invoke', invoke);
end

function [model, read_request] = echo_request_model(call_name)
step = 0;
seen = [];
model = @next;
read_request = @read;
    function response = next(request)
    seen = request;
    step = step + 1;
    if step == 1
        call = struct('id', 'c1', 'name', call_name, ...
            'arguments', praxo.parse_json('{}'));
        response = struct('content', '', 'toolCalls', {{call}});
    else
        response = struct('content', 'done');
    end
    end
    function value = read()
    value = seen;
    end
end

function [model, read_request] = plain_request_model()
seen = [];
model = @next;
read_request = @read;
    function response = next(request)
    seen = request;
    response = struct('content', 'done');
    end
    function value = read()
    value = seen;
    end
end

function decision = allow_policy(~)
decision = struct('allowed', true, 'reason', 'ok');
end
