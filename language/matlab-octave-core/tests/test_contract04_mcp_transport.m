function test_contract04_mcp_transport()
doc = transport_doc();
state = transport_state(true);
result = praxo.config04_load(doc, transport_bindings(state), ...
    struct('hostAllowNoPolicy', false));
assert(result.ok && strcmp(result.revision, result.report.revision));
assert(isequal(result.report.mcpServers, {'loopback.v1'}));
assert(state('sessions') == 1 && state('deletes') == 0 && state('closes') == 0);
assert(state('tools') == 2 && strcmp(state('echo'), 'hello'));
state('reset_calls') = state('model_calls');
assert(isempty(result.report.release()));
assert(state('sessions') == 0 && state('deletes') == 1 && state('closes') == 1);
assert(isempty(result.agent.release()));
assert(state('deletes') == 1 && state('closes') == 1);

state = transport_state(true);
result = praxo.config04_load(doc, transport_bindings(state), ...
    struct('hostAllowNoPolicy', false));
assert(result.ok);
out = result.agent.run('go');
assert(out.ok && strcmp(out.output, 'done'));
assert(state('tool_calls') == 1 && state('model_calls') == 2);
assert(isempty(result.report.release()));
assert(state('sessions') == 0 && state('deletes') == 1 && state('closes') == 1);

state = transport_state(false);
result = praxo.config04_load(doc, transport_bindings(state), ...
    struct('hostAllowNoPolicy', false));
assert(result.ok);
out = result.agent.run('go');
assert(~out.ok && strcmp(out.errorCode, 'AGENT_POLICY_DENIED'));
assert(state('tool_calls') == 0 && state('model_calls') == 1);
assert(isempty(result.report.release()));
assert(state('sessions') == 0 && state('deletes') == 1 && state('closes') == 1);
disp('test_contract04_mcp_transport passed (caller-supplied loopback transport seam)');
end

function raw = transport_doc()
raw = ['{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",' ...
    '"agent":{"model":{"adapter":"fixture","model":"fixture"},' ...
    '"governance":{"policy":{"mode":"required","binding":"policy.read.v1"},' ...
    '"toolScope":{"mode":"named","names":["catalog.lookup"]}},' ...
    '"tools":[{"name":"catalog.lookup","binding":"tool.catalog-lookup.v1"}],' ...
    '"limits":{"maxSteps":8},"requirements":["final-tool-reauthorization"]},' ...
    '"mcpServers":[{"id":"loopback.v1","transport":"host-bound",' ...
    '"required":true,"capabilities":["tools.list","tools.call"],' ...
    '"binding":"mcp.loopback.v1"}]}'];
end

function state = transport_state(allow_tool)
state = containers.Map();
state('allow_tool') = allow_tool;
state('use_tool') = true;
state('model_calls') = 0;
state('tool_calls') = 0;
state('sessions') = 0;
state('deletes') = 0;
state('closes') = 0;
state('tools') = 0;
state('echo') = '';
end

function bindings = transport_bindings(state)
bindings = struct();
bindings.model = @(adapter, name) transport_model_factory(state);
bindings.tool = @(name, binding) transport_tool_factory(state, name);
bindings.policy = @(binding) transport_policy_factory(state);
bindings.supportsCapability = @(id) true;
bindings.supportsExtension = @(id) false;
bindings.mcpPlan = @(id, binding) transport_plan(state, id, binding);
end

function model = transport_model_factory(state)
model = @(request) transport_model(state, request);
end

function policy = transport_policy_factory(state)
policy = @(action) transport_policy(state, action);
end

function tool = transport_tool_factory(state, name)
tool = praxo.tool(name, name, @(arguments) transport_tool(state, arguments));
end

function response = transport_model(state, request)
state('model_calls') = state('model_calls') + 1;
if state('use_tool') && state('model_calls') == 1
    call = struct('id', 'c1', 'name', 'catalog.lookup', ...
        'arguments', praxo.parse_json('{}'));
    response = struct('content', '', 'toolCalls', {{call}});
else
    response = struct('content', 'done');
end
end

function value = transport_tool(state, arguments)
state('tool_calls') = state('tool_calls') + 1;
value = arguments;
end

function decision = transport_policy(state, action)
if strcmp(action.kind, 'tool.invoke')
    if state('allow_tool')
        decision = struct('allowed', true, 'reason', 'ok');
    else
        decision = struct('allowed', false, 'reason', 'denied');
    end
    return;
end
decision = struct('allowed', true, 'reason', 'ok');
end

function plan = transport_plan(state, id, binding)
if ~strcmp(id, 'loopback.v1') || ~strcmp(binding, 'mcp.loopback.v1')
    plan = [];
    return;
end
plan = struct();
plan.binding = struct('id', id, 'binding', binding, ...
    'capabilities', {{'tools.list', 'tools.call'}});
plan.open = @() transport_open(state);
end

function resource = transport_open(state)
state('sessions') = state('sessions') + 1;
transport = @(method, params) transport_rpc(state, method, params);
client = praxo.mcp_client(transport, '0.4.0', '2025-03-26');
tools = praxo.mcp_list_tools(client);
state('tools') = numel(tools);
echo = praxo.mcp_call_tool(client, 'echo', praxo.parse_json('{"text":"hello"}'));
state('echo') = echo.value;
resource = struct('close', @() transport_close(state));
end

function value = transport_close(state)
if state('closes') > 0
    error('double close');
end
state('closes') = state('closes') + 1;
state('sessions') = 0;
state('deletes') = state('deletes') + 1;
value = true;
end

function result = transport_rpc(state, method, params)
switch method
    case 'initialize'
        result = praxo.parse_json(['{"protocolVersion":"2025-03-26",' ...
            '"serverInfo":{"name":"loopback-mcp","version":"1.0.0"}}']);
    case 'tools/list'
        result = praxo.parse_json(['{"tools":[' ...
            '{"name":"echo","description":"Echo","inputSchema":{"type":"object"}},' ...
            '{"name":"add","description":"Add","inputSchema":{"type":"object"}}]}']);
    case 'tools/call'
        [name, ~] = praxo.json_field(params, 'name');
        if strcmp(name.value, 'echo')
            result = praxo.parse_json(['{"content":[{"type":"text",' ...
                '"text":"hello"}],"isError":false}']);
        else
            result = praxo.parse_json(['{"content":[{"type":"text",' ...
                '"text":"3"}],"structuredContent":{"sum":3},"isError":false}']);
        end
    otherwise
        result = praxo.parse_json('{}');
end
end
