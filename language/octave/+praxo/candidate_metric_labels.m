function labels = candidate_metric_labels(value)
fields = praxo.candidate_metric_fields();
if ~isstruct(value) || ~isscalar(value)
    invalid();
end
names = fieldnames(value);
for i = 1:numel(names)
    if ~any(strcmp(fields, names{i}))
        invalid();
    end
end
for i = 1:numel(fields)
    if ~isfield(value, fields{i}) || ~ischar(value.(fields{i})) || isempty(value.(fields{i}))
        invalid();
    end
end
entry = praxo.candidate_catalog(value.code);
if isempty(entry)
    invalid();
end
if ~strcmp(value.category, entry.category)
    invalid();
end
if ~any(strcmp(entry.operations, value.operation))
    invalid();
end
labels = struct('code', value.code, 'category', value.category, ...
    'operation', value.operation);
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end
