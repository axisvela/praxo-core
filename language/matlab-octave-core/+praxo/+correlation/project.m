function result = project(snapshot, include_scope_ref, include_domain_refs)
if nargin < 2 || isempty(include_scope_ref)
    include_scope_ref = false;
end
if nargin < 3 || isempty(include_domain_refs)
    include_domain_refs = false;
end
snap = praxo.correlation.validate_snapshot(snapshot, false);
result = struct('specVersion', '0.5.0');
string_fields = {'runId', 'rootRunId', 'parentRunId', 'actionId', ...
    'attemptId', 'sessionId'};
for index = 1:numel(string_fields)
    key = string_fields{index};
    if isfield(snap, key)
        result.(key) = snap.(key);
    end
end
ref_fields = {'correlationRef', 'sessionRef', 'processRef', 'checkpointRef'};
for index = 1:numel(ref_fields)
    key = ref_fields{index};
    if isfield(snap, key)
        result.(key) = praxo.correlation.project_ref(snap.(key));
    end
end
if include_scope_ref && isfield(snap, 'scopeRef')
    result.scopeRef = praxo.correlation.project_ref(snap.scopeRef);
end
if include_domain_refs && isfield(snap, 'domainRefs')
    refs = snap.domainRefs;
    projected = cell(1, numel(refs));
    for index = 1:numel(refs)
        projected{index} = praxo.correlation.project_ref(refs{index});
    end
    result.domainRefs = projected;
end
if isfield(snap, 'causalLinks')
    links = snap.causalLinks;
    projected = cell(1, numel(links));
    for index = 1:numel(links)
        projected{index} = struct('type', links{index}.type, ...
            'target', praxo.correlation.project_ref(links{index}.target));
    end
    result.causalLinks = projected;
end
end
