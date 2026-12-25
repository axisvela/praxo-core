function result = config_loader(data, bindings, options)
if nargin < 2 || isempty(bindings)
    bindings = struct();
end
if nargin < 3
    options = [];
end
opts = normalize_options(options);
allow = opts.hostAllowNoPolicy;
[diagnostics, document] = praxo.contract04.config_validate(data, allow);
if ~isempty(diagnostics)
    report = new_report('');
    report.release = @() empty_diags();
    result = struct('ok', false, 'diagnostics', diagnostics, 'agent', [], ...
        'report', report, 'revision', '');
    return;
end
revision = praxo.contract04.revision(data);
report = new_report(revision);
lifecycle = praxo.contract04.config_lifecycle(opts.cleanupTimeout);
report.release = lifecycle.release;
if ~positive_bound(opts.openTimeout) || ~positive_bound(opts.cleanupTimeout)
    result = fail_result(praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', {}, ...
        'candidate preparation bounds are unavailable'), lifecycle, report);
    return;
end
contract = get_string(document, 'contractVersion');
if ~strcmp(contract, '0.4.0') || ~strcmp(opts.installedContract, '0.4.0')
    result = fail_result(praxo.contract04.diag('semantics', ...
        'CONFIG_CONTRACT_UNSUPPORTED', {'contractVersion'}, ...
        'execution contract is not supported by this implementation'), lifecycle, report);
    return;
end
agent_spec = get_node(document, 'agent');
limit = 8;
if has_field(agent_spec, 'limits')
    limits = get_node(agent_spec, 'limits');
    if has_field(limits, 'maxSteps')
        limit = get_number(limits, 'maxSteps');
    end
end
if ~isempty(opts.maxStepsCeiling)
    ceiling = opts.maxStepsCeiling;
    if ~is_portable_int(ceiling, 1)
        result = fail_result(praxo.contract04.diag('semantics', ...
            'CONFIG_HOST_LIMIT_INVALID', {'agent', 'limits', 'maxSteps'}, ...
            'maxSteps ceiling is invalid'), lifecycle, report);
        return;
    end
    if limit > ceiling
        result = fail_result(praxo.contract04.diag('semantics', ...
            'CONFIG_LIMIT_EXCEEDS_CEILING', {'agent', 'limits', 'maxSteps'}, ...
            'maxSteps exceeds the host ceiling'), lifecycle, report);
        return;
    end
end
[pending_mcp, report, failure] = ...
    praxo.contract04.config_preflight('mcp', document, bindings, report);
if ~isempty(failure)
    result = fail_result(failure, lifecycle, report);
    return;
end
failure = praxo.contract04.config_preflight('capabilities', agent_spec, bindings);
if ~isempty(failure)
    result = fail_result(failure, lifecycle, report);
    return;
end
[pending_ext, installer, report, failure] = ...
    praxo.contract04.config_preflight('extensions', document, bindings, report);
if ~isempty(failure)
    result = fail_result(failure, lifecycle, report);
    return;
end
[spec, failure] = praxo.contract04.config_preflight('agent', agent_spec, bindings, limit);
if ~isempty(failure)
    result = fail_result(failure, lifecycle, report);
    return;
end
try
    built = praxo.contract04.candidate_adapter(spec);
catch
    result = fail_result(praxo.contract04.diag('binding', 'CONFIG_ASSEMBLY_FAILED', ...
        {'agent'}, 'candidate assembly failed'), lifecycle, report);
    return;
end
failure = praxo.contract04.config_activation('open', pending_mcp, lifecycle, opts);
if ~isempty(failure)
    result = fail_result(failure, lifecycle, report);
    return;
end
[report, failure] = praxo.contract04.config_activation('install', pending_ext, ...
    installer, bindings, lifecycle, opts, report);
if ~isempty(failure)
    result = fail_result(failure, lifecycle, report);
    return;
end
agent = built;
agent.revision = revision;
agent.report = report;
agent.release = lifecycle.release;
result = struct('ok', true, 'diagnostics', empty_diags(), 'agent', agent, ...
    'report', report, 'revision', revision);
end

function opts = normalize_options(options)
opts = struct('hostAllowNoPolicy', false, 'maxStepsCeiling', [], ...
    'openTimeout', 5.0, 'cleanupTimeout', 1.0, ...
    'installedContract', '0.4.0', 'cancel', []);
if islogical(options) && isscalar(options)
    opts.hostAllowNoPolicy = options;
    return;
end
if ~isstruct(options) || ~isscalar(options)
    return;
end
if isfield(options, 'hostAllowNoPolicy')
    opts.hostAllowNoPolicy = logical(options.hostAllowNoPolicy);
end
if isfield(options, 'allowNoPolicy')
    opts.hostAllowNoPolicy = logical(options.allowNoPolicy);
end
if isfield(options, 'maxStepsCeiling')
    opts.maxStepsCeiling = options.maxStepsCeiling;
end
if isfield(options, 'openTimeout')
    opts.openTimeout = options.openTimeout;
end
if isfield(options, 'cleanupTimeout')
    opts.cleanupTimeout = options.cleanupTimeout;
end
if isfield(options, 'installedContract') && ischar(options.installedContract)
    opts.installedContract = options.installedContract;
end
if isfield(options, 'cancel')
    opts.cancel = options.cancel;
end
end

function report = new_report(revision)
report = struct();
report.revision = revision;
report.extensions = {};
report.skippedExtensions = {};
report.mcpServers = {};
report.skippedMcpServers = {};
report.release = [];
end

function result = fail_result(primary, lifecycle, report)
cleanup = lifecycle.release();
diagnostics = primary;
if ~isempty(cleanup)
    if isempty(diagnostics)
        diagnostics = cleanup;
    else
        diagnostics = [diagnostics, cleanup];
    end
end
result = struct('ok', false, 'diagnostics', diagnostics, 'agent', [], ...
    'report', report, 'revision', report.revision);
end

function diagnostics = empty_diags()
diagnostics = struct('stage', {}, 'code', {}, 'path', {}, 'message', {});
end

function tf = positive_bound(value)
tf = isnumeric(value) && isscalar(value) && isreal(value) && ...
    isfinite(value) && value > 0;
end

function tf = is_portable_int(value, minimum)
tf = isnumeric(value) && isscalar(value) && isreal(value) && ...
    isfinite(value) && value == fix(value) && value >= minimum && ...
    value <= 2147483647;
end

function node = get_node(subject, key)
node = praxo.contract04.node('get', subject, key);
end

function tf = has_field(subject, key)
tf = praxo.contract04.node('has', subject, key);
end

function value = get_string(subject, key)
value = praxo.contract04.node('string', get_node(subject, key));
end

function value = get_number(subject, key)
value = praxo.contract04.node('number', get_node(subject, key));
end
