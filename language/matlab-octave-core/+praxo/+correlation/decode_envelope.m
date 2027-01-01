function snapshot = decode_envelope(envelope)
if ~isstruct(envelope) || ~isscalar(envelope)
    praxo.correlation.invalid('envelope must be an object');
end
allowed = {'kind', 'version', 'runId', 'rootRunId', 'sessionId', ...
    'correlationRef', 'sessionRef', 'processRef', 'checkpointRef', ...
    'domainRefs', 'causalLinks'};
names = fieldnames(envelope);
for index = 1:numel(names)
    if ~any(strcmp(names{index}, allowed))
        praxo.correlation.invalid('envelope contains unknown fields');
    end
end
if ~isfield(envelope, 'kind') || ~ischar(envelope.kind) || ...
        ~strcmp(envelope.kind, 'praxo/correlation') || ...
        ~isfield(envelope, 'version') || ~ischar(envelope.version) || ...
        ~strcmp(envelope.version, '0.5.0')
    praxo.correlation.invalid('envelope kind or version mismatch');
end
if praxo.correlation.corr_helper('byte_len', praxo.correlation.canonical_json(envelope)) > 4096
    praxo.correlation.invalid('envelope exceeds byte budget');
end
snapshot = struct();
string_fields = {'runId', 'rootRunId', 'sessionId'};
for index = 1:numel(string_fields)
    key = string_fields{index};
    if isfield(envelope, key)
        snapshot.(key) = envelope.(key);
    end
end
if ~isfield(snapshot, 'runId') || ~isfield(snapshot, 'rootRunId')
    praxo.correlation.invalid('envelope requires runId and rootRunId');
end
ref_fields = {'correlationRef', 'sessionRef', 'processRef', 'checkpointRef'};
for index = 1:numel(ref_fields)
    key = ref_fields{index};
    if isfield(envelope, key)
        snapshot.(key) = envelope.(key);
    end
end
array_limits = {'domainRefs', 8; 'causalLinks', 8};
for index = 1:size(array_limits, 1)
    key = array_limits{index, 1};
    if isfield(envelope, key)
        value = envelope.(key);
        if ~iscell(value) || numel(value) > array_limits{index, 2}
            praxo.correlation.invalid(['envelope ' key ' exceeds propagation limit']);
        end
        snapshot.(key) = value;
    end
end
snapshot = praxo.correlation.validate_snapshot(snapshot, true);
end
