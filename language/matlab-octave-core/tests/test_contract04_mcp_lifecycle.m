function test_contract04_mcp_lifecycle()
preflight_before_open();
owned_release_and_borrowed();
partial_failures_and_primary_error();
disp('test_contract04_mcp_lifecycle passed');
end

function preflight_before_open()
modes = {
    'missing-server', 'CONFIG_BINDING_UNRESOLVED';
    'planner-error', 'CONFIG_BINDING_UNRESOLVED';
    'wrong-id', 'CONFIG_BINDING_UNRESOLVED';
    'wrong-binding', 'CONFIG_BINDING_UNRESOLVED';
    'missing-capability', 'CONFIG_BINDING_UNRESOLVED';
    'unsupported-capability', 'CONFIG_CAPABILITY_UNSUPPORTED';
    'missing-tool', 'CONFIG_BINDING_UNRESOLVED';
    'missing-policy', 'CONFIG_BINDING_UNRESOLVED';
    'missing-model', 'CONFIG_BINDING_UNRESOLVED';
    'extension-plan', 'CONFIG_EXTENSION_UNSUPPORTED';
    'extension-verify', 'CONFIG_EXTENSION_UNRESOLVED';
    'extension-lifecycle', 'CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED';
    'ceiling', 'CONFIG_LIMIT_EXCEEDS_CEILING'
};
for index = 1:size(modes, 1)
    mode = modes{index, 1};
    state = new_state();
    installer = make_installer(state);
    bindings = make_bindings(state, installer);
    doc = lifecycle_doc(true, 2);
    options = struct('hostAllowNoPolicy', false);
    switch mode
        case 'missing-server'
            doc = strrep(doc, '"binding":"calendar.other.v1"', ...
                '"binding":"mcp.missing.v1"');
        case 'planner-error'
            doc = strrep(doc, '"binding":"calendar.other.v1"', ...
                '"binding":"mcp.error.v1"');
        case 'wrong-id'
            state('override_id:calendar.other.v1') = 'wrong.v1';
        case 'wrong-binding'
            state('override_binding:calendar.other.v1') = 'other.v1';
        case 'missing-capability'
            state('override_caps:calendar.other.v1') = {'tools.list'};
        case 'unsupported-capability'
            state('capabilities') = {};
        case 'missing-tool'
            state('tool_missing') = true;
        case 'missing-policy'
            state('policy_missing') = true;
        case 'missing-model'
            state('model_missing') = true;
        case 'extension-plan'
            state('fail_plan') = 'memory.vector.v1';
        case 'extension-verify'
            state('fail_verify') = 'memory.vector.v1';
        case 'extension-lifecycle'
            bindings.extensionInstaller = rmfield(installer, 'cleanup');
        case 'ceiling'
            options.maxStepsCeiling = 4;
    end
    result = praxo.config04_load(doc, bindings, options);
    assert(~result.ok && isempty(result.agent), mode);
    assert(strcmp(result.diagnostics(1).code, modes{index, 2}), ...
        [mode ': ' result.diagnostics(1).code]);
    state = freeze_state(state);
    assert(state('opens') == 0 && state('closes') == 0);
    assert(state('installs') == 0 && state('activates') == 0 && ...
        state('cleanups') == 0);
    assert(state('model_calls') == 0 && state('tool_calls') == 0);
    log = state('log');
    for entry = 1:numel(log)
        assert(isempty(strfind(log{entry}, 'open:')));
        assert(isempty(strfind(log{entry}, 'install:')));
        assert(isempty(strfind(log{entry}, 'activate:')));
        assert(isempty(strfind(log{entry}, 'close:')));
        assert(isempty(strfind(log{entry}, 'cleanup:')));
    end
    assert(isempty(result.report.release()));
end
end

function owned_release_and_borrowed()
state = new_state();
installer = make_installer(state);
bindings = make_bindings(state, installer);
doc = lifecycle_doc(true, 2);
result = praxo.config04_load(doc, bindings, struct('hostAllowNoPolicy', false));
assert(result.ok && numel(result.revision) == 64);
assert(isequal(result.report.extensions, ...
    {'middleware.pii-redaction.v1', 'memory.vector.v1'}));
assert(isequal(result.report.mcpServers, ...
    {'calendar.calendar-read.v1', 'calendar.secondary.v1'}));
state = freeze_state(state);
assert(state('opens') == 2 && state('closes') == 0);
assert(state('installs') == 2 && state('activates') == 2 && ...
    state('cleanups') == 0);
for repeat = 1:3
    diagnostics = result.report.release();
    assert(isempty(diagnostics));
    diagnostics = result.agent.release();
    assert(isempty(diagnostics));
end
state = freeze_state(state);
assert(state('closes') == 2 && state('cleanups') == 2);
log = state('log');
tail = log(end - 3:end);
assert(isequal(tail, {'cleanup:memory.vector.v1', ...
    'cleanup:middleware.pii-redaction.v1', ...
    'close:calendar.other.v1', 'close:calendar.remote.v1'}));

state = new_state();
state('borrowed:calendar.remote.v1') = true;
installer = make_installer(state);
bindings = make_bindings(state, installer);
result = praxo.config04_load(lifecycle_doc(false, 2), bindings, ...
    struct('hostAllowNoPolicy', false));
assert(result.ok);
state = freeze_state(state);
assert(state('opens') == 1 && state('closes') == 0);
assert(isempty(result.report.release()));
state = freeze_state(state);
assert(state('opens') == 1 && state('closes') == 1);
assert(state('borrowed_closes') == 0);
end

function partial_failures_and_primary_error()
state = new_state();
state('fail_open:calendar.other.v1') = true;
installer = make_installer(state);
bindings = make_bindings(state, installer);
result = praxo.config04_load(lifecycle_doc(false, 2), bindings, ...
    struct('hostAllowNoPolicy', false));
assert(~result.ok && isempty(result.agent));
assert(strcmp(result.diagnostics(1).code, 'CONFIG_BINDING_UNRESOLVED'));
state = freeze_state(state);
assert(state('opens') == 2 && state('closes') == 1);
assert(isempty(result.report.release()));
state = freeze_state(state);
assert(state('closes') == 1);

state = new_state();
state('fail_activate') = 'memory.vector.v1';
installer = make_installer(state);
bindings = make_bindings(state, installer);
result = praxo.config04_load(lifecycle_doc(true, 2), bindings, ...
    struct('hostAllowNoPolicy', false));
assert(~result.ok && isempty(result.agent));
assert(strcmp(result.diagnostics(1).code, 'CONFIG_EXTENSION_UNRESOLVED'));
state = freeze_state(state);
assert(state('opens') == 2 && state('closes') == 2);
assert(state('installs') == 2 && state('activates') == 1 && ...
    state('cleanups') == 2);
log = state('log');
assert(isequal(log(end - 3:end), {'cleanup:memory.vector.v1', ...
    'cleanup:middleware.pii-redaction.v1', ...
    'close:calendar.other.v1', 'close:calendar.remote.v1'}));
assert(isempty(result.report.release()));
state = freeze_state(state);
assert(state('closes') == 2 && state('cleanups') == 2);

state = new_state();
state('fail_activate') = 'memory.vector.v1';
state('fail_close:calendar.other.v1') = true;
installer = make_installer(state);
bindings = make_bindings(state, installer);
result = praxo.config04_load(lifecycle_doc(true, 2), bindings, ...
    struct('hostAllowNoPolicy', false));
assert(~result.ok && isempty(result.agent));
assert(strcmp(result.diagnostics(1).code, 'CONFIG_EXTENSION_UNRESOLVED'));
codes = arrayfun(@(item) item.code, result.diagnostics, 'UniformOutput', false);
assert(any(strcmp(codes, 'CONFIG_CLEANUP_FAILED')));
for index = 1:numel(result.diagnostics)
    assert(isempty(strfind(result.diagnostics(index).message, 'SECRET')));
end
state = freeze_state(state);
assert(state('closes') == 2 && state('cleanups') == 2);
repeated = result.report.release();
assert(all(arrayfun(@(item) strcmp(item.code, 'CONFIG_CLEANUP_FAILED'), repeated)));
state = freeze_state(state);
assert(state('closes') == 2 && state('cleanups') == 2);
end

function raw = lifecycle_doc(extensions, servers)
server_one = ['{"id":"calendar.calendar-read.v1","transport":"host-bound",' ...
    '"required":true,"capabilities":["tools.list","tools.call"],' ...
    '"binding":"calendar.remote.v1"}'];
server_two = ['{"id":"calendar.secondary.v1","transport":"host-bound",' ...
    '"required":true,"capabilities":["tools.list","tools.call"],' ...
    '"binding":"calendar.other.v1"}'];
if servers == 1
    server_text = server_one;
else
    server_text = [server_one ',' server_two];
end
extension_text = '';
if extensions
    extension_text = ['"extensions":[' ...
        '{"id":"middleware.pii-redaction.v1","required":true,"config":{"mode":"mask"}},' ...
        '{"id":"memory.vector.v1","required":true,"config":{"storeRef":"primary"}}],'];
end
raw = ['{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",' ...
    '"agent":{"model":{"adapter":"fixture","model":"fixture"},' ...
    '"governance":{"policy":{"mode":"required","binding":"policy.read.v1"},' ...
    '"toolScope":{"mode":"named","names":["catalog.lookup"]}},' ...
    '"tools":[{"name":"catalog.lookup","binding":"tool.catalog-lookup.v1"}],' ...
    '"limits":{"maxSteps":8},"requirements":["final-tool-reauthorization"]},' ...
    extension_text '"mcpServers":[' server_text ']}'];
end

function state = new_state()
state = containers.Map();
state('opens') = 0;
state('closes') = 0;
state('installs') = 0;
state('activates') = 0;
state('cleanups') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
state('borrowed_closes') = 0;
state('log') = {};
state('capabilities') = {'final-tool-reauthorization'};
end

function snapshot = freeze_state(state)
snapshot = state;
end

function installer = make_installer(state)
installer = struct();
installer.plan = @(id, config) installer_plan(state, id, config);
installer.verify = @(plan) installer_verify(state, plan);
installer.install = @(plan) installer_install(state, plan);
installer.activate = @(resource) installer_activate(state, resource);
installer.cleanup = @(resource) installer_cleanup(state, resource);
end

function plan = installer_plan(state, id, config)
state('log') = [state('log') {['plan:' id]}];
if state.isKey('fail_plan') && strcmp(state('fail_plan'), id)
    error('plan unavailable');
end
plan = struct('id', id, 'version', '1.0.0');
end

function verified = installer_verify(state, plan)
state('log') = [state('log') {['verify:' plan.id]}];
if state.isKey('fail_verify') && strcmp(state('fail_verify'), plan.id)
    verified = false;
else
    verified = true;
end
end

function resource = installer_install(state, plan)
state('log') = [state('log') {['install:' plan.id]}];
if state.isKey('fail_install') && strcmp(state('fail_install'), plan.id)
    error('install failed');
end
state('installs') = state('installs') + 1;
resource = struct('id', plan.id);
end

function value = installer_activate(state, resource)
state('log') = [state('log') {['activate:' resource.id]}];
if state.isKey('fail_activate') && strcmp(state('fail_activate'), resource.id)
    error('activate failed');
end
state('activates') = state('activates') + 1;
value = true;
end

function value = installer_cleanup(state, resource)
state('log') = [state('log') {['cleanup:' resource.id]}];
state('cleanups') = state('cleanups') + 1;
if state.isKey('fail_cleanup') && strcmp(state('fail_cleanup'), resource.id)
    error('cleanup failed');
end
value = true;
end

function bindings = make_bindings(state, installer)
bindings = struct();
bindings.model = @(adapter, name) lifecycle_model_factory(state);
bindings.tool = @(name, binding) lifecycle_tool(state, name);
bindings.policy = @(binding) lifecycle_policy(state);
bindings.supportsCapability = @(id) any(strcmp(state('capabilities'), id));
bindings.mcpPlan = @(id, binding) lifecycle_plan(state, id, binding);
bindings.extensionInstaller = installer;
end

function model = lifecycle_model_factory(state)
if state.isKey('model_missing') && state('model_missing')
    model = [];
    return;
end
model = @(request) lifecycle_model_run(state, request);
end

function response = lifecycle_model_run(state, request)
state('model_calls') = state('model_calls') + 1;
response = struct('content', 'configured');
end

function tool = lifecycle_tool(state, name)
if (state.isKey('tool_missing') && state('tool_missing')) || ...
        strcmp(name, 'missing.tool')
    error('missing tool');
end
tool = praxo.tool(name, name, @(arguments) lifecycle_tool_run(state, arguments));
end

function value = lifecycle_tool_run(state, arguments)
state('tool_calls') = state('tool_calls') + 1;
value = arguments;
end

function policy = lifecycle_policy(state)
if state.isKey('policy_missing') && state('policy_missing')
    policy = [];
    return;
end
policy = @(action) lifecycle_policy_run(action);
end

function decision = lifecycle_policy_run(action)
decision = struct('allowed', true, 'reason', 'ok');
end

function plan = lifecycle_plan(state, id, binding)
if strcmp(binding, 'mcp.missing.v1')
    plan = [];
    return;
end
if strcmp(binding, 'mcp.error.v1')
    error('planner failed');
end
if strcmp(binding, 'calendar.remote.v1')
    base_id = 'calendar.calendar-read.v1';
    caps = {'tools.list', 'tools.call'};
elseif strcmp(binding, 'calendar.other.v1')
    base_id = 'calendar.secondary.v1';
    caps = {'tools.list', 'tools.call'};
elseif strcmp(binding, 'mcp.loopback.v1')
    base_id = 'loopback.v1';
    caps = {'tools.list', 'tools.call'};
else
    plan = [];
    return;
end
target_id = base_id;
target_binding = binding;
target_caps = caps;
key = ['override_id:' binding];
if state.isKey(key), target_id = state(key); end
key = ['override_binding:' binding];
if state.isKey(key), target_binding = state(key); end
key = ['override_caps:' binding];
if state.isKey(key), target_caps = state(key); end
plan = struct();
plan.binding = struct('id', target_id, 'binding', target_binding, ...
    'capabilities', {target_caps});
key = ['borrowed:' binding];
if state.isKey(key) && state(key)
    plan.borrowed = true;
    return;
end
plan.open = @() open_transport(state, binding);
end

function resource = open_transport(state, binding)
state('opens') = state('opens') + 1;
state('log') = [state('log') {['open:' binding]}];
if isKey(state, ['fail_open:' binding])
    error('open failed');
end
if strcmp(binding, 'mcp.loopback.v1')
    resource = loopback_open(state);
    return;
end
resource = struct('close', @() close_transport(state, binding));
end

function value = close_transport(state, binding)
state('closes') = state('closes') + 1;
state('log') = [state('log') {['close:' binding]}];
if isKey(state, ['closed:' binding])
    error('double close');
end
state(['closed:' binding]) = true;
if isKey(state, ['fail_close:' binding])
    error('SECRET transport close detail');
end
value = true;
end

function resource = loopback_open(state)
state('sessions') = 1;
transport = @(method, params) loopback_rpc(state, method, params);
client = praxo.mcp_client(transport, '0.4.0', '2025-03-26');
tools = praxo.mcp_list_tools(client);
state('tools') = numel(tools);
echo = praxo.mcp_call_tool(client, 'echo', praxo.parse_json('{"text":"hello"}'));
state('echo') = echo.value;
resource = struct('close', @() loopback_close(state));
end

function value = loopback_close(state)
if state.isKey('closed:loopback') && state('closed:loopback')
    error('double close');
end
state('closed:loopback') = true;
state('closes') = state('closes') + 1;
state('sessions') = 0;
state('deletes') = state('deletes') + 1;
state('log') = [state('log') {'delete:loopback'}];
value = true;
end

function result = loopback_rpc(state, method, params)
switch method
    case 'initialize'
        result = praxo.parse_json(['{"protocolVersion":"2025-03-26",' ...
            '"serverInfo":{"name":"loopback-mcp","version":"1.0.0"}}']);
    case 'tools/list'
        result = praxo.parse_json(['{"tools":[{"name":"echo","description":"Echo",' ...
            '"inputSchema":{"type":"object"}},{"name":"add","description":"Add",' ...
            '"inputSchema":{"type":"object"}}]}']);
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
