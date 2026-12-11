function test_portable_config()
here = fileparts(mfilename('fullpath'));
addpath(fullfile(here, '..', '..', 'matlab-octave-core', 'tool'));
proposal = fullfile(here, '..', '..', '..', 'spec', 'proposals', 'portable-config');
test_manifest(proposal);
test_tool_loop(proposal);
test_policy_denial(proposal);
test_extensions(proposal);
disp('test_portable_config passed');
end

function test_manifest(proposal)
manifest = jsondecode(fileread(fullfile(proposal, 'fixtures', 'manifest.json')));
for index = 1:numel(manifest.cases)
    item = manifest.cases{index};
    allow = false;
    if isfield(item, 'hostAllowNoPolicy')
        allow = item.hostAllowNoPolicy;
    end
    diagnostics = portable_config.validate_file(fullfile(proposal, item.file), allow);
    if isempty(diagnostics) ~= item.valid
        detail = '';
        for offset = 1:numel(diagnostics)
            detail = [detail diagnostics(offset).stage '/' diagnostics(offset).code ':' ...
                strjoin(diagnostics(offset).path, '.') '; '];
        end
        error(['manifest ' item.file ' ' detail]);
    end
    codes = {};
    for offset = 1:numel(diagnostics)
        codes{end + 1} = diagnostics(offset).code;
    end
    if isfield(item, 'expect')
        expected = item.expect;
        if isstruct(expected)
            expected = num2cell(expected);
        end
        for offset = 1:numel(expected)
            assert(any(strcmp(codes, expected{offset}.code)), ...
                ['manifest ' item.file ' missing ' expected{offset}.code]);
        end
    end
end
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
