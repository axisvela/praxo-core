function result = map_harmovela_envelope(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('Harmovela envelope must be an object');
end
if ~isfield(record, 'id')
    praxo.correlation.invalid('id must be a non-empty trimmed string');
end
envelope_id = praxo.correlation.corr_helper('text', record.id, 'id');
if ~isfield(record, 'source')
    praxo.correlation.invalid('source must be a non-empty trimmed string');
end
praxo.correlation.corr_helper('text', record.source, 'source');
event_ref = praxo.correlation.map_ref('harmovela', 'event', ...
    struct('id', envelope_id), false);
result = struct('eventRef', event_ref, 'causalLinks', {{}});
if isfield(record, 'correlation_id')
    correlation_id = praxo.correlation.corr_helper('text', ...
        record.correlation_id, 'correlation_id');
    result.correlationRef = struct('source', 'harmovela', ...
        'type', 'correlation', 'id', correlation_id, 'verified', false);
end
if isfield(record, 'causation_id')
    causation_id = praxo.correlation.corr_helper('text', ...
        record.causation_id, 'causation_id');
    result.causalLinks{end + 1} = struct('type', 'triggered-by', ...
        'target', struct('source', 'harmovela', 'type', 'event', ...
        'id', causation_id, 'verified', false));
end
end
