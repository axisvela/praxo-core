function envelope = encode_envelope(snapshot)
validated = praxo.correlation.validate_snapshot(snapshot, false);
if ~isfield(validated, 'runId') || ~isfield(validated, 'rootRunId')
    praxo.correlation.invalid('propagated snapshot requires runId and rootRunId');
end
envelope = struct('kind', 'praxo/correlation', 'version', '0.5.0', ...
    'runId', validated.runId, 'rootRunId', validated.rootRunId);
if isfield(validated, 'sessionId')
    envelope.sessionId = validated.sessionId;
end
ref_fields = {'correlationRef', 'sessionRef', 'processRef', 'checkpointRef'};
for index = 1:numel(ref_fields)
    key = ref_fields{index};
    if isfield(validated, key)
        envelope.(key) = praxo.correlation.project_ref(validated.(key));
    end
end
if isfield(validated, 'domainRefs')
    refs = validated.domainRefs;
    if numel(refs) > 8
        praxo.correlation.invalid('domainRefs exceeds propagation limit');
    end
    projected = cell(1, numel(refs));
    for index = 1:numel(refs)
        projected{index} = praxo.correlation.project_ref(refs{index});
    end
    envelope.domainRefs = projected;
end
if isfield(validated, 'causalLinks')
    links = validated.causalLinks;
    if numel(links) > 8
        praxo.correlation.invalid('causalLinks exceeds propagation limit');
    end
    projected = cell(1, numel(links));
    for index = 1:numel(links)
        projected{index} = struct('type', links{index}.type, ...
            'target', praxo.correlation.project_ref(links{index}.target));
    end
    envelope.causalLinks = projected;
end
if praxo.correlation.corr_helper('byte_len', praxo.correlation.canonical_json(envelope)) > 4096
    praxo.correlation.invalid('envelope exceeds byte budget');
end
end
