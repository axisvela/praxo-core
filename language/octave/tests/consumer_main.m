function consumer_main()
assert(strcmp(praxo.sdk_version(), '0.22.0'));
assert(strcmp(praxo.spec_version(), '0.4.0'));
[allowed, effects] = run_case(true);
if ~allowed || effects ~= 1
    error('consumer:allow', 'allow scenario failed: allowed=%d effects=%d', allowed, effects);
end
fprintf('allow: recorded; effects=1\n');
[denied, effects] = run_case(false);
if denied || effects ~= 0
    error('consumer:deny', 'deny scenario failed: denied=%d effects=%d', denied, effects);
end
fprintf('deny: policy rejected; effects=0\n');
end

function [allowed, effects] = run_case(allow_tool)
state = containers.Map();
state('steps') = 0;
state('effects') = 0;
state('allow') = allow_tool;
model = @(request) consumer_model(state, request);
options = praxo.agent_options(model);
options.tools = {praxo.tool('record', '', @(args) consumer_tool(state, args))};
options.policy = @(action) consumer_policy(state, action);
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {'record'}));
allowed = false;
try
    result = praxo.candidate_run('go', agent);
    allowed = strcmp(result.output, 'recorded');
catch err
    item = praxo.candidate_failure('info', err);
    if ~allow_tool && strcmp(item.code, 'AGENT_POLICY_DENIED')
        allowed = false;
    else
        rethrow(err);
    end
end
effects = state('effects');
end

function response = consumer_model(state, request)
step = state('steps') + 1;
state('steps') = step;
if step == 1
    call = struct('id', 'call-1', 'name', 'record', ...
        'arguments', praxo.parse_json('{}'));
    response = struct('content', '', 'toolCalls', {{call}});
else
    response = struct('content', 'recorded');
end
end

function value = consumer_tool(state, args)
state('effects') = state('effects') + 1;
value = praxo.json_make_string('recorded');
end

function decision = consumer_policy(state, action)
if strcmp(action.kind, 'model.generate')
    decision = true;
elseif state('allow') && strcmp(action.kind, 'tool.invoke') && ...
        strcmp(action.toolName, 'record')
    decision = true;
else
    decision = struct('allowed', false, 'reason', 'denied');
end
end
