function result = map_ontovela_effect(record)
if ~isstruct(record) || ~isscalar(record)
    praxo.correlation.invalid('ONTOVELA effect must be an object');
end
if ~isfield(record, 'effectId')
    praxo.correlation.invalid('effectId must be a non-empty trimmed string');
end
effect_id = praxo.correlation.corr_helper('text', record.effectId, 'effectId');
if ~isfield(record, 'stateKind')
    praxo.correlation.invalid('stateKind must be a non-empty trimmed string');
end
state_kind = praxo.correlation.corr_helper('text', record.stateKind, 'stateKind');
if ~any(strcmp(praxo.correlation.corr_helper('world_state_kinds'), state_kind))
    praxo.correlation.invalid('ONTOVELA effect stateKind is required and must be in frozen enum');
end
if strcmp(state_kind, 'observed')
    validate_observed(record, 'ONTOVELA effect');
end
if ~isfield(record, 'evidenceRef') || ~isstruct(record.evidenceRef) || ...
        ~isscalar(record.evidenceRef)
    praxo.correlation.invalid('ONTOVELA effect requires evidenceRef');
end
evidence = praxo.correlation.validate_ref(record.evidenceRef, {}, true);
effect_ref = praxo.correlation.map_ref('ontovela', 'effect', ...
    struct('id', effect_id), false);
assertion_id = ['effect:' effect_id];
if isfield(record, 'assertionId')
    candidate = record.assertionId;
    use_candidate = true;
    if ischar(candidate)
        use_candidate = ~isempty(candidate);
    elseif isempty(candidate)
        use_candidate = false;
    elseif isnumeric(candidate) && isscalar(candidate) && candidate == 0
        use_candidate = false;
    end
    if use_candidate
        if ~ischar(candidate)
            praxo.correlation.invalid('ONTOVELA assertionId must be a string');
        end
        assertion_id = candidate;
    end
end
assertion_ref = praxo.correlation.map_ref('ontovela', 'assertion', ...
    struct('id', assertion_id), false);
result = struct('effectRef', effect_ref, 'assertionRef', assertion_ref, ...
    'stateKind', state_kind, 'evidenceRef', evidence);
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
