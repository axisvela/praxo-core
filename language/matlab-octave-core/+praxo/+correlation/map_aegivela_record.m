function result = map_aegivela_record(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('AEGIVELA record must be an object');
end
if ~isfield(record, 'kind')
    praxo.correlation.invalid('kind must be a non-empty trimmed string');
end
kind = praxo.correlation.corr_helper('text', record.kind, 'kind');
allowed = {'policyEvaluation', 'policyDecision', 'approval', 'grant', 'evidence'};
if ~any(strcmp(kind, allowed))
    praxo.correlation.invalid('unknown AEGIVELA mapping kind');
end
input = struct();
if isfield(record, 'id')
    input.id = record.id;
end
if isfield(record, 'version')
    input.version = record.version;
end
ref = praxo.correlation.map_ref('aegivela', kind, input, false);
result = struct('ref', ref);
end
