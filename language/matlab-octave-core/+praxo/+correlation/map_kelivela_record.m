function result = map_kelivela_record(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('Kelivela record must be an object');
end
if ~isfield(record, 'kind') || ~ischar(record.kind)
    praxo.correlation.invalid('unknown Kelivela mapping kind');
end
if any(strcmp(record.kind, {'sandbox', 'operation'}))
    if ~isfield(record, 'id')
        praxo.correlation.invalid('id must be a non-empty trimmed string');
    end
    identifier = praxo.correlation.corr_helper('text', record.id, 'id');
    ref = praxo.correlation.map_ref('kelivela', record.kind, ...
        struct('id', identifier), false);
else
    praxo.correlation.invalid('unknown Kelivela mapping kind');
end
result = struct('ref', ref);
end
