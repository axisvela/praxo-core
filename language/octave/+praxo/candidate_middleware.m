function mw = candidate_middleware(options)
mw = struct('beforeRun', {{}}, 'afterRun', {{}}, 'beforeTool', {{}}, ...
    'model', {{}}, 'observer', []);
if isfield(options, 'middleware') && ~isempty(options.middleware)
    items = options.middleware;
    if ~iscell(items)
        invalid();
    end
    for i = 1:numel(items)
        item = items{i};
        if ~isstruct(item) || ~isscalar(item)
            invalid();
        end
        if isfield(item, 'beforeRun') && ~isempty(item.beforeRun)
            if ~isa(item.beforeRun, 'function_handle')
                invalid();
            end
            mw.beforeRun{end + 1} = item.beforeRun;
        end
        if isfield(item, 'afterRun') && ~isempty(item.afterRun)
            if ~isa(item.afterRun, 'function_handle')
                invalid();
            end
            mw.afterRun{end + 1} = item.afterRun;
        end
        if isfield(item, 'beforeTool') && ~isempty(item.beforeTool)
            if ~isa(item.beforeTool, 'function_handle')
                invalid();
            end
            mw.beforeTool{end + 1} = item.beforeTool;
        end
    end
end
if isfield(options, 'modelMiddleware') && ~isempty(options.modelMiddleware)
    items = options.modelMiddleware;
    if ~iscell(items)
        invalid();
    end
    for i = 1:numel(items)
        if ~isa(items{i}, 'function_handle')
            invalid();
        end
        mw.model{end + 1} = items{i};
    end
end
if isfield(options, 'onToolResult') && ~isempty(options.onToolResult)
    if ~isa(options.onToolResult, 'function_handle')
        invalid();
    end
    mw.observer = options.onToolResult;
end
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end
