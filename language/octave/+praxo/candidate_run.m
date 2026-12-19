function result = candidate_run(prompt, agent, onDelta)
if nargin < 3
    onDelta = [];
end
if ~isstruct(agent) || ~isscalar(agent) || ~isfield(agent, 'options') || ...
        ~isfield(agent, 'controls') || ~isfield(agent, 'scopePresent') || ...
        ~isfield(agent, 'governedTools')
    invalid();
end
[options, scope_present, governed] = validate_entry(agent);
result = praxo.candidate_execute(prompt, options, scope_present, governed, onDelta);
end

function [options, scope_present, governed] = validate_entry(agent)
source = agent.options;
controls = agent.controls;
if ~isstruct(source) || ~isscalar(source)
    invalid();
end
if ~isstruct(controls) || ~isscalar(controls) || ~isfield(controls, 'toolScope') || ...
        ~isfield(controls, 'scopeProvided') || ~isfield(controls, 'allowWithoutPolicy') || ...
        ~isfield(controls, 'allowAllRegisteredTools')
    invalid();
end
options = source;
if isfield(agent, 'boundTools')
    if ~iscell(agent.boundTools)
        invalid();
    end
    options.tools = agent.boundTools;
end
if ~isfield(source, 'model') || isempty(source.model) || ~isa(source.model, 'function_handle')
    praxo.candidate_failure('throw', 'AGENT_MODEL_REQUIRED', 'configuration', 'run.validate', []);
end
if ~islogical(controls.scopeProvided) || ~isscalar(controls.scopeProvided) || ...
        ~islogical(controls.allowWithoutPolicy) || ~isscalar(controls.allowWithoutPolicy) || ...
        ~islogical(controls.allowAllRegisteredTools) || ~isscalar(controls.allowAllRegisteredTools)
    invalid();
end
if controls.allowAllRegisteredTools && controls.scopeProvided
    invalid();
end
if controls.scopeProvided
    if ~iscell(controls.toolScope)
        invalid();
    end
    for i = 1:numel(controls.toolScope)
        if ~ischar(controls.toolScope{i}) || isempty(controls.toolScope{i})
            invalid();
        end
    end
end
require_policy = option(source, 'requirePolicy', false);
if ~islogical(require_policy) && ~(isnumeric(require_policy) && isscalar(require_policy))
    invalid();
end
require_scope = option(source, 'requireToolScope', false);
if ~islogical(require_scope) && ~(isnumeric(require_scope) && isscalar(require_scope))
    invalid();
end
has_policy = isfield(source, 'policy') && ~isempty(source.policy);
if ~has_policy && (~controls.allowWithoutPolicy || logical(require_policy))
    praxo.candidate_failure('throw', 'AGENT_POLICY_REQUIRED', 'configuration', 'run.validate', []);
end
scope_present = controls.scopeProvided || controls.allowAllRegisteredTools;
if ~scope_present || (logical(require_scope) && ~controls.scopeProvided)
    praxo.candidate_failure('throw', 'AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate', []);
end
snapshot = agent.governedTools;
if ~iscell(snapshot)
    invalid();
end
for i = 1:numel(snapshot)
    if ~ischar(snapshot{i}) || isempty(snapshot{i})
        invalid();
    end
end
if controls.scopeProvided
    governed = intersect_names(snapshot, controls.toolScope);
else
    governed = snapshot;
end
end

function names = intersect_names(left, right)
names = {};
for i = 1:numel(left)
    if any(strcmp(right, left{i})) && ~any(strcmp(names, left{i}))
        names{end + 1} = left{i};
    end
end
end

function value = option(record, name, fallback)
if isfield(record, name)
    value = record.(name);
else
    value = fallback;
end
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end
