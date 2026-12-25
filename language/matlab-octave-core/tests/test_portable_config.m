function test_portable_config()
here = fileparts(mfilename('fullpath'));
addpath(fullfile(here, '..', 'tool'));
proposal = fullfile(here, '..', '..', '..', 'spec', 'portable-config');
test_portable_config_validation(proposal);
test_tool_loop(proposal);
test_policy_denial(proposal);
test_extensions(proposal);
test_mcp_binding(proposal);
test_legacy_contract_boundary(proposal);
disp('test_portable_config passed');
end

function test_tool_loop(proposal)
[model, modelCounter] = tool_model();
[tool, toolCounter] = counted_tool();
bindings = make_bindings(model, tool, allow_policy());
result = portable_config.load(fileread(fullfile(proposal, 'example.catalog-read.json')), bindings);
assert(result.ok);
run = praxo.candidate_run('go', result.agent);
assert(strcmp(run.output, 'done'));
assert(modelCounter('n') == 2);
assert(toolCounter('n') == 1);
end

function test_policy_denial(proposal)
[model, ~] = tool_model();
[tool, toolCounter] = counted_tool();
bindings = make_bindings(model, tool, deny_policy());
result = portable_config.load(fileread(fullfile(proposal, 'example.catalog-read.json')), bindings);
assert(result.ok);
info = [];
try
    praxo.candidate_run('go', result.agent);
    error('test:portable', 'expected policy denial');
catch error
    info = praxo.candidate_failure('info', error);
end
assert(strcmp(info.code, 'AGENT_POLICY_DENIED'));
assert(toolCounter('n') == 0);
end

function test_extensions(proposal)
data = fileread(fullfile(proposal, 'valid', 'with-extensions.json'));
missing = extension_bindings(@(id) false);
missingResult = portable_config.load(data, missing);
assert(~missingResult.ok);
codes = {};
for index = 1:numel(missingResult.diagnostics)
    codes{end + 1} = missingResult.diagnostics(index).code;
end
assert(any(strcmp(codes, 'CONFIG_EXTENSION_UNSUPPORTED')));
optional = extension_bindings(@(id) strcmp(id, 'middleware.pii-redaction.v1'));
optionalResult = portable_config.load(data, optional);
assert(optionalResult.ok);
assert(numel(optionalResult.extensions) == 1);
assert(strcmp(optionalResult.extensions{1}, 'middleware.pii-redaction.v1'));
assert(numel(optionalResult.skippedExtensions) == 1);
assert(strcmp(optionalResult.skippedExtensions{1}, 'memory.vector.v1'));
resolved = extension_bindings(@supports_resolved);
resolvedResult = portable_config.load(data, resolved);
assert(resolvedResult.ok);
assert(isempty(resolvedResult.skippedExtensions));
assert(any(strcmp(resolvedResult.extensions, 'memory.vector.v1')));
end

function test_mcp_binding(proposal)
data = fileread(fullfile(proposal, 'valid', 'with-mcp-servers.json'));
missing = mcp_bindings([]);
missingResult = portable_config.load(data, missing);
assert(~missingResult.ok);
codes = {};
for index = 1:numel(missingResult.diagnostics)
    codes{end + 1} = missingResult.diagnostics(index).code;
end
assert(any(strcmp(codes, 'CONFIG_BINDING_UNRESOLVED')));
resolved = mcp_bindings(@mcp_resolver);
resolvedResult = portable_config.load(data, resolved);
assert(resolvedResult.ok);
assert(numel(resolvedResult.mcpServers) == 1);
assert(strcmp(resolvedResult.mcpServers{1}, 'calendar.calendar-read.v1'));
assert(isempty(resolvedResult.skippedMcpServers));
optionalData = strrep(data, '"required": true', '"required": false');
optional = mcp_bindings([]);
optionalResult = portable_config.load(optionalData, optional);
assert(optionalResult.ok);
assert(isempty(optionalResult.mcpServers));
assert(numel(optionalResult.skippedMcpServers) == 1);
assert(strcmp(optionalResult.skippedMcpServers{1}, 'calendar.calendar-read.v1'));
end

function test_legacy_contract_boundary(proposal)
[model, ~] = tool_model();
[tool, ~] = counted_tool();
bindings = make_bindings(model, tool, allow_policy());
raw = fileread(fullfile(proposal, 'example.catalog-read.json'));
assert(portable_config.load(raw, bindings).ok);
upgraded = strrep(raw, '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"');
result = portable_config.load(upgraded, bindings);
assert(~result.ok);
codes = cellfun(@(item) item.code, num2cell(result.diagnostics), 'UniformOutput', false);
assert(any(strcmp(codes, 'CONFIG_CONTRACT_UNSUPPORTED')));
end

function value = mcp_resolver(id, binding)
if strcmp(id, 'calendar.calendar-read.v1') && ...
        strcmp(binding, 'calendar.remote.v1')
    value = struct('id', id, 'binding', binding, ...
        'capabilities', {{'tools.list', 'tools.call'}});
else
    value = [];
end
end

function bindings = mcp_bindings(resolver)
bindings = struct();
bindings.model = @(adapter, name) static_model();
bindings.tool = @(name, binding) catalog_tool();
bindings.policy = @(binding) allow_policy();
bindings.supportsCapability = @(id) strcmp(id, 'final-tool-reauthorization');
bindings.supportsExtension = @(id) false;
bindings.extension = @(id, config) [];
bindings.mcpServer = resolver;
end

function model = static_model()
model = @(request) struct('content', 'done');
end

function [model, counter] = tool_model()
counter = containers.Map('KeyType', 'char', 'ValueType', 'double');
counter('n') = 0;
model = @next;
function response = next(request)
    counter('n') = counter('n') + 1;
    if counter('n') == 1
        response = struct('content', '', 'toolCalls', ...
            {{struct('id', 'c1', 'name', 'catalog.lookup', 'arguments', praxo.parse_json('{}'))}});
    else
        response = struct('content', 'done');
    end
end
end

function [tool, counter] = counted_tool()
counter = containers.Map('KeyType', 'char', 'ValueType', 'double');
counter('n') = 0;
tool = praxo.tool('catalog.lookup', '', @(arguments) count_tool(counter, arguments));
end

function value = count_tool(counter, arguments)
counter('n') = counter('n') + 1;
value = praxo.json_make_string('ok');
end

function policy = allow_policy()
policy = @(action) struct('allowed', true, 'reason', '');
end

function policy = deny_policy()
policy = @(action) struct('allowed', ~strcmp(action.kind, 'tool.invoke'), 'reason', 'denied');
end

function bindings = make_bindings(model, tool, policy)
bindings = struct();
bindings.model = @(adapter, name) model;
bindings.tool = @(name, binding) tool;
bindings.policy = @(binding) policy;
bindings.supportsCapability = @(id) strcmp(id, 'final-tool-reauthorization');
bindings.supportsExtension = @(id) false;
bindings.extension = @(id, config) [];
end

function tool = catalog_tool()
tool = praxo.tool('catalog.lookup', '', @identity_tool);
end

function value = identity_tool(arguments)
value = praxo.json_make_string('ok');
end

function tf = supports_resolved(id)
tf = strcmp(id, 'middleware.pii-redaction.v1') || strcmp(id, 'memory.vector.v1');
end

function bindings = extension_bindings(supports)
bindings = struct();
bindings.model = @(adapter, name) static_model();
bindings.tool = @(name, binding) catalog_tool();
bindings.policy = @(binding) allow_policy();
bindings.supportsCapability = @(id) false;
bindings.supportsExtension = supports;
bindings.extension = @(id, config) [];
end
