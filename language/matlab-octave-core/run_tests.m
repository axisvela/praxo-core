function run_tests()
root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
implementation = fullfile(root, 'language', 'matlab-octave-core');
addpath(implementation);
addpath(fullfile(implementation, 'tests'));
spec = praxo.spec_version();
catalog = praxo.parse_json(fileread(fullfile(root, 'spec', 'contract-versions.json')));
versions = field_value(catalog, 'versions');
index = find(strcmp(versions.value(:, 1), spec), 1, 'last');
assert(~isempty(index));
entry = versions.value{index, 2};
vectors = fullfile(root, 'spec', field_value(entry, 'vectors').value);
groups = {'toolcall', 'jsonschema', 'plugin', 'memory', 'event', 'stream', ...
    'checkpoint', 'policy', 'context', 'middleware', 'agent-loop'};
for i = 1:numel(groups)
    document = praxo.parse_json(fileread(fullfile(vectors, [groups{i} '.json'])));
    assert(strcmp(field_value(document, 'specVersion').value, spec));
    assert(strcmp(field_value(document, 'group').value, groups{i}));
    cases = field_value(document, 'vectors');
    assert(strcmp(cases.kind, 'array') && ~isempty(cases.value));
end
test_json();
test_toolcall();
test_schema();
test_manifest();
test_memory();
test_event();
test_harmovela();
test_stream();
test_checkpoint();
test_policy();
test_context();
test_middleware();
test_agent();
test_correlation();
test_hitl();
test_session();
test_openai();
test_provider_adapters();
test_http_default();
test_agent_provider_results();
test_mcp();
test_otel();
test_retriever();
test_delegation();
test_service_auth();
test_correlation05();
disp('All declared MATLAB/Octave Core vector groups passed');
end

function value = field_value(node, key)
index = find(strcmp(node.value(:, 1), key), 1, 'last');
assert(~isempty(index));
value = node.value{index, 2};
end
