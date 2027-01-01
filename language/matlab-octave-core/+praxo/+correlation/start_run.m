function result = start_run(parent, run_id, session_id, host)
if nargin < 1
    parent = [];
end
if nargin < 3 || isempty(session_id)
    session_id = [];
end
if nargin < 4 || isempty(host)
    host = struct();
end
if ~isstruct(host) || ~isscalar(host)
    praxo.correlation.invalid('host context must be an object');
end
run_id = praxo.correlation.corr_helper('valid_id', run_id);
allowed_host = {'scopeRef', 'correlationRef', 'sessionRef', 'processRef'};
host_names = fieldnames(host);
for index = 1:numel(host_names)
    if ~any(strcmp(host_names{index}, allowed_host))
        praxo.correlation.invalid('host context contains non-host keys');
    end
end
host_refs = struct();
host_types = {'scopeRef', 'scope'; 'correlationRef', 'correlation'; ...
    'sessionRef', 'session'; 'processRef', 'process'};
for index = 1:size(host_types, 1)
    key = host_types{index, 1};
    if isfield(host, key)
        host_refs.(key) = praxo.correlation.validate_ref( ...
            host.(key), {host_types{index, 2}}, false);
    end
end
if isempty(parent) && ~isstruct(parent)
    result = struct('runId', run_id, 'rootRunId', run_id);
    if ischar(session_id) && ~isempty(session_id)
        result.sessionId = session_id;
    elseif ~isempty(session_id)
        result.sessionId = session_id;
    end
else
    p = praxo.correlation.validate_snapshot(parent, false);
    if ~isfield(p, 'runId')
        praxo.correlation.invalid('parent run has no runId');
    end
    if strcmp(p.runId, run_id)
        praxo.correlation.invalid('spawn runId must differ from parent runId');
    end
    if isfield(p, 'rootRunId') && ~isempty(p.rootRunId)
        root_id = p.rootRunId;
    else
        root_id = p.runId;
    end
    result = struct('runId', run_id, 'rootRunId', root_id, ...
        'parentRunId', p.runId);
    copy_keys = {'scopeRef', 'correlationRef', 'processRef', 'sessionRef'};
    for index = 1:numel(copy_keys)
        if isfield(p, copy_keys{index})
            result.(copy_keys{index}) = p.(copy_keys{index});
        end
    end
    if isempty(session_id)
        if isfield(p, 'sessionId')
            result.sessionId = p.sessionId;
        end
    else
        result.sessionId = session_id;
    end
end
for index = 1:size(host_types, 1)
    key = host_types{index, 1};
    if isfield(host_refs, key)
        result.(key) = host_refs.(key);
    end
end
result = praxo.correlation.validate_snapshot(result, false);
end
