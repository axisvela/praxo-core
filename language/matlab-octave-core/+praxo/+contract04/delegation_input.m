function varargout = delegation_input(action, varargin)
switch action
    case 'limits'
        varargout{1} = parse_limits(varargin{1});
    case 'root'
        varargout{1} = limits_from_root(varargin{1});
    case 'launch'
        [varargout{1}, varargout{2}] = parse_launch(varargin{1});
    case 'int'
        validate_int(varargin{1});
        varargout{1} = varargin{1};
    otherwise
        error('praxo:contract04', 'unknown delegation input action');
end
end

function limits = parse_limits(data)
fields = strict_object(data);
keys = sort(fieldnames(fields));
expected = sort({'childRuns', 'modelCalls', 'toolCalls', 'maxDepth'}');
if ~isequal(keys, expected)
    fail('input-denied');
end
limits = make_limits(fields.childRuns, fields.modelCalls, fields.toolCalls, fields.maxDepth);
end

function limits = limits_from_root(data)
fields = strict_object(data);
if ~isfield(fields, 'limits')
    fail('input-denied');
end
limit_fields = strict_object(fields.limits);
keys = sort(fieldnames(limit_fields));
expected = sort({'childRuns', 'modelCalls', 'toolCalls'}');
if ~isequal(keys, expected) || ~isfield(fields, 'maxDepth')
    fail('input-denied');
end
limits = make_limits(limit_fields.childRuns, limit_fields.modelCalls, ...
    limit_fields.toolCalls, fields.maxDepth);
end

function [prompt, scope] = parse_launch(data)
fields = strict_object(data);
reset = {'depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', ...
    'parent', 'policy', 'registry'};
keys = fieldnames(fields);
for index = 1:numel(reset)
    if any(strcmp(keys, reset{index}))
        fail('reset-denied');
    end
end
if numel(keys) ~= 2 || ~any(strcmp(keys, 'prompt')) || ~any(strcmp(keys, 'tools'))
    fail('input-denied');
end
if ~ischar(fields.prompt) || ~iscell(fields.tools)
    fail('input-denied');
end
scope = {};
for index = 1:numel(fields.tools)
    if ~ischar(fields.tools{index})
        fail('input-denied');
    end
    scope{end + 1} = fields.tools{index};
end
prompt = fields.prompt;
end

function fields = strict_object(data)
if ischar(data)
    [document, diagnostics] = praxo.contract04.strict_json(data, true);
    if ~isempty(diagnostics) || has_float_literal(data) || contains_null(document)
        fail('input-denied');
    end
    fields = node_to_native(document);
    return;
end
if is_typed_node(data)
    if ~strcmp(data.kind, 'object') || contains_null(data)
        fail('input-denied');
    end
    fields = node_to_native(data);
    return;
end
if ~isstruct(data) || ~isscalar(data)
    fail('input-denied');
end
fields = data;
end

function tf = is_typed_node(data)
tf = isstruct(data) && isscalar(data) && isfield(data, 'kind') && ...
    isfield(data, 'value');
end

function native = node_to_native(subject)
if ~strcmp(subject.kind, 'object')
    fail('input-denied');
end
native = struct();
for index = 1:size(subject.value, 1)
    key = subject.value{index, 1};
    node = subject.value{index, 2};
    switch node.kind
        case 'string'
            value = node.value;
        case 'number'
            value = node.value;
        case 'boolean'
            value = logical(node.value);
        case 'array'
            value = cell(1, numel(node.value));
            for item = 1:numel(node.value)
                value{item} = node_to_native_value(node.value{item});
            end
        case 'object'
            value = node_to_native(node);
        case 'null'
            value = [];
        otherwise
            fail('input-denied');
    end
    if isfield(native, key)
        fail('input-denied');
    end
    native.(key) = value;
end
end

function value = node_to_native_value(node)
switch node.kind
    case 'string'
        value = node.value;
    case 'number'
        value = node.value;
    case 'boolean'
        value = logical(node.value);
    case 'array'
        value = cell(1, numel(node.value));
        for item = 1:numel(node.value)
            value{item} = node_to_native_value(node.value{item});
        end
    case 'object'
        value = node_to_native(node);
    case 'null'
        value = [];
    otherwise
        value = [];
end
end

function tf = contains_null(subject)
tf = false;
if ~isstruct(subject) || ~isscalar(subject) || ~isfield(subject, 'kind')
    return;
end
if strcmp(subject.kind, 'null')
    tf = true;
    return;
end
if strcmp(subject.kind, 'object')
    for index = 1:size(subject.value, 1)
        if contains_null(subject.value{index, 2})
            tf = true;
            return;
        end
    end
elseif strcmp(subject.kind, 'array')
    for index = 1:numel(subject.value)
        if contains_null(subject.value{index})
            tf = true;
            return;
        end
    end
end
end

function tf = has_float_literal(raw)
tf = false;
index = 1;
n = numel(raw);
while index <= n
    ch = raw(index);
    if ch == '"'
        index = index + 1;
        while index <= n
            if raw(index) == '\'
                index = index + 2;
                continue;
            end
            if raw(index) == '"'
                index = index + 1;
                break;
            end
            index = index + 1;
        end
        continue;
    end
    if (ch >= '0' && ch <= '9') || ch == '-'
        start = index;
        index = index + 1;
        while index <= n && any(raw(index) == '0123456789.eE+-')
            if raw(index) == '.' || raw(index) == 'e' || raw(index) == 'E'
                tf = true;
                return;
            end
            index = index + 1;
        end
        if index == start
            index = index + 1;
        end
        continue;
    end
    index = index + 1;
end
end

function limits = make_limits(child_runs, model_calls, tool_calls, max_depth)
validate_int(child_runs);
validate_int(model_calls);
validate_int(tool_calls);
validate_int(max_depth);
limits = struct('childRuns', child_runs, 'modelCalls', model_calls, ...
    'toolCalls', tool_calls, 'maxDepth', max_depth);
end

function validate_int(value)
if islogical(value) || ~isnumeric(value) || ~isscalar(value) || ...
        ~isreal(value) || ~isfinite(value) || value ~= fix(value) || ...
        value < 0 || value > 2147483647
    fail('input-denied');
end
end

function fail(reason)
error('praxo:delegation', '%s', reason);
end
