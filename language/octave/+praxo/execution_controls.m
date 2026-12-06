function controls = execution_controls(varargin)
tool_scope = [];
allow_without_policy = false;
allow_all_registered_tools = false;
if mod(numel(varargin), 2) ~= 0
    invalid();
end
for i = 1:2:numel(varargin)
    name = varargin{i};
    value = varargin{i + 1};
    if ~ischar(name)
        invalid();
    end
    switch name
        case 'toolScope'
            tool_scope = value;
        case 'allowWithoutPolicy'
            allow_without_policy = value;
        case 'allowAllRegisteredTools'
            allow_all_registered_tools = value;
        otherwise
            invalid();
    end
end
if ~(islogical(allow_without_policy) && isscalar(allow_without_policy)) || ...
        ~(islogical(allow_all_registered_tools) && isscalar(allow_all_registered_tools))
    invalid();
end
scope_provided = iscell(tool_scope);
if ~scope_provided && ~isempty(tool_scope)
    invalid();
end
if scope_provided
    names = {};
    for i = 1:numel(tool_scope)
        if ~ischar(tool_scope{i}) || isempty(tool_scope{i})
            invalid();
        end
        names{end + 1} = tool_scope{i};
    end
    tool_scope = names;
end
if allow_all_registered_tools && scope_provided
    invalid();
end
controls = struct('toolScope', {tool_scope}, 'scopeProvided', scope_provided, ...
    'allowWithoutPolicy', allow_without_policy, ...
    'allowAllRegisteredTools', allow_all_registered_tools);
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end
