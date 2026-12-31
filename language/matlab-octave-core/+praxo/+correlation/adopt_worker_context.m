function result = adopt_worker_context(payload, local_run_id, session_id, host_scope_ref)
if nargin < 3
    session_id = [];
end
if nargin < 4
    host_scope_ref = [];
end
incoming = praxo.correlation.decode_worker(payload);
result = praxo.correlation.adopt_context(incoming, local_run_id, ...
    session_id, host_scope_ref);
end
