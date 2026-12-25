function test_portable_config_validation(proposal)
here = fileparts(mfilename('fullpath'));
addpath(fullfile(here, '..', 'tool'));
if nargin < 1
    proposal = fullfile(here, '..', '..', '..', 'spec', 'portable-config');
end
manifests = {'manifest.json', 'mcp-manifest.json'};
for manifest_index = 1:numel(manifests)
    manifest = jsondecode(fileread(fullfile(proposal, 'fixtures', manifests{manifest_index})));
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
upgraded = strrep(fileread(fullfile(proposal, 'example.catalog-read.json')), ...
    '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"');
diagnostics = portable_config.validate(upgraded, false);
assert(any(arrayfun(@(item) strcmp(item.stage, 'semantics') && ...
    strcmp(item.code, 'CONFIG_CONTRACT_UNSUPPORTED'), diagnostics)));
disp('test_portable_config_validation passed');
end
