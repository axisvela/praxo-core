function projection = candidate_project(value)
if isstruct(value) && isscalar(value) && isfield(value, 'code') && ...
        isfield(value, 'category') && isfield(value, 'operation')
    failure = value;
else
    failure = praxo.candidate_classify(value, 'run.execute');
end
projection = struct('code', failure.code, 'category', failure.category, ...
    'operation', failure.operation);
end
