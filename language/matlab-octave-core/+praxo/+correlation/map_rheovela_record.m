function result = map_rheovela_record(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('RHEOVELA record must be an object');
end
if ~isfield(record, 'kind') || ~ischar(record.kind)
    praxo.correlation.invalid('unknown RHEOVELA mapping kind');
end
if strcmp(record.kind, 'process')
    identifier = [];
    if isfield(record, 'stream_id')
        candidate = record.stream_id;
        if ~(isempty(candidate) && ~ischar(candidate))
            identifier = candidate;
        end
    end
    if isempty(identifier) && isfield(record, 'id')
        identifier = record.id;
    end
    input = struct('id', identifier);
    ref = praxo.correlation.map_ref('rheovela', 'process', input, false);
elseif strcmp(record.kind, 'event')
    if ~isfield(record, 'id')
        praxo.correlation.invalid('id must be a non-empty trimmed string');
    end
    identifier = praxo.correlation.corr_helper('text', record.id, 'id');
    ref = praxo.correlation.map_ref('rheovela', 'event', struct('id', identifier), false);
else
    praxo.correlation.invalid('unknown RHEOVELA mapping kind');
end
result = struct('ref', ref, 'orderingAuthority', 'rheovela');
end
