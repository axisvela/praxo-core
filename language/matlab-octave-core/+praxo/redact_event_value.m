function value = redact_event_value(value)
nodes = 1;
value = visit(value, 0);

    function out = visit(node, depth)
        if depth > 32
            error('praxo:policy', ...
                'POLICY_ERROR: pii: event data exceeds redaction max depth');
        end
        if depth > 0
            nodes = nodes + 1;
            if nodes > 4096
                error('praxo:policy', ...
                    'POLICY_ERROR: pii: event data exceeds redaction max nodes');
            end
        end
        if ~isstruct(node) || ~isscalar(node) || ~isfield(node, 'kind')
            out = node;
            return;
        end
        switch node.kind
            case 'string'
                if utf8_length(node.value) > 1048576
                    error('praxo:policy', ...
                        'POLICY_ERROR: pii: event data exceeds redaction max string size');
                end
                out = node;
                out.value = praxo.pii_redact(node.value);
            case 'array'
                out = node;
                items = cell(size(node.value));
                for i = 1:numel(node.value)
                    items{i} = visit(node.value{i}, depth + 1);
                end
                out.value = items;
            case 'object'
                out = node;
                pairs = node.value;
                for i = 1:size(pairs, 1)
                    pairs{i, 2} = visit(pairs{i, 2}, depth + 1);
                end
                out.value = pairs;
            otherwise
                out = node;
        end
    end
end

function count = utf8_length(text)
if ~ischar(text)
    count = 0;
    return;
end
try
    bytes = unicode2native(text, 'UTF-8');
    count = numel(bytes);
catch
    count = numel(text);
end
end
