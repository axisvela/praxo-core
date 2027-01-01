function result = map_ontovela_assertion(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('ONTOVELA StateAssertion must be an object');
end
if ~isfield(record, 'id')
    praxo.correlation.invalid('id must be a non-empty trimmed string');
end
assertion_id = praxo.correlation.corr_helper('text', record.id, 'id');
if ~isfield(record, 'source')
    praxo.correlation.invalid('source must be a non-empty trimmed string');
end
praxo.correlation.corr_helper('text', record.source, 'source');
if ~isfield(record, 'stateKind')
    praxo.correlation.invalid('stateKind must be a non-empty trimmed string');
end
state_kind = praxo.correlation.corr_helper('text', record.stateKind, 'stateKind');
if ~any(strcmp(praxo.correlation.corr_helper('world_state_kinds'), state_kind))
    praxo.correlation.invalid('ONTOVELA stateKind not in frozen enum');
end
if isfield(record, 'basisStatus')
    if ~ischar(record.basisStatus)
        praxo.correlation.invalid('ONTOVELA basisStatus not in frozen enum');
    end
    basis_status = record.basisStatus;
else
    basis_status = 'ready';
end
if ~any(strcmp(praxo.correlation.corr_helper('basis_statuses'), basis_status))
    praxo.correlation.invalid('ONTOVELA basisStatus not in frozen enum');
end
if strcmp(basis_status, 'ready') && ...
        ~any(strcmp(praxo.correlation.corr_helper('real_basis_kinds'), state_kind))
    praxo.correlation.invalid('ONTOVELA ready basis requires observed, reported or derived state');
end
if strcmp(state_kind, 'observed')
    validate_observed(record, 'ONTOVELA assertion');
end
ref = praxo.correlation.map_ref('ontovela', 'assertion', ...
    struct('id', assertion_id), false);
result = struct('assertionRef', ref, 'stateKind', state_kind, ...
    'basisStatus', basis_status);
if isfield(record, 'evidenceRef')
    result.evidenceRef = praxo.correlation.validate_ref(record.evidenceRef, {}, true);
end
end

function validate_observed(record, label)
if ~isfield(record, 'sourceVerified') || ~islogical(record.sourceVerified) || ...
        ~isscalar(record.sourceVerified) || ~record.sourceVerified
    praxo.correlation.invalid([label ': observed state requires sourceVerified']);
end
if ~isfield(record, 'sourceClass') || ~ischar(record.sourceClass) || ...
        ~strcmp(record.sourceClass, 'independent-observer')
    praxo.correlation.invalid([label ': observed state requires independent-observer']);
end
if ~isfield(record, 'evidenceRef') || ~isstruct(record.evidenceRef) || ...
        ~isscalar(record.evidenceRef) || isempty(fieldnames(record.evidenceRef))
    praxo.correlation.invalid([label ': observed state requires evidenceRef']);
end
praxo.correlation.validate_ref(record.evidenceRef, {}, false);
end
