function manager = delegation_manager(root, options)
if nargin < 2 || isempty(options)
    options = struct();
end
if ~isstruct(root) || ~isscalar(root) || ~isfield(root, 'depth') || ...
        root.depth ~= 0 || ~isempty(root.parent)
    fail('input-denied');
end
workers = 4;
capacity = 64;
runner = [];
before_claim = [];
if isfield(options, 'workers'), workers = options.workers; end
if isfield(options, 'capacity'), capacity = options.capacity; end
if isfield(options, 'runner'), runner = options.runner; end
if isfield(options, 'beforeClaim'), before_claim = options.beforeClaim; end
if ~is_integer(workers) || workers < 1 || workers > 1024 || ...
        ~is_integer(capacity) || capacity < 1 || capacity > 65536
    fail('input-denied');
end
if ~isempty(runner)
    valid = isa(runner, 'function_handle') || ...
        (isstruct(runner) && isscalar(runner) && isfield(runner, 'run') && ...
         isa(runner.run, 'function_handle'));
    if ~valid
        fail('input-denied');
    end
end
manager_counter_persistent = manager_sequence();
uid = sprintf('m%d-%d', manager_counter_persistent, round(rand() * 1e9));
root_token = [uid ':root'];
root_handle = struct('id', 'root', 'managerUid', uid, 'token', root_token, 'node', root);
handles = containers.Map('KeyType', 'char', 'ValueType', 'any');
tasks = containers.Map('KeyType', 'char', 'ValueType', 'any');
prompts = containers.Map('KeyType', 'char', 'ValueType', 'char');
queue = {};
sequence = 0;
active = 0;
closed = false;
manager = struct();
manager.root = @root_fn;
manager.launch = @launch;
manager.launchJson = @launch_json;
manager.cancel = @cancel;
manager.wait = @wait;
manager.drain = @drain;
manager.processNext = @process_next;
manager.close = @close;
manager.owns = @owns;
manager.task = @task_of;
manager.usage = @usage;

    function value = root_fn()
        value = root_handle;
    end

    function tf = owns(handle)
        tf = owns_locked(handle);
    end

    function tf = owns_locked(handle)
        tf = isstruct(handle) && isscalar(handle) && isfield(handle, 'id') && ...
            isfield(handle, 'managerUid') && isfield(handle, 'token') && ...
            isfield(handle, 'node') && ischar(handle.id) && ...
            ischar(handle.managerUid) && strcmp(handle.managerUid, uid) && ...
            ischar(handle.token);
        if ~tf
            return;
        end
        if strcmp(handle.id, 'root')
            tf = strcmp(handle.token, root_token);
            return;
        end
        tf = handles.isKey(handle.id) && ...
            strcmp(handles(handle.id).token, handle.token);
    end

    function handle = launch(parent, prompt, scope, additional_policy)
        if nargin < 4
            additional_policy = [];
        end
        if ~owns_locked(parent)
            fail('parent-denied');
        end
        if closed
            fail('cancelled');
        end
        if ~ischar(prompt)
            fail('input-denied');
        end
        if isempty(scope) && ~iscell(scope)
            scope = {};
        end
        if ~iscell(scope)
            fail('scope-denied');
        end
        if numel(queue) >= capacity
            fail('queue-full');
        end
        node = parent.node.child(scope, additional_policy);
        sequence = sequence + 1;
        identifier = sprintf('child-%d', sequence);
        handle = struct('id', identifier, 'managerUid', uid, ...
            'token', [uid ':' identifier], 'node', node);
        now = timestamp();
        task = struct('id', identifier, 'parentSessionId', parent.id, ...
            'agentId', 'candidate', 'mode', 'isolated', 'status', 'queued', ...
            'output', '', 'error', '', 'createdAt', now, 'updatedAt', now);
        handles(identifier) = handle;
        tasks(identifier) = task;
        prompts(identifier) = prompt;
        queue{end + 1} = identifier;
    end

    function handle = launch_json(parent, data, additional_policy)
        if nargin < 3
            additional_policy = [];
        end
        if ischar(data)
            [document, diagnostics] = praxo.contract04.strict_json(data, true);
            if ~isempty(diagnostics)
                fail('input-denied');
            end
            [prompt, scope] = parse_launch_node(document);
        elseif is_typed_node(data)
            [prompt, scope] = parse_launch_node(data);
        elseif isstruct(data) && isscalar(data)
            [prompt, scope] = parse_launch_native(data);
        else
            fail('input-denied');
        end
        handle = launch(parent, prompt, scope, additional_policy);
    end

    function [prompt, scope] = parse_launch_node(document)
        if ~strcmp(document.kind, 'object')
            fail('input-denied');
        end
        keys = document.value(:, 1);
        reset = {'depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', ...
            'parent', 'policy', 'registry'};
        for index = 1:numel(keys)
            if any(strcmp(reset, keys{index}))
                fail('reset-denied');
            end
        end
        if numel(keys) ~= 2 || ~any(strcmp(keys, 'prompt')) || ...
                ~any(strcmp(keys, 'tools'))
            fail('input-denied');
        end
        prompt_node = praxo.contract04.node('get', document, 'prompt');
        tools_node = praxo.contract04.node('get', document, 'tools');
        if ~strcmp(prompt_node.kind, 'string') || ~strcmp(tools_node.kind, 'array')
            fail('input-denied');
        end
        prompt = prompt_node.value;
        scope = {};
        for index = 1:numel(tools_node.value)
            item = tools_node.value{index};
            if ~strcmp(item.kind, 'string')
                fail('input-denied');
            end
            scope{end + 1} = item.value;
        end
    end

    function [prompt, scope] = parse_launch_native(data)
        keys = fieldnames(data);
        reset = {'depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', ...
            'parent', 'policy', 'registry'};
        for index = 1:numel(keys)
            if any(strcmp(reset, keys{index}))
                fail('reset-denied');
            end
        end
        if numel(keys) ~= 2 || ~any(strcmp(keys, 'prompt')) || ...
                ~any(strcmp(keys, 'tools'))
            fail('input-denied');
        end
        if ~ischar(data.prompt) || ~iscell(data.tools)
            fail('input-denied');
        end
        prompt = data.prompt;
        scope = {};
        for index = 1:numel(data.tools)
            if ~ischar(data.tools{index})
                fail('input-denied');
            end
            scope{end + 1} = data.tools{index};
        end
    end

    function value = cancel(handle)
        if ~owns_locked(handle)
            fail('parent-denied');
        end
        handle.node.cancel();
        compact = {};
        for index = 1:numel(queue)
            identifier = queue{index};
            if handles.isKey(identifier) && handles(identifier).node.isCancelled() && ...
                    strcmp(tasks(identifier).status, 'queued')
                finish(identifier, 'canceled', '', '');
                continue;
            end
            compact{end + 1} = identifier;
        end
        queue = compact;
        value = true;
    end

    function task = wait(handle, timeout)
        if nargin < 2
            timeout = [];
        end
        if ~owns_locked(handle) || strcmp(handle.id, 'root')
            fail('parent-denied');
        end
        identifier = handle.id;
        while ~is_terminal(tasks(identifier).status)
            if ~process_next()
                break;
            end
        end
        if ~is_terminal(tasks(identifier).status)
            fail('timeout');
        end
        task = tasks(identifier);
    end

    function value = drain()
        while process_next()
        end
        value = true;
    end

    function did = process_next()
        did = false;
        if isempty(queue)
            return;
        end
        identifier = queue{1};
        queue(1) = [];
        did = true;
        if ~handles.isKey(identifier) || ~strcmp(tasks(identifier).status, 'queued')
            return;
        end
        handle = handles(identifier);
        if ~isempty(before_claim)
            try
                if isa(before_claim, 'function_handle')
                    before_claim(handle);
                end
            catch
            end
        end
        if closed || ~strcmp(tasks(identifier).status, 'queued')
            if strcmp(tasks(identifier).status, 'queued')
                finish(identifier, 'canceled', '', '');
            end
            return;
        end
        if handle.node.isCancelled()
            finish(identifier, 'canceled', '', '');
            return;
        end
        task = tasks(identifier);
        task.status = 'running';
        task.updatedAt = timestamp();
        tasks(identifier) = task;
        prompt = prompts(identifier);
        failure = [];
        output = '';
        active = active + 1;
        try
            if ~isempty(runner)
                request = struct('parentSessionId', task.parentSessionId, ...
                    'agentId', 'candidate', 'prompt', prompt, 'mode', 'isolated');
                if isa(runner, 'function_handle')
                    raw = runner(request);
                else
                    raw = runner.run(request);
                end
                if isstruct(raw) && isfield(raw, 'output') && ischar(raw.output)
                    output = raw.output;
                else
                    failure = struct('message', 'SUBAGENT_ERROR');
                end
            else
                result = handle.node.run(prompt, identifier);
                if isstruct(result) && isfield(result, 'output')
                    output = result.output;
                else
                    failure = struct('message', 'SUBAGENT_ERROR');
                end
            end
        catch caught
            failure = caught;
        end
        active = active - 1;
        cancelled = handle.node.isCancelled() || closed || ...
            strcmp(tasks(identifier).status, 'canceled');
        if ~isempty(failure)
            if is_cancel_error(failure)
                cancelled = true;
            end
        end
        if isempty(failure)
            if cancelled
                finish(identifier, 'canceled', '', '');
            else
                finish(identifier, 'completed', output, '');
            end
        elseif cancelled
            finish(identifier, 'canceled', '', '');
        else
            finish(identifier, 'failed', '', error_message(failure));
        end
    end

    function finish(identifier, status, output, error_text)
        if ~tasks.isKey(identifier)
            return;
        end
        task = tasks(identifier);
        if is_terminal(task.status)
            return;
        end
        task.status = status;
        if ~isempty(output)
            task.output = output;
        end
        if ~isempty(error_text)
            task.error = error_text;
        end
        task.updatedAt = timestamp();
        tasks(identifier) = task;
    end

    function value = close(timeout)
        if nargin < 1
            timeout = [];
        end
        if ~closed
            closed = true;
            for index = 1:numel(queue)
                identifier = queue{index};
                if tasks.isKey(identifier) && strcmp(tasks(identifier).status, 'queued')
                    finish(identifier, 'canceled', '', '');
                end
            end
            queue = {};
        end
        root_handle.node.cancel();
        value = active == 0;
    end

    function task = task_of(handle)
        if ~owns_locked(handle) || strcmp(handle.id, 'root') || ...
                ~tasks.isKey(handle.id)
            fail('parent-denied');
        end
        task = tasks(handle.id);
    end

    function result = usage()
        result = root_handle.node.usage();
    end
end

function tf = is_typed_node(data)
tf = isstruct(data) && isscalar(data) && isfield(data, 'kind') && ...
    isfield(data, 'value');
end

function tf = is_integer(value)
tf = ~islogical(value) && isnumeric(value) && isscalar(value) && ...
    isreal(value) && isfinite(value) && value == fix(value);
end

function tf = is_terminal(status)
tf = any(strcmp(status, {'completed', 'failed', 'canceled'}));
end

function tf = is_cancel_error(caught)
message = '';
if isstruct(caught) && isfield(caught, 'message') && ischar(caught.message)
    message = caught.message;
elseif isobject(caught)
    try
        message = caught.message;
    catch
        message = '';
    end
end
tf = strcmp(message, 'cancelled') || ~isempty(strfind(message, 'AGENT_CANCELLED'));
end

function message = error_message(caught)
message = 'SUBAGENT_ERROR';
if isstruct(caught) && isfield(caught, 'message') && ischar(caught.message)
    message = caught.message;
elseif isobject(caught)
    try
        if ischar(caught.message)
            message = caught.message;
        end
    catch
    end
end
end

function value = timestamp()
value = strrep(datestr(now, 'yyyy-mm-ddTHH:MM:SSZ'), ' ', 'T');
end

function count = manager_sequence()
persistent sequence
if isempty(sequence)
    sequence = 0;
end
sequence = sequence + 1;
count = sequence;
end

function fail(reason)
error('praxo:delegation', '%s', reason);
end
