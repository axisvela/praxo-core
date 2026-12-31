function agent = candidate_adapter(spec)
if ~isstruct(spec) || ~isscalar(spec) || ~isfield(spec, 'model') || ...
        ~isa(spec.model, 'function_handle')
    error('praxo:contract04', 'candidate adapter requires a model function handle');
end
tools = {};
if isfield(spec, 'tools') && ~isempty(spec.tools)
    tools = spec.tools;
end
policy = [];
if isfield(spec, 'policy')
    policy = spec.policy;
end
scope = {};
if isfield(spec, 'scope') && ~isempty(spec.scope)
    scope = spec.scope;
end
allow_no_policy = false;
if isfield(spec, 'allowNoPolicy')
    allow_no_policy = logical(spec.allowNoPolicy);
end
max_steps = 8;
if isfield(spec, 'maxSteps') && ~isempty(spec.maxSteps)
    max_steps = spec.maxSteps;
end
interrupt_on = {};
if isfield(spec, 'interruptOn') && ~isempty(spec.interruptOn)
    interrupt_on = spec.interruptOn;
end
on_decision = [];
if isfield(spec, 'onInterruptDecision')
    on_decision = spec.onInterruptDecision;
end
on_event = [];
if isfield(spec, 'onEvent')
    on_event = spec.onEvent;
end
before_tool = [];
if isfield(spec, 'beforeTool')
    before_tool = spec.beforeTool;
end
cancellation = [];
if isfield(spec, 'cancellation')
    cancellation = spec.cancellation;
end
lifecycle_observer = [];
if isfield(spec, 'lifecycleObserver')
    lifecycle_observer = spec.lifecycleObserver;
elseif isfield(spec, 'lifecycle')
    lifecycle_observer = spec.lifecycle;
end
session_id = 's1';
if isfield(spec, 'sessionId') && ischar(spec.sessionId) && ~isempty(spec.sessionId)
    session_id = spec.sessionId;
end
if ~isempty(which('praxo.candidate_agent'))
    options = praxo.agent_options(spec.model);
    options.tools = tools;
    options.policy = policy;
    options.maxSteps = max_steps;
    options.sessionId = session_id;
    if ~isempty(interrupt_on), options.interruptOn = interrupt_on; end
    if ~isempty(on_decision), options.onInterruptDecision = on_decision; end
    if ~isempty(on_event), options.events = on_event; end
    if ~isempty(before_tool)
        options.middleware = {struct('beforeTool', before_tool)};
    end
    if ~isempty(cancellation), options.cancellation = cancellation; end
    if ~isempty(lifecycle_observer), options.lifecycleObserver = lifecycle_observer; end
    control_args = {'toolScope', scope};
    if allow_no_policy
        control_args = [control_args, {'allowWithoutPolicy', true}];
    end
    controls = praxo.execution_controls(control_args{:});
    raw = praxo.candidate_agent(options, controls);
    agent = struct('mode', 'octave', 'raw', raw);
    agent.run = @(varargin) run_octave(raw, varargin{:});
    return;
end
if ~isempty(which('praxo.candidate_options'))
    pairs = {'policy', policy, 'scope', scope, 'tools', tools, ...
        'maxSteps', max_steps, 'allowNoPolicy', allow_no_policy};
    if ~isempty(interrupt_on), pairs = [pairs, {'interruptOn', interrupt_on}]; end
    if ~isempty(on_decision), pairs = [pairs, {'onInterruptDecision', on_decision}]; end
    if ~isempty(on_event), pairs = [pairs, {'onEvent', on_event}]; end
    if ~isempty(before_tool), pairs = [pairs, {'toolMiddleware', {before_tool}}]; end
    if ~isempty(cancellation), pairs = [pairs, {'cancellation', cancellation}]; end
    if ~isempty(lifecycle_observer), pairs = [pairs, {'lifecycleObserver', lifecycle_observer}]; end
    options = praxo.candidate_options(spec.model, pairs{:});
    agent = struct('mode', 'matlab', 'raw', options);
    agent.run = @(varargin) run_matlab(options, varargin{:});
    return;
end
error('praxo:contract04', 'no candidate Agent API is available');
end

function result = run_octave(agent, prompt, session_id)
if nargin < 3
    session_id = [];
end
result = struct('ok', true, 'output', '', 'errorCode', '', ...
    'errorMessage', '', 'failure', [], 'raw', []);
try
    raw = praxo.candidate_run(prompt, agent);
    result.output = raw.output;
    result.raw = raw;
    if isfield(raw, 'failure')
        result.failure = raw.failure;
    end
catch error
    info = praxo.candidate_failure('info', error);
    result.ok = false;
    result.errorCode = info.code;
    result.errorMessage = error_text(error, info);
    result.failure = info;
    result.raw = error;
end
end

function result = run_matlab(options, prompt, session_id)
if nargin < 3
    session_id = [];
end
result = struct('ok', true, 'output', '', 'errorCode', '', ...
    'errorMessage', '', 'failure', [], 'raw', []);
try
    if ~isempty(session_id)
        raw = praxo.candidate_run(options, prompt, session_id);
    else
        raw = praxo.candidate_run(options, prompt);
    end
catch error
    failure = praxo.candidate_classify(error, 'run.validate');
    result.ok = false;
    result.errorCode = failure.code;
    result.errorMessage = error_text(error, failure);
    result.failure = failure;
    result.raw = error;
    return;
end
result.raw = raw;
if isfield(raw, 'failure') && ~isempty(raw.failure)
    result.ok = false;
    result.errorCode = raw.failure.code;
    result.errorMessage = raw.errorMessage;
    result.failure = raw.failure;
    return;
end
if isfield(raw, 'errorCode') && ~isempty(raw.errorCode)
    result.ok = false;
    result.errorCode = raw.errorCode;
    result.errorMessage = raw.errorMessage;
    return;
end
result.output = raw.output;
end

function message = error_text(error, failure)
message = '';
if isstruct(error) && isfield(error, 'message')
    message = error.message;
elseif isobject(error)
    try
        message = error.message;
    catch
        message = '';
    end
end
if ~ischar(message)
    message = '';
end
if isstruct(failure) && isfield(failure, 'cause') && ...
        isstruct(failure.cause) && isfield(failure.cause, 'message') && ...
        ischar(failure.cause.message) && isempty(strfind(message, failure.cause.message))
    message = [message ' ' failure.cause.message];
end
end
