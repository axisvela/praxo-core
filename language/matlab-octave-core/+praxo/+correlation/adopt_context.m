function result = adopt_context(incoming, local_run_id, session_id, host_scope_ref)
if nargin < 3 || isempty(session_id)
    session_id = [];
end
if nargin < 4
    host_scope_ref = [];
end
incoming = praxo.correlation.validate_snapshot(incoming, true);
if ~isfield(incoming, 'runId')
    praxo.correlation.invalid('propagated context has no runId');
end
run_id = praxo.correlation.corr_helper('valid_id', local_run_id);
if strcmp(run_id, incoming.runId)
    praxo.correlation.invalid('adopted runId must differ from propagated runId');
end
result = struct('runId', run_id, 'rootRunId', run_id);
if ~isempty(session_id)
    result.sessionId = session_id;
elseif isfield(incoming, 'sessionId')
    result.sessionId = incoming.sessionId;
end
ref_fields = {'correlationRef', 'sessionRef', 'processRef', 'checkpointRef'};
for index = 1:numel(ref_fields)
    key = ref_fields{index};
    if isfield(incoming, key)
        ref = praxo.correlation.project_ref(incoming.(key));
        ref.verified = false;
        result.(key) = ref;
    end
end
if ~(isempty(host_scope_ref) && ~isstruct(host_scope_ref))
    result.scopeRef = praxo.correlation.validate_ref( ...
        host_scope_ref, {'scope'}, false);
end
if isfield(incoming, 'domainRefs')
    refs = incoming.domainRefs;
    count = min(numel(refs), 8);
    projected = cell(1, count);
    for index = 1:count
        ref = praxo.correlation.project_ref(refs{index});
        ref.verified = false;
        projected{index} = ref;
    end
    result.domainRefs = projected;
end
links = {};
if isfield(incoming, 'causalLinks')
    for index = 1:numel(incoming.causalLinks)
        link = incoming.causalLinks{index};
        target = praxo.correlation.project_ref(link.target);
        target.verified = false;
        links{end + 1} = struct('type', link.type, 'target', target);
    end
end
new_link = struct('type', 'links-run', 'target', struct( ...
    'source', 'praxo-core', 'type', 'run', 'id', incoming.runId, ...
    'verified', false));
duplicate = false;
for index = 1:numel(links)
    if praxo.correlation.corr_helper('link_key_equal', links{index}, new_link)
        duplicate = true;
        break;
    end
end
if ~duplicate
    links{end + 1} = new_link;
end
if ~isempty(links)
    if numel(links) > 16
        praxo.correlation.invalid('adopted causalLinks exceed snapshot limit');
    end
    result.causalLinks = links;
end
result = praxo.correlation.validate_snapshot(result, false);
end
