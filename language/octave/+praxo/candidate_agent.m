function agent = candidate_agent(options, controls)
if nargin < 1 || ~isstruct(options) || ~isscalar(options)
    invalid();
end
if nargin < 2 || isempty(controls)
    controls = praxo.execution_controls();
end
validate_controls(controls);
scope_present = false;
governed = {};
if controls.scopeProvided
    scope_present = true;
    governed = controls.toolScope;
elseif controls.allowAllRegisteredTools
    scope_present = true;
    governed = tool_names(options);
end
bound_tools = tool_snapshot(options);
agent = struct('options', options, 'controls', controls, ...
    'scopePresent', scope_present, 'governedTools', {governed}, ...
    'boundTools', {bound_tools}, 'targetSpec', '0.3.0');
end

function tools = tool_snapshot(options)
tools = {};
if isfield(options, 'tools') && iscell(options.tools)
    tools = cell(size(options.tools));
    for i = 1:numel(options.tools)
        tools{i} = options.tools{i};
    end
end
end

function names = tool_names(options)
names = {};
if isfield(options, 'tools') && iscell(options.tools)
    for i = 1:numel(options.tools)
        tool = options.tools{i};
        if isstruct(tool) && isscalar(tool) && isfield(tool, 'name') && ...
                ischar(tool.name) && ~isempty(tool.name)
            names{end + 1} = tool.name;
        end
    end
end
end

function validate_controls(controls)
valid = isstruct(controls) && isscalar(controls) && ...
    isfield(controls, 'toolScope') && isfield(controls, 'scopeProvided') && ...
    isfield(controls, 'allowWithoutPolicy') && isfield(controls, 'allowAllRegisteredTools');
if valid
    valid = islogical(controls.scopeProvided) && isscalar(controls.scopeProvided) && ...
        islogical(controls.allowWithoutPolicy) && isscalar(controls.allowWithoutPolicy) && ...
        islogical(controls.allowAllRegisteredTools) && isscalar(controls.allowAllRegisteredTools);
end
if valid
    valid = ~(controls.allowAllRegisteredTools && controls.scopeProvided);
end
if valid && controls.scopeProvided
    valid = iscell(controls.toolScope);
    if valid
        for i = 1:numel(controls.toolScope)
            valid = valid && ischar(controls.toolScope{i}) && ~isempty(controls.toolScope{i});
        end
    end
end
if ~valid
    invalid();
end
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end
