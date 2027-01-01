function accepted = lifecycle_legacy_event(state, event)
accepted = false;
options = state('options');
if ~isstruct(event) || ~isscalar(event)
    return;
end
event_type = '';
if isfield(event, 'kind') && ischar(event.kind)
    event_type = event.kind;
elseif isfield(event, 'type') && ischar(event.type)
    event_type = event.type;
end
if isempty(event_type)
    return;
end
session_id = '';
run_id = '';
if isfield(event, 'sessionId') && ischar(event.sessionId)
    session_id = event.sessionId;
end
if isfield(event, 'runId') && ischar(event.runId)
    run_id = event.runId;
end
seen = state('seenLegacy');
key = [event_type '|' session_id '|' run_id];
if options.dedupLegacyEvents
    covered = {'run.started', 'run.completed', 'run.failed', 'tool.call'};
    if any(strcmp(event_type, covered)) || isKey(seen, key)
        state('deduped') = state('deduped') + 1;
        return;
    end
    seen(key) = true;
end
try
    if ~isempty(options.legacyEventSink)
        options.legacyEventSink(event);
        accepted = true;
    end
catch err
    text = '';
    if isstruct(err) && isfield(err, 'message') && ischar(err.message)
        text = err.message;
    end
    if numel(text) > 512
        text = text(1:512);
    end
    state('lastError') = text;
end
end
