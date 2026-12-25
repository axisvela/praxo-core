function [diagnostics, document] = config_validate(data, host_allow_no_policy)
if nargin < 2
    host_allow_no_policy = false;
end
if ~islogical(host_allow_no_policy) || ~isscalar(host_allow_no_policy)
    host_allow_no_policy = false;
end
[document, diagnostics] = praxo.contract04.strict_json(data, true);
if ~isempty(diagnostics)
    return;
end
schema = praxo.contract04.config_schema(document);
semantics = praxo.contract04.config_semantics(document, host_allow_no_policy);
diagnostics = combine(schema, semantics);
diagnostics = sort_diagnostics(diagnostics);
end

function diagnostics = combine(left, right)
diagnostics = struct('stage', {}, 'code', {}, 'path', {}, 'message', {});
if ~isempty(left)
    diagnostics = left;
end
if isempty(right)
    return;
end
if isempty(diagnostics)
    diagnostics = right;
else
    diagnostics = [diagnostics, right];
end
end

function diagnostics = sort_diagnostics(diagnostics)
if numel(diagnostics) < 2
    return;
end
keys = cell(1, numel(diagnostics));
for index = 1:numel(diagnostics)
    keys{index} = sprintf('%d|%s|%s', stage_order(diagnostics(index).stage), ...
        path_key(diagnostics(index).path), diagnostics(index).code);
end
[~, order] = sort(keys);
diagnostics = diagnostics(order);
end

function order = stage_order(stage)
table = {'parse', 'schema', 'semantics', 'binding', 'run'};
order = find(strcmp(table, stage), 1) - 1;
if isempty(order)
    order = 9;
end
end

function value = path_key(path)
parts = cell(1, numel(path));
for index = 1:numel(path)
    item = path{index};
    if ischar(item)
        parts{index} = item;
    else
        parts{index} = num2str(item);
    end
end
value = strjoin(parts, '.');
end
