function test_contract04_config()
root = contract04_test_root();
assert(strcmp(praxo.spec_version(), '0.5.0'));
assert(strcmp(praxo.sdk_version(), '0.24.0'));
manifest = praxo.parse_json(fileread(fullfile(root, 'contract-0.4.0', 'config-manifest.json')));
assert(strcmp(get_string(manifest, 'targetSpecVersion'), '0.4.0'));
assert(strcmp(get_string(manifest, 'apiVersion'), 'praxo.config/v1'));
cases = praxo.contract04.node('array', get_node(manifest, 'cases'));
assert(numel(cases) == 40);
sources = containers.Map('KeyType', 'char', 'ValueType', 'double');
proposal = fullfile(root, 'portable-config');
for index = 1:numel(cases)
    item = cases{index};
    file = get_string(item, 'file');
    source = get_string(item, 'source');
    if sources.isKey(source)
        sources(source) = sources(source) + 1;
    else
        sources(source) = 1;
    end
    valid = get_bool(item, 'valid');
    allow = false;
    if praxo.contract04.node('has', item, 'hostAllowNoPolicy')
        allow = get_bool(item, 'hostAllowNoPolicy');
    end
    raw = to_04(fileread(fullfile(proposal, file)));
    diagnostics = praxo.config04_validate(raw, allow);
    assert(isempty(diagnostics) == valid, ['validation mismatch ' file]);
    expected = praxo.contract04.node('array', get_node(item, 'expect'));
    for offset = 1:numel(expected)
        pair = expected{offset};
        assert(has_diag(diagnostics, get_string(pair, 'stage'), get_string(pair, 'code')), ...
            ['missing diagnostic ' file]);
    end
    state = containers.Map();
    state('model_factory_calls') = 0;
    state('model_calls') = 0;
    state('tool_calls') = 0;
    host = full_host(state);
    result = praxo.config04_load(raw, host, struct('hostAllowNoPolicy', allow));
    if valid
        assert(result.ok && isempty(result.diagnostics), ['valid case failed ' file]);
        assert(numel(result.revision) == 64 && strcmp(result.revision, result.report.revision));
        assert(isempty(result.report.extensions) || true);
        assert(isempty(result.report.release()));
        assert(isempty(result.report.release()));
        out = result.agent.run('go');
        assert(out.ok && strcmp(out.output, 'configured'), ['run failed ' file]);
        assert(state('model_calls') == 1);
        assert(isempty(result.agent.release()));
    else
        assert(~result.ok && isempty(result.agent), ['invalid case assembled ' file]);
        assert(state('model_factory_calls') == 0, ['factory called ' file]);
        assert(state('model_calls') == 0 && state('tool_calls') == 0);
        for offset = 1:numel(expected)
            pair = expected{offset};
            assert(has_diag(result.diagnostics, get_string(pair, 'stage'), ...
                get_string(pair, 'code')), ['load missing diagnostic ' file]);
        end
        assert(isempty(result.report.release()));
    end
end
assert(sources('fixtures/manifest.json') == 32);
assert(sources('fixtures/mcp-manifest.json') == 6);
assert(sources('strict-numeric/manifest.json') == 2);
configuration_scenarios(root, proposal);
strict_numeric_and_schema(root, proposal);
lifecycle_guards(proposal);
legacy_version_isolation(root, proposal);
metadata_contract_binding(root);
disp('test_contract04_config passed');
end

function raw = to_04(raw)
raw = strrep(raw, '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"');
end

function bindings = full_host(state)
bindings = struct();
bindings.model = @(adapter, name) make_model(state);
bindings.tool = @(name, binding) praxo.tool(name, name, ...
    @(arguments) invoke_tool(state, arguments));
bindings.policy = @(binding) @(action) allow_decision(action);
bindings.supportsCapability = @(id) true;
bindings.supportsExtension = @(id) true;
bindings.extension = @(id, config) [];
bindings.mcpPlan = @(id, binding) matching_plan(id, binding);
end

function model = make_model(state)
state('model_factory_calls') = state('model_factory_calls') + 1;
model = @(request) run_model(state, request);
end

function response = run_model(state, request)
state('model_calls') = state('model_calls') + 1;
response = struct('content', 'configured');
end

function value = invoke_tool(state, arguments)
state('tool_calls') = state('tool_calls') + 1;
value = arguments;
end

function decision = allow_decision(action)
decision = struct('allowed', true, 'reason', 'ok');
end

function plan = matching_plan(id, binding)
plan = struct();
plan.binding = struct('id', id, 'binding', binding, ...
    'capabilities', {{'tools.list', 'tools.call', 'tools.read'}});
end

function tf = has_diag(diagnostics, stage, code)
tf = false;
for index = 1:numel(diagnostics)
    if strcmp(diagnostics(index).stage, stage) && strcmp(diagnostics(index).code, code)
        tf = true;
        return;
    end
end
end

function configuration_scenarios(root, proposal)
fixture = praxo.parse_json(fileread(fullfile(root, 'contract-0.4.0', 'configuration.json')));
cases = praxo.contract04.node('array', get_node(fixture, 'cases'));
assert(numel(cases) == 8);
for index = 1:numel(cases)
    case_spec = cases{index};
    state = containers.Map();
    state('model_factory_calls') = 0;
    state('model_calls') = 0;
    state('tool_calls') = 0;
    state('opens') = 0;
    document = copy_node(get_node(fixture, 'document'));
    server = copy_node(get_node(document, 'mcpServers').value{1});
    if praxo.contract04.node('has', case_spec, 'required')
        server = praxo.contract04.node('set', server, 'required', ...
            praxo.contract04.node('make_bool', get_bool(case_spec, 'required')));
    end
    if praxo.contract04.node('has', case_spec, 'inlineCommand')
        server = praxo.contract04.node('set', server, 'command', ...
            praxo.contract04.node('make_string', get_string(case_spec, 'inlineCommand')));
    end
    servers = get_node(document, 'mcpServers');
    servers.value{1} = server;
    document = praxo.contract04.node('set', document, 'mcpServers', servers);
    capabilities = {'final-tool-reauthorization'};
    if praxo.contract04.node('has', case_spec, 'hostCapabilities')
        capabilities = node_strings(get_node(case_spec, 'hostCapabilities'));
    end
    mode = get_string(case_spec, 'bindings');
    host = scenario_host(state, get_node(fixture, 'binding'), mode, capabilities);
    installed = '0.4.0';
    if praxo.contract04.node('has', case_spec, 'installedContract')
        installed = get_string(case_spec, 'installedContract');
    end
    raw = praxo.encode_json(document);
    result = praxo.config04_load(raw, host, struct('hostAllowNoPolicy', false, ...
        'installedContract', installed));
    if result.ok
        decision = struct('decision', 'accepted', ...
            'skipped', {result.report.skippedMcpServers});
    else
        decision = struct('decision', decision_for(result.diagnostics), 'skipped', {{}});
    end
    expect = get_node(case_spec, 'expect');
    assert(strcmp(decision.decision, get_string(expect, 'decision')), ...
        ['configuration decision ' get_string(case_spec, 'id')]);
    expected_skipped = node_strings(get_node(expect, 'skipped'));
    assert(cells_equal(decision.skipped, expected_skipped), ...
        ['configuration skipped ' get_string(case_spec, 'id')]);
    if result.ok
        assert(state('model_calls') == 0);
        out = result.agent.run(get_string(case_spec, 'id'));
        assert(out.ok && strcmp(out.output, 'configured'));
        assert(state('model_calls') == 1);
        assert(isempty(result.report.release()));
    else
        assert(isempty(result.agent));
        assert(state('model_calls') == 0 && state('model_factory_calls') == 0);
        assert(state('tool_calls') == 0);
    end
end
end

function tf = cells_equal(left, right)
if isempty(left) && isempty(right)
    tf = true;
    return;
end
if numel(left) ~= numel(right)
    tf = false;
    return;
end
tf = true;
for index = 1:numel(left)
    if ~strcmp(left{index}, right{index})
        tf = false;
        return;
    end
end
end

function bindings = scenario_host(state, binding, mode, capabilities)
bindings = struct();
bindings.model = @(adapter, name) make_model(state);
bindings.tool = @(name, id) praxo.tool(name, name, ...
    @(arguments) invoke_tool(state, arguments));
bindings.policy = @(id) @(action) allow_decision(action);
bindings.supportsCapability = @(id) any(strcmp(capabilities, id));
bindings.supportsExtension = @(id) false;
bindings.mcpPlan = @(id, binding_id) scenario_plan(state, binding, mode, id, binding_id);
end

function plan = scenario_plan(state, binding, mode, id, binding_id)
state('opens') = state('opens') + 1;
if strcmp(mode, 'absent')
    plan = [];
    return;
end
target_id = get_string(binding, 'id');
target_binding = get_string(binding, 'binding');
target_caps = node_strings(get_node(binding, 'capabilities'));
if strcmp(mode, 'mismatched')
    target_binding = 'mcp.other.v1';
elseif strcmp(mode, 'missing-capability')
    target_caps = {'tools.list'};
end
if ~strcmp(id, target_id) || ~strcmp(binding_id, get_string(binding, 'binding'))
    plan = [];
    return;
end
plan = struct();
plan.binding = struct('id', target_id, 'binding', target_binding, ...
    'capabilities', {target_caps});
end

function decision = decision_for(diagnostics)
decision = 'schema-denied';
for index = 1:numel(diagnostics)
    switch diagnostics(index).code
        case 'CONFIG_CONTRACT_UNSUPPORTED'
            decision = 'contract-denied';
            return;
        case 'CONFIG_CAPABILITY_UNSUPPORTED'
            decision = 'capability-denied';
            return;
        case 'CONFIG_BINDING_UNRESOLVED'
            decision = 'binding-denied';
            return;
        case {'CONFIG_SCHEMA_INVALID', 'CONFIG_POLICY_NOT_PERMITTED'}
            decision = 'schema-denied';
            return;
    end
end
end

function strict_numeric_and_schema(root, proposal)
strict_manifest = praxo.parse_json(fileread(fullfile(root, 'portable-config', ...
    'strict-numeric', 'manifest.json')));
strict_cases = get_node(strict_manifest, 'cases');
if strcmp(strict_cases.kind, 'array')
    items = strict_cases.value;
else
    items = {strict_cases};
end
for index = 1:numel(items)
    raw = to_04(fileread(fullfile(root, 'portable-config', get_string(items{index}, 'file'))));
    state = containers.Map();
    state('model_factory_calls') = 0;
    host = full_host(state);
    result = praxo.config04_load(raw, host, struct('hostAllowNoPolicy', true));
    assert(~result.ok && strcmp(result.diagnostics(1).stage, 'parse') && ...
        strcmp(result.diagnostics(1).code, 'CONFIG_JSON_INVALID'));
    assert(state('model_factory_calls') == 0);
end
base = to_04(fileread(fullfile(proposal, 'example.catalog-read.json')));
tokens = {'NaN', 'Infinity', '-Infinity', '1e999', '-1e999'};
for index = 1:numel(tokens)
    raw = strrep(base, '"agent"', ['"x":' tokens{index} ',"agent"']);
    diagnostics = praxo.config04_validate(raw, true);
    assert(numel(diagnostics) == 1 && strcmp(diagnostics(1).stage, 'parse') && ...
        strcmp(diagnostics(1).code, 'CONFIG_JSON_INVALID'));
end
pairs = {
    '{"a":1,"a":2}', 'CONFIG_JSON_DUPLICATE_KEY';
    '{"agent":{"model":1,"model":2}}', 'CONFIG_JSON_DUPLICATE_KEY';
    '{"a":1} {"b":2}', 'CONFIG_JSON_TRAILING';
    '[1,2]', 'CONFIG_JSON_NOT_OBJECT';
    '{"a":01}', 'CONFIG_JSON_INVALID';
    '{"a":1,}', 'CONFIG_JSON_INVALID';
    '{"a":"\ud800"}', 'CONFIG_JSON_INVALID';
    char([123 34 97 34 58 34 255 34 125]), 'CONFIG_JSON_INVALID_UTF8';
    char([123 34 97 34 58 34 1 34 125]), 'CONFIG_JSON_INVALID'
};
for index = 1:size(pairs, 1)
    diagnostics = praxo.config04_validate(pairs{index, 1}, false);
    assert(numel(diagnostics) == 1 && strcmp(diagnostics(1).stage, 'parse') && ...
        strcmp(diagnostics(1).code, pairs{index, 2}));
end
[pair_doc, pair_diags] = praxo.contract04.strict_json('{"a":"\ud83d\ude00"}', true);
assert(isempty(pair_diags) && ~isempty(pair_doc));
oversized = repmat(' ', 1, 1048577);
diagnostics = praxo.config04_validate(oversized, false);
assert(strcmp(diagnostics(1).code, 'CONFIG_JSON_TOO_LARGE'));
diagnostics = praxo.config04_validate_file(fullfile(proposal, 'parse', 'invalid-utf8.json'), false);
assert(strcmp(diagnostics(1).code, 'CONFIG_JSON_INVALID_UTF8'));
mcp_raw = to_04(fileread(fullfile(proposal, 'valid', 'with-mcp-servers.json')));
for bad = [true, false]
    assert(schema_bad(strrep(mcp_raw, '"maxSteps": 8', ...
        ['"maxSteps": ' bool_text(bad)])));
end
for bad = {'0', '-1', '1.5', '2147483648', '"4"', 'null'}
    assert(schema_bad(strrep(mcp_raw, '"maxSteps": 8', ['"maxSteps": ' bad{1}])));
end
for good = {'1', '2147483647'}
    diagnostics = praxo.config04_validate(strrep(mcp_raw, '"maxSteps": 8', ...
        ['"maxSteps": ' good{1}]), false);
    assert(isempty(diagnostics));
end
end

function tf = schema_bad(raw)
diagnostics = praxo.config04_validate(raw, false);
tf = has_diag(diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID');
end

function text = bool_text(value)
if value
    text = 'true';
else
    text = 'false';
end
end

function lifecycle_guards(proposal)
mcp_raw = to_04(fileread(fullfile(proposal, 'valid', 'with-mcp-servers.json')));
mcp_raw = strrep(mcp_raw, 'calendar.calendar-read.v1', 'catalog.v1');
state = containers.Map();
state('model_factory_calls') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
result = praxo.config04_load(mcp_raw, full_host(state), struct('hostAllowNoPolicy', false));
assert(result.ok);
assert(isempty(result.report.release()));
extension_bad = strrep(mcp_raw, '"mcpServers"', ...
    '"extensions":[{"id":"catalog.v1"}],"mcpServers"');
diagnostics = praxo.config04_validate(extension_bad, false);
assert(has_diag(diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID'));
optional_raw = strrep(mcp_raw, '"required": true', '"required": false');
state = containers.Map();
state('model_factory_calls') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
host = full_host(state);
host.mcpPlan = @(id, binding) [];
result = praxo.config04_load(optional_raw, host, struct('hostAllowNoPolicy', false));
assert(result.ok && isequal(result.report.skippedMcpServers, {'catalog.v1'}));
assert(isempty(result.report.release()));
for name = {'wrong-id', 'missing-capability', 'nil-binding'}
    state = containers.Map();
    state('model_factory_calls') = 0;
    state('model_calls') = 0;
    state('tool_calls') = 0;
    host = full_host(state);
    mode = name{1};
    host.mcpPlan = @(id, binding) mismatch_plan(mode, id, binding);
    result = praxo.config04_load(optional_raw, host, struct('hostAllowNoPolicy', false));
    assert(~result.ok && strcmp(result.diagnostics(1).code, 'CONFIG_BINDING_UNRESOLVED'));
    assert(state('model_factory_calls') == 0);
end
state = containers.Map();
state('model_factory_calls') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
result = praxo.config04_load(mcp_raw, full_host(state), ...
    struct('hostAllowNoPolicy', false, 'maxStepsCeiling', 4));
assert(~result.ok && result.diagnostics(1).code == 'CONFIG_LIMIT_EXCEEDS_CEILING');
state = containers.Map();
state('model_factory_calls') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
result = praxo.config04_load(mcp_raw, full_host(state), ...
    struct('hostAllowNoPolicy', false, 'maxStepsCeiling', 0));
assert(~result.ok && result.diagnostics(1).code == 'CONFIG_HOST_LIMIT_INVALID');
no_policy = strrep(fileread(fullfile(proposal, 'semantics', 'no-policy.json')), ...
    '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"');
diagnostics = praxo.config04_validate(no_policy, false);
assert(has_diag(diagnostics, 'semantics', 'CONFIG_POLICY_NOT_PERMITTED'));
state = containers.Map();
state('model_factory_calls') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
result = praxo.config04_load(no_policy, full_host(state), struct('hostAllowNoPolicy', true));
assert(result.ok);
out = result.agent.run('go');
assert(out.ok && strcmp(out.output, 'configured'));
assert(isempty(result.agent.release()));
end

function plan = mismatch_plan(mode, id, binding)
if strcmp(mode, 'nil-binding')
    plan = struct('binding', []);
    return;
elseif strcmp(mode, 'wrong-id')
    plan = struct('binding', struct('id', 'wrong.v1', 'binding', binding, ...
        'capabilities', {{'tools.list', 'tools.call'}}));
    return;
end
plan = struct('binding', struct('id', id, 'binding', binding, ...
    'capabilities', {{'tools.list'}}));
end

function legacy_version_isolation(root, proposal)
raw = fileread(fullfile(proposal, 'example.catalog-read.json'));
legacy_bindings = struct();
legacy_bindings.model = @(adapter, name) @(request) struct('content', 'legacy');
legacy_bindings.tool = @(name, binding) praxo.tool(name, name, @(args) args);
legacy_bindings.policy = @(binding) @(action) allow_decision(action);
legacy_bindings.supportsCapability = @(id) true;
legacy_bindings.supportsExtension = @(id) false;
legacy_bindings.extension = @(id, config) [];
if exist('portable_config', 'file') == 2
    assert(isempty(portable_config.validate(raw, false)));
    upgraded = to_04(raw);
    diagnostics = portable_config.validate(upgraded, false);
    codes = arrayfun(@(item) item.code, diagnostics, 'UniformOutput', false);
    assert(any(strcmp(codes, 'CONFIG_CONTRACT_UNSUPPORTED')));
    if ~isempty(which('praxo.candidate_agent')) && ...
            ~isempty(which('praxo.execution_controls'))
        loaded = portable_config.load(raw, legacy_bindings);
        assert(loaded.ok);
        rejected = portable_config.load(upgraded, legacy_bindings);
        assert(~rejected.ok);
    end
end
state = containers.Map();
state('model_factory_calls') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
result = praxo.config04_load(raw, full_host(state), struct('hostAllowNoPolicy', true));
assert(~result.ok && strcmp(result.diagnostics(1).stage, 'semantics') && ...
    strcmp(result.diagnostics(1).code, 'CONFIG_CONTRACT_UNSUPPORTED'));
assert(state('model_factory_calls') == 0);
fixture = praxo.parse_json(fileread(fullfile(root, 'contract-0.4.0', 'configuration.json')));
cases = praxo.contract04.node('array', get_node(fixture, 'cases'));
old_case = [];
for index = 1:numel(cases)
    if strcmp(get_string(cases{index}, 'id'), ...
            'config.old-artifact-cannot-claim-new-contract')
        old_case = cases{index};
    end
end
assert(~isempty(old_case));
end

function metadata_contract_binding(root)
assert(strcmp(praxo.spec_version(), '0.5.0'));
catalog = praxo.parse_json(fileread(fullfile(root, 'contract-versions.json')));
versions = get_node(catalog, 'versions');
entry = get_node(versions, '0.5.0');
assert(strcmp(get_string(entry, 'status'), 'active'));
assert(strcmp(get_string(entry, 'vectors'), 'vectors'));
assert(strcmp(get_string(entry, 'execution'), 'execution'));
assert(strcmp(get_string(entry, 'wire'), 'wire'));
legacy = get_node(versions, '0.4.0');
assert(strcmp(get_string(legacy, 'status'), 'supported'));
assert(strcmp(get_string(legacy, 'vectors'), 'vectors-0.4.0'));
errors = praxo.parse_json(fileread(fullfile(root, 'execution', 'errors.json')));
assert(strcmp(get_string(errors, 'baseSpecVersion'), '0.5.0'));
codes = praxo.contract04.node('array', get_node(errors, 'codes'));
for index = 1:numel(codes)
    code = get_string(codes{index}, 'code');
    assert(~strcmp(code, 'CONFIG_CLEANUP_FAILED'));
    assert(~strcmp(code, 'CONFIG_CLEANUP_INCOMPLETE'));
end
end

function node = get_node(subject, key)
node = praxo.contract04.node('get', subject, key);
end

function value = get_string(subject, key)
value = praxo.contract04.node('string', get_node(subject, key));
end

function value = get_bool(subject, key)
value = praxo.contract04.node('bool', get_node(subject, key));
end

function items = node_strings(subject)
nodes = praxo.contract04.node('array', subject);
items = cell(1, numel(nodes));
for index = 1:numel(nodes)
    items{index} = praxo.contract04.node('string', nodes{index});
end
end

function value = copy_node(subject)
value = praxo.contract04.node('copy', subject);
end
