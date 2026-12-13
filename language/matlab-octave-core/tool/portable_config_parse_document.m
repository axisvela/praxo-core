function [document, status] = portable_config_parse_document(data)
if ~valid_utf8(data)
    error('portable:utf8', 'invalid UTF-8');
end
status = scan(data);
if status.duplicate
    error('portable:duplicate', 'duplicate key');
end
if status.trailing
    error('portable:trailing', 'trailing data');
end
try
    document = jsondecode(data);
catch
    error('portable:invalid', 'invalid JSON');
end
if has_nonfinite(document)
    error('portable:invalid', 'non-finite numbers');
end
if ~isstruct(document)
    error('portable:not_object', 'not an object');
end
end

function tf = valid_utf8(data)
try
    native2unicode(uint8(data), 'UTF-8');
    tf = true;
catch
    tf = false;
end
end

function status = scan(data)
status = struct('duplicate', false, 'trailing', false, 'null', false);
n = numel(data);
index = 1;
stack = {};
finished = false;
while index <= n
    ch = data(index);
    if finished
        if ~isspace_char(ch)
            status.trailing = true;
            return;
        end
        index = index + 1;
        continue;
    end
    if ch == '"'
        start = index;
        finish = index + 1;
        while finish <= n
            current = data(finish);
            if current == '\'
                finish = finish + 2;
                continue;
            end
            if current == '"'
                break;
            end
            finish = finish + 1;
        end
        if finish > n
            return;
        end
        raw = data(start:finish);
        try
            key = jsondecode(raw);
        catch
            return;
        end
        index = finish + 1;
        if ~isempty(stack)
            top = stack{end};
            if top.object && top.expect
                lookahead = index;
                while lookahead <= n && isspace_char(data(lookahead))
                    lookahead = lookahead + 1;
                end
                if lookahead <= n && data(lookahead) == ':'
                    if any(strcmp(top.keys, key))
                        status.duplicate = true;
                        return;
                    end
                    top.keys{end + 1} = key;
                    top.expect = false;
                    stack{end} = top;
                end
            end
        end
        continue;
    end
    if ch == 'n' && index + 3 <= n && strcmp(data(index:index + 3), 'null')
        status.null = true;
        index = index + 4;
        continue;
    end
    if ch == '{'
        context = struct();
        context.object = true;
        context.keys = {};
        context.expect = true;
        stack{end + 1} = context;
    elseif ch == '['
        context = struct();
        context.object = false;
        context.keys = {};
        context.expect = false;
        stack{end + 1} = context;
    elseif ch == '}' || ch == ']'
        if ~isempty(stack)
            stack(end) = [];
        end
        if isempty(stack)
            finished = true;
        end
    elseif ch == ',' && ~isempty(stack) && stack{end}.object
        top = stack{end};
        top.expect = true;
        stack{end} = top;
    end
    index = index + 1;
end
end

function tf = has_nonfinite(value)
if isnumeric(value)
    tf = any(isnan(value(:))) || any(isinf(value(:)));
    return;
end
if isstruct(value)
    for element = 1:numel(value)
        fields = fieldnames(value(element));
        for index = 1:numel(fields)
            if has_nonfinite(value(element).(fields{index}))
                tf = true;
                return;
            end
        end
    end
    tf = false;
    return;
end
if iscell(value)
    for index = 1:numel(value)
        if has_nonfinite(value{index})
            tf = true;
            return;
        end
    end
    tf = false;
    return;
end
tf = false;
end

function tf = isspace_char(ch)
tf = ch == ' ' || ch == sprintf('\t') || ch == sprintf('\n') || ch == sprintf('\r');
end
