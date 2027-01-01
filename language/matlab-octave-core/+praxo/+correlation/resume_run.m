function result = resume_run(previous, new_run_id, checkpoint_ref, relation, host_scope_ref)
if nargin < 3
    checkpoint_ref = [];
end
if nargin < 4 || isempty(relation)
    relation = 'resume-of';
end
if nargin < 5
    host_scope_ref = [];
end
p = praxo.correlation.validate_snapshot(previous, false);
if ~isfield(p, 'runId')
    praxo.correlation.invalid('previous run has no runId');
end
new_run_id = praxo.correlation.corr_helper('valid_id', new_run_id);
if strcmp(new_run_id, p.runId)
    praxo.correlation.invalid('resume must mint a new runId');
end
if ~ischar(relation) || ...
        ~any(strcmp(relation, {'resume-of', 'retry-of'}))
    praxo.correlation.invalid('resume relation must be resume-of or retry-of');
end
link = struct('type', relation, 'target', struct('source', 'praxo-core', ...
    'type', 'run', 'id', p.runId, 'verified', true));
result = struct('runId', new_run_id, 'rootRunId', new_run_id, ...
    'causalLinks', {{link}});
if ~(isempty(checkpoint_ref) && ~isstruct(checkpoint_ref))
    cref = praxo.correlation.validate_ref(checkpoint_ref, {'checkpoint'}, false);
    result.checkpointRef = cref;
    result.causalLinks{end + 1} = struct('type', relation, 'target', cref);
end
copy_keys = {'sessionId', 'correlationRef', 'processRef'};
for index = 1:numel(copy_keys)
    if isfield(p, copy_keys{index})
        result.(copy_keys{index}) = p.(copy_keys{index});
    end
end
if ~(isempty(host_scope_ref) && ~isstruct(host_scope_ref))
    result.scopeRef = praxo.correlation.validate_ref( ...
        host_scope_ref, {'scope'}, false);
end
result = praxo.correlation.validate_snapshot(result, false);
end
