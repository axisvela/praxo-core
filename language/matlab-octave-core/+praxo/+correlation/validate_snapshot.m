function result = validate_snapshot(value, untrusted)
if nargin < 2 || isempty(untrusted)
    untrusted = false;
end
if ~islogical(untrusted) || ~isscalar(untrusted)
    untrusted = logical(untrusted);
end
if ~isstruct(value) || ~isscalar(value)
    praxo.correlation.invalid('snapshot must be an object');
end
allowed = {'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', ...
    'sessionId', 'scopeRef', 'correlationRef', 'sessionRef', 'processRef', ...
    'checkpointRef', 'domainRefs', 'causalLinks'};
names = fieldnames(value);
for index = 1:numel(names)
    if ~any(strcmp(names{index}, allowed))
        praxo.correlation.invalid('snapshot contains unknown fields');
    end
end
result = struct();
string_fields = {'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', 'sessionId'};
for index = 1:numel(string_fields)
    key = string_fields{index};
    if isfield(value, key)
        if strcmp(key, 'sessionId')
            result.(key) = praxo.correlation.corr_helper('valid_session_id', value.(key));
        else
            result.(key) = praxo.correlation.corr_helper('valid_id', value.(key));
        end
    end
end
if isfield(result, 'runId') && isfield(result, 'parentRunId') && ...
        strcmp(result.runId, result.parentRunId)
    praxo.correlation.invalid('run cannot be its own parent');
end
ref_fields = {'scopeRef', 'scope'; 'correlationRef', 'correlation'; ...
    'sessionRef', 'session'; 'processRef', 'process'; ...
    'checkpointRef', 'checkpoint'};
for index = 1:size(ref_fields, 1)
    key = ref_fields{index, 1};
    if ~isfield(value, key)
        continue;
    end
    if isempty(value.(key)) && ~isstruct(value.(key))
        praxo.correlation.invalid([key ' must be omitted when absent, not null']);
    end
    if isstruct(value.(key)) && isscalar(value.(key)) && isempty(fieldnames(value.(key)))
        praxo.correlation.invalid([key ' must be omitted when absent, not null']);
    end
    result.(key) = praxo.correlation.validate_ref( ...
        value.(key), {ref_fields{index, 2}}, untrusted);
end
if isfield(value, 'domainRefs')
    raw = value.domainRefs;
    if ~iscell(raw) || numel(raw) > 32
        praxo.correlation.invalid('domainRefs exceeds limit');
    end
    merged = {};
    for index = 1:numel(raw)
        item = praxo.correlation.validate_ref(raw{index}, {}, untrusted);
        duplicate = false;
        for offset = 1:numel(merged)
            if praxo.correlation.corr_helper('ref_key_equal', merged{offset}, item)
                duplicate = true;
                break;
            end
        end
        if ~duplicate
            merged{end + 1} = item;
        end
    end
    if ~isempty(merged)
        result.domainRefs = merged;
    end
end
if isfield(value, 'causalLinks')
    raw = value.causalLinks;
    if ~iscell(raw) || numel(raw) > 16
        praxo.correlation.invalid('causalLinks exceeds limit');
    end
    merged = {};
    for index = 1:numel(raw)
        item = praxo.correlation.validate_link(raw{index}, untrusted);
        duplicate = false;
        for offset = 1:numel(merged)
            if praxo.correlation.corr_helper('link_key_equal', merged{offset}, item)
                duplicate = true;
                break;
            end
        end
        if ~duplicate
            merged{end + 1} = item;
        end
    end
    if ~isempty(merged)
        result.causalLinks = merged;
    end
end
if praxo.correlation.corr_helper('byte_len', praxo.correlation.canonical_json(result)) > 4096
    praxo.correlation.invalid('snapshot exceeds byte budget');
end
end
