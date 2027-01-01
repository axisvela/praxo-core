function ref = map_symbivela_record(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('SYMBIVELA record must be an object');
end
if ~isfield(record, 'kind') || ~ischar(record.kind)
    praxo.correlation.invalid('unknown SYMBIVELA mapping kind');
end
kind = record.kind;
if strcmp(kind, 'approval')
    identifier = pick_id(record, 'approval_id');
    input = struct('id', identifier);
    if isfield(record, 'version')
        input.version = record.version;
    end
    ref = praxo.correlation.map_ref('symbivela', 'approval', input, false);
elseif strcmp(kind, 'humanDecision')
    identifier = pick_id(record, 'decision_id');
    input = struct('id', identifier);
    if isfield(record, 'version')
        input.version = record.version;
    end
    ref = praxo.correlation.map_ref('symbivela', 'humanDecision', input, false);
else
    praxo.correlation.invalid('unknown SYMBIVELA mapping kind');
end
end

function identifier = pick_id(record, preferred)
identifier = [];
if isfield(record, preferred)
    candidate = record.(preferred);
    if ~(isempty(candidate) && ~ischar(candidate))
        identifier = candidate;
    end
end
if isempty(identifier) && isfield(record, 'id')
    identifier = record.id;
end
if isempty(identifier) && ~ischar(identifier)
    identifier = [];
end
end
