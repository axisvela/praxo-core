function ref = map_nomivela_evidence(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('NOMIVELA evidence must be an object');
end
if ~isfield(record, 'source')
    praxo.correlation.invalid('evidence source must be a non-empty trimmed string');
end
source = praxo.correlation.corr_helper('text', record.source, 'evidence source');
if ~isfield(record, 'correlationId')
    praxo.correlation.invalid('evidence correlationId must be a non-empty trimmed string');
end
correlation_id = praxo.correlation.corr_helper('text', record.correlationId, ...
    'evidence correlationId');
evidence_id = [source ':' correlation_id];
if isfield(record, 'id')
    candidate = record.id;
    use_id = true;
    if ischar(candidate)
        use_id = ~isempty(candidate);
    elseif isempty(candidate)
        use_id = false;
    elseif isnumeric(candidate) && isscalar(candidate) && candidate == 0
        use_id = false;
    end
    if use_id
        if ~ischar(candidate)
            praxo.correlation.invalid('NOMIVELA evidence id must be a string');
        end
        evidence_id = candidate;
    end
end
evidence = struct('id', evidence_id);
if isfield(record, 'version')
    evidence.version = record.version;
end
ref = praxo.correlation.map_ref('nomivela', 'evidence', evidence, false);
end
