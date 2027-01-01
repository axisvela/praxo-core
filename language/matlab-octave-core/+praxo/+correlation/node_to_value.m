function value = node_to_value(node)
if ~isstruct(node) || ~isscalar(node) || ~isfield(node, 'kind') || ...
        ~isfield(node, 'value') || ~ischar(node.kind)
    praxo.correlation.invalid('invalid json node');
end
switch node.kind
    case 'object'
        items = node.value;
        if ~iscell(items) || ndims(items) ~= 2 || size(items, 2) ~= 2
            praxo.correlation.invalid('invalid json object');
        end
        keys = items(:, 1);
        if numel(unique(keys)) ~= numel(keys)
            praxo.correlation.invalid('duplicate json object key');
        end
        native = true;
        for index = 1:numel(keys)
            if ~praxo.correlation.corr_helper('is_identifier_key', keys{index})
                native = false;
                break;
            end
        end
        if native
            value = struct();
            for index = 1:numel(keys)
                value.(keys{index}) = praxo.correlation.node_to_value( ...
                    items{index, 2});
            end
        else
            value = containers.Map('KeyType', 'char', 'ValueType', 'any');
            for index = 1:numel(keys)
                value(keys{index}) = praxo.correlation.node_to_value( ...
                    items{index, 2});
            end
        end
    case 'array'
        items = node.value;
        if ~iscell(items)
            praxo.correlation.invalid('invalid json array');
        end
        value = cell(1, numel(items));
        for index = 1:numel(items)
            value{index} = praxo.correlation.node_to_value(items{index});
        end
    case 'string'
        value = node.value;
    case 'number'
        value = node.value;
    case 'boolean'
        value = logical(node.value);
    case 'null'
        value = [];
    otherwise
        praxo.correlation.invalid('unknown json node kind');
end
end
